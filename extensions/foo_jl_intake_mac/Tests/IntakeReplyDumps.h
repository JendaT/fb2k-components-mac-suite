//
//  IntakeReplyDumps.h
//  foo_jl_intake_mac
//
//  What each parser of the CLI's replies and of the component's own JSON
//  files made of a text, as "name=value" lines: IntakeReplyFixtureTests
//  compares them with the recorded ones. Plain C++ apart from the type that
//  parseJsonValue returns.
//

#pragma once

#include <cstdio>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <type_traits>
#include <vector>

#include "../src/Core/IntakeAutoScanResult.h"
#include "../src/Core/IntakeCapabilities.h"
#include "../src/Core/IntakeCollections.h"
#include "../src/Core/IntakeDoctor.h"
#include "../src/Core/IntakeEnvelope.h"
#include "../src/Core/IntakeExecutePlan.h"
#include "../src/Core/IntakeExecuteTracker.h"
#include "../src/Core/IntakeGcPlan.h"
#include "../src/Core/IntakeIncome.h"
#include "../src/Core/IntakePath.h"
#include "../src/Core/IntakeSetupModel.h"
#include "../src/Core/IntakeSidecarMembers.h"
#include "../src/Core/IntakeStatusModel.h"
#include "../src/Core/IntakeSwapPlanner.h"
#include "../src/Core/IntakeTagReview.h"
#include "../src/Core/IntakeVersionGate.h"

namespace reply_dumps {

using namespace intake;

using Lines = std::vector<std::string>;

// Printable ASCII as it is, any other byte as \xHH.
inline std::string escaped(std::string_view text) {
    std::string out;
    for (const char c : text) {
        const auto byte = static_cast<unsigned char>(c);
        if (byte >= 0x20 && byte < 0x7F && c != '\\') {
            out += c;
        } else {
            char hex[8];
            std::snprintf(hex, sizeof hex, "\\x%02X", byte);
            out += hex;
        }
    }
    return out;
}

class Dump {
public:
    Lines lines;

    // Names of the lines in this scope begin with `name`.
    template <class Body>
    void in(const std::string &name, Body body) {
        const size_t length = prefix_.size();
        prefix_ += name + ".";
        body();
        prefix_.resize(length);
    }
    void put(const std::string &name, std::string_view text) { line(name, '"' + escaped(text) + '"'); }
    void put(const std::string &name, const std::string &text) { put(name, std::string_view(text)); }
    void put(const std::string &name, const char *text) { put(name, std::string_view(text)); }
    template <class T>
        requires std::is_arithmetic_v<T> || std::is_enum_v<T>
    void put(const std::string &name, T value) {
        if constexpr (std::is_same_v<T, bool>) {
            line(name, value ? "true" : "false");
        } else if constexpr (std::is_floating_point_v<T>) {
            char text[40];
            std::snprintf(text, sizeof text, "%.17g", static_cast<double>(value));
            line(name, text);
        } else if constexpr (std::is_enum_v<T>) {
            line(name, "#" + std::to_string(static_cast<long long>(value)));
        } else {
            line(name, std::to_string(value));
        }
    }
    void put(const std::string &name, const std::optional<std::string> &text) {
        if (text) put(name, *text);
        else line(name, "none");
    }
    void put(const std::string &name, const std::vector<std::string> &list) {
        std::string text;
        for (const std::string &item : list) text += (text.empty() ? "\"" : ", \"") + escaped(item) + '"';
        line(name, "[" + text + "]");
    }
    template <class T, class Body>
    void each(const std::string &name, const std::vector<T> &list, Body body) {
        put(name + ".count", list.size());
        for (size_t i = 0; i < list.size(); i++) in(name + "." + std::to_string(i), [&] { body(list[i]); });
    }

private:
    void line(const std::string &name, const std::string &value) { lines.push_back(prefix_ + name + "=" + value); }
    std::string prefix_;
};

inline void versionInfo(Dump &d, const CliVersionInfo &v) {
    d.put("cli", v.cli);
    d.put("hasCommands", v.hasCommands);
    d.put("commands", v.commands);
    d.put("hasFeatures", v.hasFeatures);
    d.put("features", v.features);
}

inline Lines version(std::string_view text) {
    Dump d;
    const VersionGateResult gate = checkVersionGate(parseJsonValue(text));
    d.put("verdict", gateVerdictName(gate.verdict));
    d.put("detail", gate.detail);
    d.in("info", [&] { versionInfo(d, gate.info); });
    d.in("parsed", [&] { versionInfo(d, parseCliVersionInfo(parseJsonValue(text))); });
    return d.lines;
}

inline Lines status(std::string_view text) {
    Dump d;
    const StatusParseResult r = parseStatusRows(parseJsonValue(text));
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("dropped", r.dropped);
    d.put("idsInData", idsInData(parseJsonValue(text)));
    d.each("records", r.records, [&](const IntakeRecord &x) {
        d.put("id", x.id);
        d.put("rootPath", x.rootPath);
        d.put("rootKey", x.rootKey);
        d.put("status", intakeStatusName(x.status));
        d.put("statusText", x.statusText);
        d.put("needsReview", x.needsReview);
        d.put("albumartist", x.albumartist);
        d.put("album", x.album);
        d.put("hasProposal", x.hasProposal);
        d.put("targetCollection", x.proposal.targetCollection);
        d.put("hasConfidence", x.proposal.hasConfidence);
        d.put("confidence", x.proposal.confidence);
        d.put("rankedState", x.proposal.rankedState);
        d.each("ranked", x.proposal.ranked, [&](const RankedCandidate &c) {
            d.put("collection", c.collection);
            d.put("hasConfidence", c.hasConfidence);
            d.put("confidence", c.confidence);
        });
        d.put("assignedBy", x.proposal.assignedBy);
        d.put("assignedByText", x.proposal.assignedByText);
        d.put("targetPathState", x.proposal.targetPathState);
        d.put("targetPath", x.proposal.targetPath);
        d.put("hasPlaced", x.hasPlaced);
        d.put("placedVerified", x.placedVerified);
        d.put("placedTargetPath", x.placedTargetPath);
        d.put("placementBlocker", x.placementBlocker);
        d.put("tierEligible", x.tierEligible);
        d.put("qualitySummary", x.qualitySummary);
        d.put("reviewSignals", x.reviewSignals);
    });
    return d.lines;
}

inline Lines collections(std::string_view text) {
    Dump d;
    const CollectionsParseResult r = parseCollections(parseJsonValue(text), 4);
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("skipped", r.skipped);
    d.put("duplicates", r.duplicates);
    d.each("collections", r.collections, [&](const CollectionInfo &c) {
        d.put("name", c.name);
        d.put("hasArtists", c.hasArtists);
        d.put("artists", c.artists);
        d.put("hasReleases", c.hasReleases);
        d.put("releases", c.releases);
    });
    return d.lines;
}

inline Lines income(std::string_view text) {
    Dump d;
    const IncomeParseResult r = parseIncomeFolders(parseJsonValue(text));
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("skipped", r.skipped);
    d.each("folders", r.folders, [&](const IncomeFolder &f) {
        d.put("name", f.name);
        d.put("path", f.path);
        d.put("exists", f.exists);
    });
    return d.lines;
}

inline Lines doctor(std::string_view text) {
    Dump d;
    DoctorData r;
    std::string why;
    d.put("ok", parseDoctorData(parseJsonValue(text), r, why));
    d.put("why", why);
    d.put("python.path", r.python.path);
    d.put("python.source", r.python.source);
    d.put("python.version", r.python.version);
    d.put("python.error", r.python.error);
    d.put("beets", r.beets);
    d.put("mutagen", r.mutagen);
    d.put("shimScript", r.shimScript);
    d.put("tagIoScript", r.tagIoScript);
    d.put("shimOverride", r.shimOverride);
    d.each("tools", r.tools, [&](const auto &tool) {
        d.put("name", tool.first);
        d.put("path", tool.second);
    });
    d.put("discogsToken", r.discogsToken);
    d.put("discogsTokenFile", r.discogsTokenFile);
    return d.lines;
}

inline Lines init(std::string_view text) {
    Dump d;
    InitData r;
    std::string why;
    d.put("ok", parseInitData(parseJsonValue(text), r, why));
    d.put("why", why);
    d.put("rulesDir", r.rulesDir);
    d.put("dryRun", r.dryRun);
    d.put("files", r.files);
    d.put("found", r.found);
    return d.lines;
}

inline Lines bootstrap(std::string_view text) {
    Dump d;
    BootstrapData r;
    std::string why;
    d.put("ok", parseBootstrapData(parseJsonValue(text), r, why));
    d.put("why", why);
    d.put("out", r.out);
    d.put("collections", r.collections);
    d.put("artists", r.artists);
    d.put("labels", r.labels);
    d.put("releases", r.releases);
    d.put("unparsed", r.unparsed);
    d.put("readErrors", r.readErrors);
    d.put("readErrorPaths", r.readErrorPaths);
    d.put("report", r.report);
    return d.lines;
}

inline Lines executeDryRun(std::string_view text) {
    Dump d;
    const DryRunParse r = parseDryRunRows(parseJsonValue(text));
    d.put("isArray", r.isArray);
    d.put("skipped", r.skipped);
    d.each("rows", r.rows, [&](const DryRunRow &row) {
        d.put("id", row.id);
        d.put("rootPath", row.rootPath);
        d.put("targetPath", row.targetPath);
        d.put("hasFiles", row.hasFiles);
        d.put("files", row.files);
        d.put("hasArtifacts", row.hasArtifacts);
        d.put("artifacts", row.artifacts);
        d.put("hasShadows", row.hasShadows);
        d.put("skippedShadows", row.skippedShadows);
    });
    return d.lines;
}

inline Lines gcDryRun(std::string_view text) {
    Dump d;
    std::vector<GcConfirmRoot> roots(2);
    std::vector<MutationRoot> named(2);
    for (size_t i = 0; i < roots.size(); i++) {
        roots[i].root.id = named[i].id = i == 0 ? "itk_00000001" : "itk_00000002";
        roots[i].root.rootPath = named[i].rootPath = i == 0 ? "/income/One" : "/income/Two";
    }
    EnvelopeResult reply;
    reply.outcome = CliOutcome::Ok;
    reply.data = parseJsonValue(text);
    const GcListState state = applyGcDryRun(roots, named, reply);
    d.put("list", state.list);
    d.put("error", state.error);
    d.each("roots", roots, [&](const GcConfirmRoot &root) {
        d.put("listed", root.listed);
        d.put("listError", root.listError);
        d.each("files", root.gcFiles, [&](const GcListedFile &f) {
            d.put("path", f.path);
            d.put("kind", f.kind);
            d.put("to", f.to);
        });
    });
    return d.lines;
}

inline Lines scan(std::string_view text) {
    Dump d;
    const ScanReply r = readScanReply(parseJsonValue(text));
    d.put("counted", r.counted);
    d.put("writtenCount", r.writtenCount);
    d.put("keptCount", r.keptCount);
    d.each("written", r.written, [&](const ScanWrittenRoot &root) {
        d.put("id", root.id);
        d.put("rootPath", root.rootPath);
        d.put("status", root.status);
        d.put("tierEligible", root.tierEligible);
    });
    d.put("deferred", r.deferred);
    return d.lines;
}

inline void tagRow(Dump &d, const TagFieldRow &row) {
    d.put("field", row.field);
    d.put("alias", row.alias);
    d.put("path", row.path);
    d.put("writable", row.writable);
    d.each("current", row.current, [&](const TagCurrentGroup &g) {
        d.put("value", g.value);
        d.put("paths", g.paths);
    });
    d.each("candidates", row.candidates, [&](const TagCandidate &c) {
        d.put("source", c.source);
        d.put("sourceKey", c.sourceKey);
        d.put("value", c.value);
        d.put("hint", c.hint);
        d.put("hintRaw", c.hintRaw);
        d.put("reasons", c.reasons);
        std::vector<std::string> agree;
        for (const TagSource source : c.agree) agree.push_back(tagSourceKey(source));
        d.put("agree", agree);
    });
}

inline void tagSource(Dump &d, const TagSourceRelease &s) {
    d.put("present", s.present);
    d.put("releaseId", s.releaseId);
    d.put("hasDistance", s.hasDistance);
    d.put("distance", s.distance);
    d.put("search", s.search);
    d.each("alternatives", s.alternatives, [&](const TagAlternative &a) {
        d.put("releaseId", a.releaseId);
        d.put("title", a.title);
        d.put("date", a.date);
        d.put("country", a.country);
        d.put("format", a.format);
        d.put("catno", a.catno);
        d.put("hasDistance", a.hasDistance);
        d.put("distance", a.distance);
        d.put("trackCount", a.trackCount);
    });
}

inline Lines tags(std::string_view text) {
    Dump d;
    const TagsParseResult r = parseTagsReply(parseJsonValue(text), {"itk_00000001", ""});
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("skipped", r.skipped);
    const TagRelease &x = r.release;
    d.put("id", x.id);
    d.put("rootPath", x.rootPath);
    d.put("releaseDir", x.releaseDir);
    d.put("status", x.status);
    d.put("filesFrom", x.filesFrom);
    d.put("filesFromRaw", x.filesFromRaw);
    d.put("tidal", x.tidal);
    d.in("mb", [&] { tagSource(d, x.mb); });
    d.in("discogs", [&] { tagSource(d, x.discogs); });
    d.put("canonical", x.canonical);
    d.put("mbAlignment", x.mbAlignment);
    d.put("discogsAlignment", x.discogsAlignment);
    d.each("album", x.album, [&](const TagFieldRow &row) { tagRow(d, row); });
    d.each("tracks", x.tracks, [&](const TagTrack &t) {
        d.put("path", t.path);
        d.put("disc", t.disc);
        d.put("track", t.track);
        d.put("writable", t.writable);
        d.put("notWritableReason", t.notWritableReason);
        d.each("fields", t.fields, [&](const TagFieldRow &row) { tagRow(d, row); });
    });
    d.each("notWritable", x.notWritable, [&](const auto &entry) {
        d.put("path", entry.first);
        d.put("reason", entry.second);
    });
    d.in("choices", [&] {
        const TagStoredChoices &c = x.choices;
        d.put("present", c.present);
        d.put("stale", c.stale);
        d.put("written", c.written);
        d.put("by", c.by);
        d.put("madeAt", c.madeAt);
        d.put("appliedAt", c.appliedAt);
        d.put("releaseMb", c.releaseMb);
        d.put("releaseDiscogs", c.releaseDiscogs);
        d.each("changes", c.changes, [&](const TagStoredChange &change) {
            d.put("path", change.path);
            d.put("field", change.field);
            d.put("source", change.source);
            d.put("value", change.value);
        });
    });
    d.each("undo", x.undo, [&](const TagUndoRecord &u) {
        d.put("undoId", u.undoId);
        d.put("ts", u.ts);
        d.put("state", u.state);
        d.put("tagChanges", u.tagChanges);
    });
    d.put("issues", x.issues);
    d.put("recoveryPending", x.recoveryPending);
    d.put("writeInProgress", x.writeInProgress);
    return d.lines;
}

inline Lines tagApply(std::string_view text) {
    Dump d;
    const TagApplyReply r = parseTagApplyReply(parseJsonValue(text));
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("id", r.id);
    d.put("rootPath", r.rootPath);
    d.put("releaseDir", r.releaseDir);
    d.put("mode", r.mode);
    d.put("recovered", r.recovered);
    d.put("undoId", r.undoId);
    const auto row = [&](const TagApplyRow &x) {
        d.put("path", x.path);
        d.put("pathNull", x.pathNull);
        d.put("field", x.field);
        d.put("scope", x.scope);
        d.put("source", x.source);
        d.put("reason", x.reason);
        d.put("before", x.before);
        d.put("after", x.after);
    };
    d.each("applied", r.applied, row);
    d.each("skipped", r.skipped, row);
    d.put("hasTargetPath", r.hasTargetPath);
    d.put("targetBefore", r.targetBefore);
    d.put("targetAfter", r.targetAfter);
    d.put("replacedSpellings", r.replacedSpellings);
    d.put("issues", r.issues);
    return d.lines;
}

inline Lines sidecar(std::string_view text) {
    Dump d;
    std::vector<std::string> paths;
    bool singles = false;
    d.put("members.ok", parseSidecarMemberPaths(text, paths, &singles));
    d.put("members.paths", paths);
    d.put("members.singles", singles);
    std::vector<SidecarFile> files;
    std::string id;
    bool isVirtual = false;
    d.put("files.ok", parseSidecarFiles(text, files, &id, &isVirtual));
    d.put("files.id", id);
    d.put("files.isVirtual", isVirtual);
    d.each("files", files, [&](const SidecarFile &f) {
        d.put("path", f.path);
        d.put("shadow", f.shadow);
    });
    return d.lines;
}

inline Lines runFile(std::string_view text) {
    Dump d;
    RunFile r;
    std::string error;
    const bool ok = parseRunFile(text, r, error);
    d.put("ok", ok);
    d.put("error", error);
    d.put("command", cliCommandName(r.command));
    d.put("provisional", r.provisional);
    d.put("pid", r.pid);
    d.put("start.seconds", r.start.seconds);
    d.put("start.micros", r.start.micros);
    d.put("ids", r.ids);
    d.put("rootPaths", r.rootPaths);
    d.put("output", r.output);
    d.put("recorded", r.followUps.recorded);
    d.put("swap", r.followUps.swap);
    d.put("deleteLocal", r.followUps.deleteLocal);
    d.put("form", tagWriteFormWord(r.tagForm));
    d.put("releaseDir", r.releaseDir);
    d.put("undoId", r.undoId);
    d.put("label", r.label);
    // What is written back: the file's own form.
    if (ok) d.put("written", formatRunFile(r));
    return d.lines;
}

inline Lines envelope(const EnvelopeResult &r) {
    Dump d;
    d.put("outcome", cliOutcomeName(r.outcome));
    d.put("detail", r.detail);
    d.put("hasData", r.data != nullptr);
    d.put("ids", idsInData(r.data));
    d.each("errors", r.errors, [&](const CliError &e) {
        d.put("code", e.code);
        d.put("msg", e.msg);
        d.put("hasPath", e.hasPath);
        d.put("path", e.path);
        d.put("hasNoRules", e.noRules.has_value());
        if (e.noRules) {
            d.put("pathExists", e.noRules->pathExists);
            d.put("found", e.noRules->found);
        }
    });
    return d.lines;
}

struct Reply {
    const char *name;  // fixtures/replies/<name>.json and <name>.txt
    Lines (*dump)(std::string_view text);
};

inline const std::vector<Reply> &replies() {
    static const std::vector<Reply> all = {
        {"version", version},   {"status", status},
        {"collections", collections}, {"income", income},
        {"doctor", doctor},     {"init", init},
        {"bootstrap", bootstrap}, {"execute-dry-run", executeDryRun},
        {"gc-dry-run", gcDryRun}, {"scan", scan},
        {"tags", tags},         {"tag-apply", tagApply},
        {"sidecar", sidecar},   {"run-execute", runFile},
        {"run-tag-write", runFile},
        {"envelope-0", [](std::string_view text) { return envelope(parseEnvelope(text, 0)); }},
        {"envelope-1", [](std::string_view text) { return envelope(parseEnvelope(text, 1)); }},
        {"envelope-2", [](std::string_view text) { return envelope(parseEnvelope(text, 2)); }},
        {"detached", [](std::string_view text) { return envelope(parseDetachedOutput(text)); }},
    };
    return all;
}

} // namespace reply_dumps
