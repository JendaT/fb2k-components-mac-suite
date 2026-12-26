//
//  IntakeMutationResult.cpp
//  foo_jl_intake
//

#include "intake/IntakeMutationResult.h"

#include "intake/IntakeErrorMap.h"
#include "intake/IntakePath.h"

#include <algorithm>
#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

namespace {

const char *const kJoin = " \xC2\xB7 ";  // " U+00B7 "

std::string pathKey(const std::string &path, path::Style style) {
    std::string normalized;
    if (normalizePath(path, normalized, style) == PathStatus::Ok) return normalized;
    return path;
}

std::string rootsText(size_t n) {
    return std::to_string(n) + (n == 1 ? " root" : " roots");
}

struct FailedRoot {
    size_t index;  // into roots
    std::string key;
    std::string text;
};

bool idChar(char c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

// `msg` names `id` as a whole word ("no sidecar with id itk_0000000a").
bool namesId(const std::string &msg, const std::string &id) {
    if (id.empty()) return false;
    for (size_t at = msg.find(id); at != std::string::npos; at = msg.find(id, at + 1)) {
        const bool startOk = at == 0 || !idChar(msg[at - 1]);
        const size_t end = at + id.size();
        const bool endOk = end == msg.size() || !idChar(msg[end]);
        if (startOk && endOk) return true;
    }
    return false;
}

} // anonymous namespace

MutationOutcome summarizeMutation(CliCommand command, const std::vector<MutationRoot> &roots,
                                  const EnvelopeResult &envelope, const std::string &displayName, path::Style style) {
    MutationOutcome out;
    const std::string name = displayName.empty() ? std::string(cliCommandName(command)) : displayName;
    const CliOutcome outcome = envelope.outcome;
    // A mutating call's Timeout is the hard cap's kill (see the header).
    out.hardCap = outcome == CliOutcome::Timeout;

    if (outcome == CliOutcome::Cancelled) {
        out.consoleLine = name + ": cancelled";
        for (const MutationRoot &r : roots) out.failedWithoutError.push_back(r.id);
        return out;
    }

    // Who succeeded.
    std::unordered_set<std::string> inData;
    if (outcome == CliOutcome::Ok || outcome == CliOutcome::Partial) {
        for (const std::string &id : idsInData(envelope.data)) inData.insert(id);
    }
    std::vector<FailedRoot> failed;
    for (size_t i = 0; i < roots.size(); i++) {
        if (inData.count(roots[i].id)) {
            out.succeeded.push_back(roots[i].id);
        } else {
            failed.push_back({i, pathKey(roots[i].rootPath, style), std::string()});
        }
    }

    auto addText = [&name](std::string &into, const std::string &rendered) {
        if (into.empty()) {
            into = name + ": " + rendered;
        } else {
            into += kJoin;
            into += rendered;
        }
    };

    if (outcome == CliOutcome::NoCli || outcome == CliOutcome::Timeout) {
        // Host-synthesized: one entry, the whole call.
        const std::string rendered = envelope.errors.empty()
                                         ? std::string(outcome == CliOutcome::NoCli ? "Intake CLI not available"
                                                                                    : "Intake CLI timed out")
                                         : renderError(envelope.errors.front());
        for (FailedRoot &f : failed) addText(f.text, rendered);
    } else {
        // Pass 1: errors that name a root by id, so they never take another
        // root's place in pass 2's folder order.
        std::vector<bool> placed(envelope.errors.size(), false);
        std::vector<std::string> targetKeys;
        targetKeys.reserve(roots.size());
        for (const MutationRoot &r : roots) {
            targetKeys.push_back(r.targetPath.empty() ? std::string() : pathKey(r.targetPath, style));
        }
        auto hasTarget = [&roots, &targetKeys](size_t index, const std::string &path, const std::string &key) {
            const MutationRoot &r = roots[index];
            return !r.targetPath.empty() && (targetKeys[index] == key || r.targetPath == path);
        };
        for (size_t i = 0; i < envelope.errors.size(); i++) {
            const CliError &e = envelope.errors[i];
            if (e.hasPath && !e.path.empty()) {
                // 1. a path that is a named id: that root's (none when it
                // succeeded), never broadcast.
                for (const MutationRoot &r : roots) {
                    if (r.id == e.path) placed[i] = true;
                }
                if (placed[i]) {
                    for (FailedRoot &f : failed) {
                        if (roots[f.index].id != e.path) continue;
                        CliError shown = e;
                        shown.hasPath = false;
                        addText(f.text, renderError(shown));
                        break;
                    }
                    continue;
                }
                // 1c. a path that is a named root's target folder: the first
                // failed root with that target and no error yet, else the
                // last one; never broadcast. The path stays in the text.
                const std::string key = pathKey(e.path, style);
                for (size_t r = 0; r < roots.size() && !placed[i]; r++) placed[i] = hasTarget(r, e.path, key);
                if (!placed[i]) continue;
                FailedRoot *target = nullptr;
                FailedRoot *last = nullptr;
                for (FailedRoot &f : failed) {
                    if (!hasTarget(f.index, e.path, key)) continue;
                    last = &f;
                    if (f.text.empty()) {
                        target = &f;
                        break;
                    }
                }
                if (target == nullptr) target = last;
                if (target != nullptr) addText(target->text, renderError(e));
                continue;
            }
            // 1b. no path, but the msg names roots of the call ("no sidecar
            // with id itk_..."): it is theirs, never broadcast.
            bool namesAny = false;
            for (const MutationRoot &r : roots) {
                if (namesId(e.msg, r.id)) {
                    namesAny = true;
                    break;
                }
            }
            if (!namesAny) continue;
            placed[i] = true;
            for (FailedRoot &f : failed) {
                if (namesId(e.msg, roots[f.index].id)) addText(f.text, renderError(e));
            }
        }

        // Pass 2: folders, then the command's own errors.
        std::vector<const CliError *> general;
        for (size_t i = 0; i < envelope.errors.size(); i++) {
            if (placed[i]) continue;
            const CliError &e = envelope.errors[i];
            FailedRoot *target = nullptr;
            bool ownPath = false;
            if (e.hasPath && !e.path.empty()) {
                // 2. a folder: the first failed root there without an error,
                // else the last one there.
                const std::string key = pathKey(e.path, style);
                FailedRoot *last = nullptr;
                for (FailedRoot &f : failed) {
                    if (f.key != key && roots[f.index].rootPath != e.path) continue;
                    last = &f;
                    if (f.text.empty()) {
                        target = &f;
                        break;
                    }
                }
                if (target == nullptr) target = last;
                ownPath = target != nullptr;
            }
            if (target == nullptr) {
                general.push_back(&e);
                continue;
            }
            CliError shown = e;
            if (ownPath) shown.hasPath = false;
            addText(target->text, renderError(shown));
        }
        // 3. the command's own errors: every failed root left without one.
        if (!general.empty()) {
            std::vector<FailedRoot *> bare;
            for (FailedRoot &f : failed) {
                if (f.text.empty()) bare.push_back(&f);
            }
            for (FailedRoot *f : bare) {
                for (const CliError *e : general) addText(f->text, renderError(*e));
            }
        }
    }

    for (const FailedRoot &f : failed) {
        if (f.text.empty()) {
            out.failedWithoutError.push_back(roots[f.index].id);
        } else {
            out.rootErrors.emplace_back(roots[f.index].id, f.text);
        }
    }

    // The console line.
    std::string firstError;
    size_t errorCount = envelope.errors.size();
    if (!envelope.errors.empty()) {
        firstError = renderError(envelope.errors.front());
    } else if (!envelope.detail.empty()) {
        firstError = envelope.detail;
    }
    if (errorCount > 1) firstError += " (+" + std::to_string(errorCount - 1) + " more)";

    switch (outcome) {
        case CliOutcome::Ok:
            out.consoleLine = name + ": done for " + rootsText(out.succeeded.size());
            if (out.succeeded.size() != roots.size()) {
                out.consoleLine = name + ": done for " + std::to_string(out.succeeded.size()) + " of " +
                                  rootsText(roots.size());
            }
            break;
        case CliOutcome::Partial:
            out.consoleLine = name + ": done for " + std::to_string(out.succeeded.size()) + " of " +
                              rootsText(roots.size()) + "; " + firstError;
            out.isError = true;
            break;
        case CliOutcome::Failed:
        case CliOutcome::NoCli:
        case CliOutcome::Timeout:
            out.consoleLine = name + " failed for " + rootsText(roots.size()) + ": " +
                              (firstError.empty() ? std::string(cliOutcomeName(outcome)) : firstError);
            out.isError = true;
            break;
        case CliOutcome::Cancelled:
            break;
    }
    return out;
}

JL_COMPONENT_END
