//
//  IntakeStatusModel.cpp
//  foo_jl_intake
//

#include "intake/IntakeStatusModel.h"

#include "intake/IntakeJson.h"
#include "intake/IntakeLog.h"
#include "intake/IntakePath.h"

#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr size_t kDropLogLimit = 10;

// A JSON number (not a boolean).
bool numberValue(const Json *value, double &out) {
    if (!value || !value->isNumber()) return false;
    out = *value->numberAsDouble();
    return true;
}

const Json *objectOf(const Json *value) {
    return value && value->asObject() ? value : nullptr;
}

// The whole string, a NUL in it included.
std::string stringValue(const Json *value) {
    const std::string *text = stringOf(value);
    return text ? *text : std::string();
}

void parseProposal(const Json &dict, IntakeProposal &p) {
    p.targetCollection = stringValue(dict.find("target_collection"));
    p.hasConfidence = numberValue(dict.find("confidence"), p.confidence);

    const Json *ranked = dict.find("ranked");
    if (const Json::Array *list = ranked ? ranked->asArray() : nullptr) {
        for (const Json &entry : *list) {
            const std::string *collection = stringOf(entry.find("collection"));
            if (!collection) continue;
            RankedCandidate c;
            c.collection = *collection;
            c.hasConfidence = numberValue(entry.find("confidence"), c.confidence);
            p.ranked.push_back(std::move(c));
        }
        // Decided after the filter: Present promises ranked[0]. An array with
        // no usable entry says nothing, like a ranked that is not an array.
        if (list->empty()) {
            p.rankedState = RankedState::Empty;
        } else if (!p.ranked.empty()) {
            p.rankedState = RankedState::Present;
        } else {
            logDebug("status: proposal.ranked has no usable entry; treated as absent");
        }
    }

    if (const std::string *assignedBy = stringOf(dict.find("assigned_by"))) {
        p.assignedByText = *assignedBy;
        if (p.assignedByText == "engine") {
            p.assignedBy = AssignedBy::Engine;
        } else if (p.assignedByText == "user") {
            p.assignedBy = AssignedBy::User;
        } else {
            p.assignedBy = AssignedBy::Other;
        }
    }

    const Json *targetPath = dict.find("target_path");
    if (targetPath && targetPath->isNull()) {
        p.targetPathState = TargetPathState::Null;
    } else if (const std::string *path = stringOf(targetPath)) {
        p.targetPath = *path;
        p.targetPathState = p.targetPath.empty() ? TargetPathState::Null : TargetPathState::Set;
    }
}

struct DropLog {
    size_t count = 0;

    void drop(size_t index, const std::string &id, const char *why) {
        count++;
        if (count > kDropLogLimit) return;
        std::string line = "status row " + std::to_string(index);
        if (!id.empty()) line += " (" + id + ")";
        line += " dropped: ";
        line += why;
        logInfo(line);
    }

    void summary() const {
        if (count > kDropLogLimit) {
            logInfo("status: " + std::to_string(count) + " rows dropped (" +
                    std::to_string(kDropLogLimit) + " logged)");
        }
    }
};

} // anonymous namespace

const char *intakeStatusName(IntakeStatus status) {
    switch (status) {
        case IntakeStatus::New: return "new";
        case IntakeStatus::Resolved: return "resolved";
        case IntakeStatus::Proposed: return "proposed";
        case IntakeStatus::Approved: return "approved";
        case IntakeStatus::Placing: return "placing";
        case IntakeStatus::Placed: return "placed";
        case IntakeStatus::GcDone: return "gc_done";
        case IntakeStatus::Rejected: return "rejected";
        case IntakeStatus::Unknown: return "unknown";
    }
    return "unknown";
}

IntakeStatus intakeStatusFromString(const std::string &text) {
    if (text == "new") return IntakeStatus::New;
    if (text == "resolved") return IntakeStatus::Resolved;
    if (text == "proposed") return IntakeStatus::Proposed;
    if (text == "approved") return IntakeStatus::Approved;
    if (text == "placing") return IntakeStatus::Placing;
    if (text == "placed") return IntakeStatus::Placed;
    if (text == "gc_done") return IntakeStatus::GcDone;
    if (text == "rejected") return IntakeStatus::Rejected;
    return IntakeStatus::Unknown;
}

StatusParseResult parseStatusRows(const Json &data, path::Style style) {
    StatusParseResult result;
    const Json::Array *rows = data.asArray();
    if (!rows) {
        result.error = "status data is not an array";
        return result;
    }
    result.ok = true;
    result.records.reserve(rows->size());
    std::unordered_set<std::string> seen;
    seen.reserve(rows->size());
    DropLog drops;

    size_t index = 0;
    for (const Json &row : *rows) {
        const size_t i = index++;
        if (!row.asObject()) {
            drops.drop(i, std::string(), "not an object");
            continue;
        }
        IntakeRecord r;
        r.id = stringValue(row.find("id"));
        if (r.id.empty()) {
            drops.drop(i, std::string(), "no id");
            continue;
        }
        r.rootPath = stringValue(row.find("root_path"));
        if (r.rootPath.empty()) {
            drops.drop(i, r.id, "no root_path");
            continue;
        }
        const PathStatus pathStatus = normalizePath(r.rootPath, r.rootKey, style);
        if (pathStatus != PathStatus::Ok) {
            drops.drop(i, r.id, (std::string("root_path is ") + pathStatusName(pathStatus)).c_str());
            continue;
        }
        r.statusText = stringValue(row.find("status"));
        if (r.statusText.empty()) {
            drops.drop(i, r.id, "no status");
            continue;
        }
        if (!seen.insert(r.id).second) {
            drops.drop(i, r.id, "repeated id");
            continue;
        }
        r.status = intakeStatusFromString(r.statusText);
        if (r.status == IntakeStatus::Unknown) {
            logDebug("status row " + std::to_string(i) + " (" + r.id + "): unknown status \"" +
                     r.statusText + "\", renders nothing");
        }

        r.needsReview = isTrue(row.find("needs_review"));

        if (const Json *cluster = objectOf(row.find("cluster"))) {
            r.albumartist = stringValue(cluster->find("albumartist"));
            r.album = stringValue(cluster->find("album"));
        }

        if (const Json *proposal = objectOf(row.find("proposal"))) {
            r.hasProposal = true;
            parseProposal(*proposal, r.proposal);
        }

        if (const Json *placed = objectOf(row.find("placed"))) {
            r.hasPlaced = true;
            r.placedVerified = isTrue(placed->find("verified"));
            r.placedTargetPath = stringValue(placed->find("target_path"));
        }

        r.placementBlocker = stringValue(row.find("placement_blocker"));
        if (const Json *quality = objectOf(row.find("quality"))) {
            r.tierEligible = stringValue(quality->find("tier_eligible"));
            r.qualitySummary = stringValue(quality->find("summary"));
        }
        const Json *signals = row.find("review_signals");
        if (signals && signals->asArray()) {
            for (const Json &signal : *signals->asArray()) {
                std::string word = stringValue(&signal);
                if (!word.empty()) r.reviewSignals.push_back(std::move(word));
            }
        }

        result.records.push_back(std::move(r));
    }
    drops.summary();
    result.dropped = drops.count;
    return result;
}

JL_COMPONENT_END
