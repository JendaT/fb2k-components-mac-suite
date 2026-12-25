//
//  IntakeTagFlowRules.mm
//  foo_jl_intake
//
//  See IntakeTagFlowRules.h.
//

#include "IntakeTagFlowRules.h"

#include "intake/IntakeErrorMap.h"

#import <Foundation/Foundation.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

namespace intake JL_HIDDEN {

namespace {

const char *const kEllipsis = "\xE2\x80\xA6";  // U+2026

const CliError *firstError(const EnvelopeResult &envelope) {
    return envelope.errors.empty() ? nullptr : &envelope.errors.front();
}

std::string firstCode(const EnvelopeResult &envelope) {
    const CliError *e = firstError(envelope);
    return e ? e->code : std::string();
}

// The CLI's msg (and path) for the Details disclosure.
std::string detailOf(const EnvelopeResult &envelope) {
    std::string out;
    for (const CliError &e : envelope.errors) {
        if (!out.empty()) out += "\n";
        out += renderError(e);
    }
    if (out.empty()) out = envelope.detail;
    return out;
}

std::string joinPath(const std::string &dir, const std::string &name) {
    if (dir.empty()) return name;
    return dir.back() == '/' ? dir + name : dir + "/" + name;
}

const char *const kTagWriterLine = "The tag helper could not run or failed. Nothing was changed.";
const char *const kTagWriterHint = "It needs a Python with mutagen (beets' Python).";
const char *const kConflictLine = "The tags changed since this window read them. Nothing was written.";
const char *const kNoChangesLine = "Nothing to change: none of the picked changes applies. Nothing was written.";
const char *const kLockedLine = "Album busy: another intake command is working on it; try again when it ends.";
const char *const kNoTargetLine = "The library volume is not mounted, or the album's folder is outside the library.";
const char *const kMovedLine =
    "The album's folder isn't where intake placed it. If you moved or renamed it, use Find intake record for this "
    "folder\xE2\x80\xA6 on its rows.";
const char *const kNoJournalLine = "Intake's journal is not configured: library albums can't be read.";
const char *const kVerifyLine = "The write may be complete, but intake could not check it.";
const char *const kNoRecordLine = "Intake has no record of this folder. Albums placed before intake are not covered.";
const char *const kNoReplyLine = "The CLI ended without a reply. The album may hold a half-done tag write.";
const char *const kStaleLine = "This album was placed after the comparison was opened. Nothing was stored or written.";
const char *const kPlacingLine = "Intake is placing this album now. Nothing was stored or written.";

} // anonymous namespace

const char *const kTagSlowReadNote = "Reading the files is taking longer than usual; still waiting (up to 5 min)";
const char *const kTagByAudioNote = "Each read hashes every file again until the first tag write records this folder.";
const char *const kTagAudioOfferText =
    "Intake didn't find this folder by its path. It can compare the audio of every file with its records; that "
    "reads every file over the network and can take minutes.";
const char *const kTagOfflineTimeoutNote = "Reading the files took over 5 min; waiting for the full lookup";
const char *const kTagStoppedNote = "Stopped";
const char *const kTagStatusMovedNote =
    "The album's status changed since this window read it: read again; check the picks and click Apply again.";
const char *const kTagAnotherAlbumNote = "Another album was asked for: apply or close this one first";

std::string tagLaneBusyLine(const std::string &why) {
    return "Another intake command is running" + (why.empty() ? std::string() : " (" + why + ")") +
           ": try again when it ends";
}

// --- calls ---

bool tagCallIsWrite(TagCall call) {
    switch (call) {
        case TagCall::Apply:
        case TagCall::Clear:
        case TagCall::Undo:
        case TagCall::Recover: return true;
        default: return false;
    }
}

bool tagCallOnLookupRunner(TagCall call) {
    return call == TagCall::Lookup || call == TagCall::AudioLookup;
}

CliRequest tagRequest(TagCall call, const TagAddress &addr, const TagCallParams &params) {
    CliRequest r;
    r.command = call == TagCall::OfflineRead || call == TagCall::Lookup || call == TagCall::FolderRead ||
                        call == TagCall::AudioLookup
                    ? CliCommand::Tags
                    : CliCommand::TagApply;
    // The release: the folder for the folder calls and in a by-audio window
    // (or when the reply had no id), the id otherwise.
    const bool byDir = call == TagCall::FolderRead || call == TagCall::AudioLookup || addr.byAudio || addr.id.empty();
    if (byDir) {
        r.releaseDir = addr.releaseDir;
        r.incomeFolders = params.incomeFolders;
    } else {
        r.ids.push_back(addr.id);
    }
    // Every read of the comparison names the releases the user switched to:
    // an offline one too, or it would answer with the default release.
    if (r.command == CliCommand::Tags || call == TagCall::AllBetter) {
        r.mbRelease = params.mbRelease;
        r.discogsRelease = params.discogsRelease;
    }
    switch (call) {
        case TagCall::OfflineRead:
        case TagCall::FolderRead: r.offline = !addr.byAudio || call == TagCall::FolderRead; break;
        case TagCall::Lookup:
        case TagCall::AudioLookup: break;
        case TagCall::Preview:
            r.tagForm = TagApplyForm::Choices;
            r.choicesFile = params.choicesFile;
            r.dryRun = true;
            r.offline = !addr.byAudio;
            break;
        case TagCall::AllBetter:
            r.tagForm = TagApplyForm::AllBetter;
            r.filesFrom = params.filesFrom;
            r.dryRun = true;
            r.offline = !addr.byAudio;
            break;
        case TagCall::Apply:
            r.tagForm = TagApplyForm::Choices;
            r.choicesFile = params.choicesFile;
            r.rememberArtist = params.rememberArtist;
            break;
        case TagCall::Clear: r.tagForm = TagApplyForm::Clear; break;
        case TagCall::Undo:
            r.tagForm = TagApplyForm::Undo;
            r.undoId = params.undoId;
            break;
        case TagCall::Recover: r.tagForm = TagApplyForm::Recover; break;
    }
    return r;
}

TagWriteForm tagWriteFormFor(TagCall call, TagFilesFrom filesFrom) {
    switch (call) {
        case TagCall::Clear: return TagWriteForm::Clear;
        case TagCall::Undo: return TagWriteForm::Undo;
        case TagCall::Recover: return TagWriteForm::Recover;
        default: return filesFrom == TagFilesFrom::Library ? TagWriteForm::Write : TagWriteForm::Store;
    }
}

bool tagFormIsLibrary(TagWriteForm form) {
    return form == TagWriteForm::Write || form == TagWriteForm::Undo || form == TagWriteForm::Recover;
}

ActivityKind tagActivityKind(TagWriteForm form) {
    switch (form) {
        case TagWriteForm::Store: return ActivityKind::TagStore;
        case TagWriteForm::Write: return ActivityKind::TagWrite;
        case TagWriteForm::Undo: return ActivityKind::TagUndo;
        case TagWriteForm::Clear: return ActivityKind::TagClear;
        case TagWriteForm::Recover: return ActivityKind::TagRecover;
    }
    return ActivityKind::TagWrite;
}

std::string tagProgressActivity(TagCall call, TagFilesFrom filesFrom) {
    switch (call) {
        case TagCall::OfflineRead: return std::string("Reading the files") + kEllipsis;
        case TagCall::Lookup: return std::string("Looking up MusicBrainz and Discogs") + kEllipsis;
        case TagCall::FolderRead: return std::string("Looking for this folder in intake's records") + kEllipsis;
        case TagCall::AudioLookup: return std::string("Comparing the audio of every file") + kEllipsis;
        case TagCall::Preview: return std::string("Preparing the preview") + kEllipsis;
        case TagCall::AllBetter: return std::string("Picking the better values") + kEllipsis;
        case TagCall::Apply:
            return std::string(filesFrom == TagFilesFrom::Library ? "Writing tags" : "Storing tag picks") + kEllipsis;
        case TagCall::Clear: return std::string("Clearing the stored picks") + kEllipsis;
        case TagCall::Undo: return std::string("Undoing tag changes") + kEllipsis;
        case TagCall::Recover: return std::string("Finishing the interrupted tag write") + kEllipsis;
    }
    return std::string();
}

std::string tagProgressDetail(TagCall call, TagFilesFrom filesFrom) {
    const bool library = (call == TagCall::Apply && filesFrom == TagFilesFrom::Library) || call == TagCall::Undo ||
                         call == TagCall::Recover;
    return library ? "(a library write takes a few minutes)" : std::string();
}

// --- errors ---

TagErrorPlan tagErrorPlan(TagCall call, TagWriteForm form, const EnvelopeResult &envelope, bool libraryById) {
    TagErrorPlan plan;
    if (envelope.outcome == CliOutcome::Ok || envelope.outcome == CliOutcome::Cancelled) return plan;
    const bool write = tagCallIsWrite(call);
    const bool dryRun = call == TagCall::Preview || call == TagCall::AllBetter;
    const bool folder = call == TagCall::FolderRead || call == TagCall::AudioLookup;
    plan.detail = detailOf(envelope);

    if (envelope.outcome == CliOutcome::Timeout) {
        // Reads only: a write is never killed.
        if (call == TagCall::OfflineRead) {
            plan.line = kTagOfflineTimeoutNote;
            plan.error = false;
            plan.startLookup = true;
        } else {
            plan.line = "Intake did not answer within 5 min.";
        }
        return plan;
    }
    if (envelope.outcome == CliOutcome::NoCli) {
        if (write) {
            plan.line = kNoReplyLine;
            plan.reread = true;
            plan.rereadAllFiles = tagFormIsLibrary(form);
            plan.rootTooltip = true;
        } else {
            plan.line = "Intake could not be run or gave no usable reply.";
        }
        return plan;
    }

    // Failed (exit 2) or Partial: by the first code.
    const std::string code = firstCode(envelope);
    const CliError *e = firstError(envelope);
    if (write) {
        plan.reread = code != "E_LOCKED";
        plan.rereadAllFiles = tagFormIsLibrary(form) && code != "E_BAD_ARGS" && code != "E_LOCKED";
        plan.rootTooltip = code != "E_NO_CHANGES" && code != "E_BAD_STATUS";
    }
    if (code == "E_BAD_STATUS" && (write || dryRun)) {
        plan.decideByReread = true;
        plan.reread = true;
        plan.line = e ? renderError(*e) : std::string();
        return plan;
    }
    if (code == "E_TAG_CONFLICT" || code == "E_UNDO_CONFLICT") {
        plan.line = kConflictLine;
    } else if (code == "E_NO_CHANGES") {
        if (call == TagCall::AllBetter) {
            plan.line = "No better values to pick";
            plan.error = false;
        } else if (call == TagCall::Preview) {
            plan.line = "Nothing would change: none of the picked changes applies.";
            plan.error = false;
        } else {
            plan.line = kNoChangesLine;
        }
    } else if (code == "E_LOCKED") {
        plan.line = kLockedLine;
    } else if (code == "E_TAG_WRITER") {
        plan.line = kTagWriterLine;
        plan.detail += (plan.detail.empty() ? "" : "\n") + std::string(kTagWriterHint);
    } else if (code == "E_NO_TARGET") {
        plan.line = kNoTargetLine;
    } else if (code == "E_NOT_FOUND_OFFLINE" && call == TagCall::FolderRead) {
        plan.line = kTagAudioOfferText;
        plan.error = false;
        plan.button = TagNoticeButton::LookUpByAudio;
    } else if (code == "E_NOT_FOUND" && folder) {
        plan.line = kNoRecordLine;
    } else if (code == "E_NOT_FOUND" && libraryById) {
        plan.line = kMovedLine;
    } else if (code == "E_NO_JOURNAL") {
        plan.line = kNoJournalLine;
    } else if (code == "E_VERIFY" && write) {
        plan.line = kVerifyLine;
    } else if (code == "E_BAD_RULES") {
        plan.line = "The artist spelling list can't be read: " + (e ? e->msg : std::string());
    } else if (code == "E_BAD_STATUS") {
        // A read refused: the album is being placed (tags refuses placing).
        plan.line = kPlacingLine;
        plan.placing = true;
        plan.button = TagNoticeButton::Reopen;
    } else {
        plan.line = e ? renderError(*e) : envelope.detail;
    }
    return plan;
}

TagBadStatusPlan tagBadStatusPlan(TagCall call, TagFilesFrom sentFilesFrom, const EnvelopeResult &original,
                                  const EnvelopeResult &reread, const TagRelease *rereadRelease) {
    TagBadStatusPlan plan;
    plan.detail = detailOf(original);
    const bool write = tagCallIsWrite(call);
    if (reread.outcome != CliOutcome::Ok && firstCode(reread) == "E_BAD_STATUS") {
        plan.line = kPlacingLine;
        plan.button = TagNoticeButton::Reopen;
        plan.rootTooltip = write;
        plan.applyBlocked = true;
        return plan;
    }
    if (reread.outcome == CliOutcome::Ok && rereadRelease != nullptr && rereadRelease->filesFrom != sentFilesFrom &&
        rereadRelease->filesFrom != TagFilesFrom::Unknown) {
        plan.line = kStaleLine;
        plan.button = TagNoticeButton::Reopen;
        plan.rootTooltip = false;
        plan.reopenFirst = true;
        return plan;
    }
    // Another refusal (a status tag-apply refuses: the status line says
    // which).
    const CliError *e = firstError(original);
    plan.line = e ? renderError(*e) : original.detail;
    plan.rootTooltip = write;
    return plan;
}

// --- the end of a write ---

EnvelopeResult tagWriteEnvelope(const EnvelopeResult &envelope) {
    if (envelope.outcome != CliOutcome::Ok) return envelope;
    const TagApplyReply reply = parseTagApplyReply(envelope.data);
    return reply.ok ? envelope : hostNoCli(reply.error);
}

TagWriteEnd tagWriteEnd(TagWriteForm form, const EnvelopeResult &given, const std::string &label) {
    const EnvelopeResult envelope = tagWriteEnvelope(given);
    TagWriteEnd end;
    const std::string what = std::string("tag-apply (") + tagWriteFormWord(form) + ") on " + label;
    const bool library = tagFormIsLibrary(form);
    if (envelope.outcome == CliOutcome::Ok) {
        const TagApplyReply reply = parseTagApplyReply(envelope.data);
        end.clearsRootError = true;
        end.count = reply.applied.size();
        end.activity.skipped = reply.skipped.size();
        end.releaseDir = reply.releaseDir;
        if (form == TagWriteForm::Recover) {
            if (reply.recovered == "rolled_back") {
                end.activity.kind = ActivityKind::TagRecoverRolledBack;
            } else if (reply.recovered.empty()) {
                end.activity.kind = ActivityKind::TagRecoverNothing;
            }
        }
        if (library) {
            if (form == TagWriteForm::Recover || !reply.recovered.empty()) {
                // A recovery renames files in the release (Finish, or the
                // one a write or undo ran first): every file.
                end.reread = TagReread::AllFiles;
            } else {
                end.reread = TagReread::Applied;
                for (const TagApplyRow &row : reply.applied) {
                    if (row.pathNull || row.path.empty()) continue;
                    if (std::find(end.rereadPaths.begin(), end.rereadPaths.end(), row.path) == end.rereadPaths.end()) {
                        end.rereadPaths.push_back(row.path);
                    }
                }
            }
            end.firstWriteDone = true;
        }
        end.consoleLine = what + ": done, " + std::to_string(end.count) + " applied" +
                          (reply.skipped.empty() ? std::string()
                                                 : ", " + std::to_string(reply.skipped.size()) + " skipped") +
                          (form == TagWriteForm::Recover
                               ? " (" + (reply.recovered.empty() ? std::string("nothing owed") : reply.recovered) + ")"
                               : std::string());
        return end;
    }
    end.activity.succeeded = false;
    if (envelope.outcome == CliOutcome::NoCli) {
        end.noReply = true;
        end.activity.reason = "the CLI ended without a reply";
        end.activity.detail = what + ": the CLI ended without a reply (" + envelope.detail + ")";
        end.consoleLine = end.activity.detail;
        end.consoleError = true;
        end.rootTooltip = "tag-apply: the CLI ended without a reply";
        end.reread = library ? TagReread::AllFiles : TagReread::None;
        return end;
    }
    // Failed, Partial, Timeout (never for a TagWrite: kept generic).
    const std::string code = firstCode(envelope);
    const CliError *e = firstError(envelope);
    const std::string rendered = e ? renderError(*e) : envelope.detail;
    if (code == "E_NO_CHANGES") {
        end.activity.reason = "nothing to change";
    } else if (const char *known = e ? knownErrorText(code) : nullptr) {
        end.activity.reason = known;
    } else {
        end.activity.reason = rendered;
    }
    end.activity.detail = what + " failed: " + rendered;
    end.consoleLine = end.activity.detail;
    end.consoleError = code != "E_NO_CHANGES";
    if (code == "E_BAD_STATUS") {
        end.unseenTooltip = "tag-apply: " + rendered;
    } else if (code != "E_NO_CHANGES") {
        end.rootTooltip = "tag-apply: " + rendered;
    }
    end.rereadTags = code != "E_LOCKED";
    end.reread = library && code != "E_BAD_ARGS" && code != "E_LOCKED" ? TagReread::AllFiles : TagReread::None;
    return end;
}

TagErrorPlan tagAppliedPlan(TagWriteForm form, const TagApplyReply &reply) {
    TagErrorPlan plan;
    plan.error = false;
    const size_t n = reply.applied.size();
    const std::string count = std::to_string(n);
    switch (form) {
        case TagWriteForm::Store:
            plan.line = (n == 1 ? std::string("Stored 1 tag pick") : "Stored " + count + " tag picks") +
                        ": intake writes them into the library copies at Execute; the download files stay as they are.";
            break;
        case TagWriteForm::Write:
            plan.line = n == 1 ? std::string("Wrote 1 tag change.") : "Wrote " + count + " tag changes.";
            break;
        case TagWriteForm::Undo:
            plan.line = n == 1 ? std::string("Undid 1 tag change.") : "Undid " + count + " tag changes.";
            break;
        case TagWriteForm::Clear: plan.line = "Cleared the stored picks."; break;
        case TagWriteForm::Recover:
            plan.line = reply.recovered == "rolled_back" ? "Rolled back the interrupted tag write."
                        : reply.recovered.empty()       ? "Nothing to finish: no interrupted write was owed any more."
                                                        : "Finished the interrupted tag write.";
            break;
    }
    if (!reply.skipped.empty()) {
        plan.line += " " + std::to_string(reply.skipped.size()) +
                     (reply.skipped.size() == 1 ? " change was skipped:" : " changes were skipped:");
    }
    for (const TagApplyRow &row : reply.skipped) {
        const std::string where = row.pathNull || row.path.empty() ? std::string("the album") : row.path;
        plan.lines.push_back(row.field + " on " + where + ": " + tagSkippedText(row.reason));
    }
    if (!reply.replacedSpellings.empty()) {
        std::string names;
        for (const std::string &s : reply.replacedSpellings) names += (names.empty() ? "" : ", ") + s;
        plan.lines.push_back("Replaced in your spelling list: " + names);
    }
    if (form == TagWriteForm::Store && reply.hasTargetPath && reply.targetBefore != reply.targetAfter) {
        plan.lines.push_back("The target folder changes from " + reply.targetBefore + " to " + reply.targetAfter);
    }
    return plan;
}

std::string tagWriteReportLine(TagWriteForm form) {
    if (tagFormIsLibrary(form)) return "tag-apply: still writing after 10 s (library writes take minutes); not stopped";
    return std::string("tag-apply (") + tagWriteFormWord(form) + "): still running after 10 s; not stopped";
}

ActivityResult tagWriteDeadlineResult() {
    ActivityResult r;
    r.succeeded = false;
    r.reason = "no answer within 30 min";
    r.detail = "tag-apply: no answer after 30 minutes; it is not stopped and still holds intake's commands";
    return r;
}

std::string tagWriteStuckLine(const std::string &label, int pid) {
    return "tag-apply on " + label + " still running after 30 min (pid " + std::to_string(pid) +
           "); intake actions stay disabled until it ends. End that process to free them.";
}

std::string tagWriteNoReplyLine(const std::string &label) {
    return "tag-apply on " + label + " ended without a reply; open Edit library tags" + kEllipsis +
           " to check it and finish it";
}

std::string tagWriteQuitLine(const std::string &label) {
    return "tag-apply on " + label + " is still running; use Reload info in foobar2000 after it finishes";
}

// --- status ---

std::string tagApplyBlockedByStatus(std::string_view status) {
    if (status == "placing") return "Intake is placing this album; Apply waits until that ends";
    if (status == "new") return "The album is new again (not identified); intake can't apply tags to it";
    if (status == "rejected") return "The album was rejected; intake can't apply tags to it";
    return std::string();
}

std::string tagChoicesFileName(uint64_t serial) {
    return "tagchoices-" + std::to_string(serial) + ".json";
}

bool isTagChoicesFileName(std::string_view name) {
    const std::string_view prefix = "tagchoices-";
    const std::string_view suffix = ".json";
    if (name.size() <= prefix.size() + suffix.size()) return false;
    if (name.compare(0, prefix.size(), prefix) != 0) return false;
    if (name.compare(name.size() - suffix.size(), suffix.size(), suffix) != 0) return false;
    const std::string_view digits = name.substr(prefix.size(), name.size() - prefix.size() - suffix.size());
    for (char c : digits) {
        if (c < '0' || c > '9') return false;
    }
    return !digits.empty() && digits.size() <= 20;
}

bool writeTagChoicesFile(const std::string &dir, const std::string &name, const std::string &json, std::string &error) {
    if (!isTagChoicesFileName(name)) {
        error = "not a choices file name: " + name;
        return false;
    }
    struct stat st;
    if (!dir.empty() && lstat(dir.c_str(), &st) != 0 && errno == ENOENT) {
        if (mkdir(dir.c_str(), 0700) != 0 && errno != EEXIST) {
            error = "cannot create " + dir + ": " + strerror(errno);
            return false;
        }
    }
    const std::string path = joinPath(dir, name);
    ::unlink(path.c_str());
    int fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        error = "cannot create " + path + ": " + strerror(errno);
        return false;
    }
    size_t done = 0;
    while (done < json.size()) {
        const ssize_t n = ::write(fd, json.data() + done, json.size() - done);
        if (n > 0) {
            done += (size_t)n;
        } else if (n < 0 && errno != EINTR) {
            error = "cannot write " + path + ": " + strerror(errno);
            ::close(fd);
            ::unlink(path.c_str());
            return false;
        }
    }
    ::close(fd);
    return true;
}

size_t sweepTagChoicesFiles(const std::string &dir) {
    DIR *d = opendir(dir.c_str());
    if (!d) return 0;
    size_t n = 0;
    while (struct dirent *entry = readdir(d)) {
        if (!isTagChoicesFileName(entry->d_name)) continue;
        const std::string path = joinPath(dir, entry->d_name);
        struct stat st;
        if (lstat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode) && ::unlink(path.c_str()) == 0) n++;
    }
    closedir(d);
    return n;
}

} // namespace intake
