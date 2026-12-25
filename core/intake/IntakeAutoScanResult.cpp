//
//  IntakeAutoScanResult.cpp
//  foo_jl_intake
//

#include "intake/IntakeAutoScanResult.h"

#include <unordered_set>

#include "common/Numbers.h"
#include "intake/IntakeJson.h"
#include "intake/IntakePath.h"

JL_COMPONENT_BEGIN(intake)

namespace {

const Json::Array *arrayIn(const Json &object, std::string_view key) {
    const Json *value = object.find(key);
    return value != nullptr ? value->asArray() : nullptr;
}

std::string plural(size_t n, const char *one, const char *many) {
    return std::to_string(n) + " " + (n == 1 ? one : many);
}

std::string secondsText(double seconds) {
    return num::fixed(seconds < 0 ? 0.0 : seconds, 1) + " s";
}

// "CODE: msg" (no path), for the status bar's short reason.
std::string shortError(const CliError &e) {
    if (e.msg.empty()) return e.code;
    return e.code.empty() ? e.msg : e.code + ": " + e.msg;
}

std::string longError(const CliError &e) {
    std::string out = shortError(e);
    if (e.hasPath && !e.path.empty()) out += (out.empty() ? "" : " ") + std::string("(") + e.path + ")";
    return out;
}

// The written roots `known` names, each once: the scan rebuilt them.
size_t updatedRoots(const ScanReply &reply, const std::function<bool(const std::string &)> &known) {
    if (!known) return 0;
    std::unordered_set<std::string> seen;
    size_t n = 0;
    for (const ScanWrittenRoot &root : reply.written) {
        if (known(root.id) && seen.insert(root.id).second) n++;
    }
    return n;
}

ActivityResult failedWith(std::string reason, const std::string &line) {
    ActivityResult r;
    r.succeeded = false;
    r.reason = std::move(reason);
    r.detail = line;
    return r;
}

} // anonymous namespace

ScanReply readScanReply(const Json &data) {
    ScanReply reply;
    const Json::Array *blocks = data.asArray();
    if (blocks == nullptr) return reply;
    for (const Json &block : *blocks) {
        if (const Json::Array *written = arrayIn(block, "written")) {
            reply.counted = true;
            reply.writtenCount += written->size();
            for (const Json &row : *written) {
                ScanWrittenRoot root;
                root.id = textOrEmpty(row.find("id"));
                if (root.id.empty()) continue;
                root.rootPath = textOrEmpty(row.find("root_path"));
                root.status = textOrEmpty(row.find("status"));
                root.tierEligible = textOrEmpty(row.find("tier_eligible"));
                reply.written.push_back(std::move(root));
            }
        }
        if (const Json::Array *kept = arrayIn(block, "kept")) {
            reply.counted = true;
            reply.keptCount += kept->size();
        }
        if (const Json::Array *deferred = arrayIn(block, "deferred")) {
            for (const Json &path : *deferred) {
                std::string text = textOrEmpty(&path);
                if (!text.empty()) reply.deferred.push_back(std::move(text));
            }
        }
    }
    return reply;
}

std::string autoScanErrorsText(const std::vector<CliError> &errors) {
    constexpr size_t kShown = 3;
    std::string out;
    for (size_t i = 0; i < errors.size() && i < kShown; i++) {
        out += (out.empty() ? "" : "; ") + longError(errors[i]);
    }
    if (errors.size() > kShown) out += " (+" + std::to_string(errors.size() - kShown) + " more)";
    return out;
}

ScanFollowUp proposeAfterScan(const std::string &income, const std::string &incomePath, CliOutcome scanOutcome,
                              const ScanReply &reply, bool skipLowQuality, path::Style style) {
    ScanFollowUp out;
    if (scanOutcome != CliOutcome::Ok && scanOutcome != CliOutcome::Partial) return out;

    std::string incomeKey;
    const bool haveIncomeKey = normalizePath(incomePath, incomeKey, style) == PathStatus::Ok;
    std::string rootKey;
    std::unordered_set<std::string> seen;
    for (const ScanWrittenRoot &w : reply.written) {
        if (!seen.insert(w.id).second) continue;
        if (w.status != "resolved") {
            out.skipped.push_back(w.id + " (" + (w.status.empty() ? std::string("no status") : w.status) + ")");
            continue;
        }
        if (haveIncomeKey && normalizePath(w.rootPath, rootKey, style) == PathStatus::Ok && rootKey == incomeKey) {
            out.skipped.push_back(w.id + " (the income folder itself)");
            continue;
        }
        if (skipLowQuality && w.tierEligible == "reject") {
            out.skipped.push_back(w.id + " (quality too low)");
            continue;
        }
        out.propose.push_back(w.id);
        out.roots.push_back(MutationRoot{w.id, w.rootPath, IntakeStatus::Resolved, std::string()});
    }

    if (!out.skipped.empty()) {
        out.skippedLine = "auto-scan: " + income + ": no propose for " + plural(out.skipped.size(), "root", "roots") +
                          ": ";
        for (size_t i = 0; i < out.skipped.size(); i++) {
            if (i) out.skippedLine += ", ";
            out.skippedLine += out.skipped[i];
        }
    }
    return out;
}

std::string autoScanProposeStartLine(const std::string &income, const std::vector<std::string> &ids) {
    std::string out = "propose: starting after auto-scan of " + income + " for " + plural(ids.size(), "root", "roots") +
                      ":";
    for (const std::string &id : ids) out += " " + id;
    return out;
}

std::string autoScanProposeBudgetLine(const std::string &income) {
    return "propose: still running after auto-scan of " + income +
           " (E_CLI_TIMEOUT: no reply after 10 s; the propose continues)";
}

std::string autoScanStartLine(const std::string &income, bool startup, bool rescan) {
    return "auto-scan: scanning income " + income +
           (startup ? " (startup)" : rescan ? " (archives left)" : " (new files)");
}

std::string autoScanNoProgressLine(const std::string &income, size_t archives) {
    return "auto-scan: " + income + ": " + plural(archives, "archive", "archives") +
           " left after a scan that made no progress; scan it by hand";
}

std::string autoScanBudgetLine(const std::string &income) {
    return "auto-scan: " + income + " still running (E_CLI_TIMEOUT: no reply after 10 s; the scan continues)";
}

AutoScanOutcome autoScanOutcome(const std::string &income, const CliResult &result, const AutoScanContext &context) {
    AutoScanOutcome out;
    const EnvelopeResult &envelope = result.envelope;
    const std::string prefix = "auto-scan: " + income;
    const std::string errors = autoScanErrorsText(envelope.errors);
    const std::string firstError = envelope.errors.empty() ? std::string() : shortError(envelope.errors.front());
    const std::string failedLine = prefix + " failed" + (errors.empty() ? std::string() : ": " + errors);

    switch (envelope.outcome) {
        case CliOutcome::Ok:
        case CliOutcome::Partial: {
            out.reply = readScanReply(envelope.data);
            const size_t updated = updatedRoots(out.reply, context.knownRoot);
            out.newRoots = out.reply.writtenCount - updated;
            if (context.defersScans) out.deferred = autoScanDeferredKeys(out.reply.deferred, context.style);
            const size_t left = out.deferred.size();
            const bool noProgress = left > 0 && out.deferred == context.deferredBefore;

            std::string counts;
            if (out.reply.counted) {
                counts = plural(out.newRoots, "new root", "new roots");
                if (updated > 0) counts += ", " + std::to_string(updated) + " updated";
                counts += ", " + std::to_string(out.reply.keptCount) + " kept";
            }
            if (left > 0) {
                counts += (counts.empty() ? "" : ", ") + std::to_string(left) + " deferred";
                if (!noProgress && context.rescans) counts += "; scanning again";
            }
            const bool partial = envelope.outcome == CliOutcome::Partial;
            out.line = prefix + " done in " + secondsText(result.process.elapsedSeconds);
            if (partial) out.line += " with errors";
            if (!counts.empty()) out.line += ": " + counts;
            if (partial) {
                if (!errors.empty()) out.line += (counts.empty() ? ": " : "; ") + errors;
                out.activity = failedWith(firstError, out.line);
            } else if (noProgress) {
                out.activity = failedWith(plural(left, "archive", "archives") + " left, no progress", out.line);
            } else {
                out.activity.updated = updated;
                out.activity.archivesLeft = left;
            }
            break;
        }
        case CliOutcome::Failed:
            out.line = failedLine;
            out.activity = failedWith(firstError, out.line);
            break;
        case CliOutcome::NoCli:
            out.exit = AutoScanExit::Refused;
            out.line = failedLine;
            out.activity = failedWith(firstError, out.line);
            break;
        case CliOutcome::Timeout:
            out.exit = AutoScanExit::CapKilled;
            out.line = failedLine;
            // Short for the narrow status bar pill ("Scan failed: hit the
            // 15-min limit"); the line keeps the full error.
            out.activity = failedWith(kActivityHardCapReason, out.line);
            break;
        case CliOutcome::Cancelled:
            out.line = prefix + " cancelled";
            out.activity = failedWith("cancelled", out.line);
            break;
    }
    return out;
}

JL_COMPONENT_END
