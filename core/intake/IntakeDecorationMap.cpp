//
//  IntakeDecorationMap.cpp
//  foo_jl_intake
//

#include "intake/IntakeDecorationMap.h"

#include "intake/IntakeGroupBadge.h"
#include "intake/IntakeReviewRule.h"
#include "intake/IntakeStatusModel.h"
#include "intake/IntakeTargetPath.h"

#include <algorithm>

JL_COMPONENT_BEGIN(intake)

const char *const kTooltipNeedsReview = "needs review";
const char *const kTooltipPlacing = "placing \xE2\x80\x94 see intake status";  // U+2014 em dash
const char *const kTooltipSlotPending = "slot pending";
const char *const kTooltipStatusPrefix = "Intake: ";
const char *const kTooltipTargetPrefix = "Target: ";
const char *const kTooltipNoTarget = "No target yet: Propose (or Assign to a collection first)";
const char *const kTooltipCannotBePlaced = "Target: none, cannot be placed (see intake status)";

namespace {

const char *const kDot = " \xC2\xB7 ";  // a middle dot (U+00B7) between spaces

void appendLine(std::string &tooltip, const std::string &line) {
    if (line.empty()) return;
    if (!tooltip.empty()) tooltip += '\n';
    tooltip += line;
}

// The flag as the table shows it: new, resolved and proposed carry
// needs_review; approve clears it, and a stray flag later is ignored.
bool showsNeedsReview(const IntakeRecord &record) {
    if (!record.needsReview) return false;
    return record.status == IntakeStatus::New || record.status == IntakeStatus::Resolved ||
           record.status == IntakeStatus::Proposed;
}

// Statuses whose null target_path reads "slot pending" (doc 04 v1.2).
bool canBeSlotPending(IntakeStatus status) {
    return status == IntakeStatus::New || status == IntakeStatus::Resolved || status == IntakeStatus::Proposed ||
           status == IntakeStatus::Approved;
}

std::string slotPendingLine(const std::string &collection) {
    if (collection.empty()) return std::string(kTooltipTargetPrefix) + kTooltipSlotPending;
    return std::string(kTooltipTargetPrefix) + collection + kDot + kTooltipSlotPending;
}

std::string targetLine(const IntakeRecord &record) {
    // CLI 0.5.0 says why there is no target, with or without a proposal.
    const bool hasTarget = record.hasProposal && record.proposal.targetPathState == TargetPathState::Set;
    if (!record.placementBlocker.empty() && !hasTarget && canBeSlotPending(record.status)) {
        if (record.placementBlocker == kBlockerSinglesSlot) return slotPendingLine(record.proposal.targetCollection);
        return std::string(kTooltipTargetPrefix) + "none, " + placementBlockerText(record);
    }
    if (!record.hasProposal) {
        return record.status == IntakeStatus::Resolved ? std::string(kTooltipNoTarget) : std::string();
    }
    const IntakeProposal &p = record.proposal;
    switch (p.targetPathState) {
        case TargetPathState::Set: {
            const std::string shown = displayTargetPath(p.targetPath, p.targetCollection);
            return shown.empty() ? std::string() : std::string(kTooltipTargetPrefix) + shown;
        }
        case TargetPathState::Null:
            if (!canBeSlotPending(record.status)) return std::string();
            // Only a singles root waits for a slot; any other null target
            // (tier reject, no album name, a tier not configured) is final.
            if (!record.singlesRoot) return std::string(kTooltipCannotBePlaced);
            return slotPendingLine(p.targetCollection);
        case TargetPathState::Unknown:
            // CLI 0.2.1 sends no target_path: the collection is all there is.
            if (p.targetCollection.empty()) return std::string();
            return std::string(kTooltipTargetPrefix) + p.targetCollection;
    }
    return std::string();
}

std::string assignedLine(const IntakeRecord &record) {
    if (!record.hasProposal) return std::string();
    const IntakeProposal &p = record.proposal;
    const std::string confidence =
        p.hasConfidence ? " (confidence " + formatConfidence(p.confidence) + ")" : std::string();
    switch (p.assignedBy) {
        case AssignedBy::User:
            return "Assigned by you";
        case AssignedBy::Engine:
            return "Assigned by the engine" + confidence;
        case AssignedBy::Other:
            return "Assigned by " + p.assignedByText + confidence;
        case AssignedBy::Unknown:
            // CLI 0.2.1: who assigned is not said.
            return p.hasConfidence ? "Confidence " + formatConfidence(p.confidence) : std::string();
    }
    return std::string();
}

// "needs review", with the CLI's reasons when it gives any.
std::string reviewText(const IntakeRecord &record) {
    std::string out = kTooltipNeedsReview;
    const char *separator = ": ";
    for (const std::string &signal : record.reviewSignals) {
        out += separator + reviewSignalText(signal);
        separator = ", ";
    }
    return out;
}

// The tooltip of a row whose status renders (statusHasVisual), one line
// each: status, placing note, target, who assigned, last error.
std::string tooltipFor(const IntakeRecord &record) {
    std::string tooltip;
    std::string status = std::string(kTooltipStatusPrefix) + intakeStatusLabel(record.status);
    if (showsNeedsReview(record)) status += kDot + reviewText(record);
    appendLine(tooltip, status);
    if (record.status == IntakeStatus::Placing) appendLine(tooltip, kTooltipPlacing);
    appendLine(tooltip, targetLine(record));
    appendLine(tooltip, assignedLine(record));
    appendLine(tooltip, record.lastError);
    return tooltip;
}

} // anonymous namespace

std::string placementBlockerText(const IntakeRecord &record) {
    const std::string &blocker = record.placementBlocker;
    if (blocker.empty()) return std::string();
    if (blocker == kBlockerNoCollection) return "no matching collection (assign one)";
    if (blocker == kBlockerSinglesSlot) return kTooltipSlotPending;
    if (blocker == kBlockerTierReject) {
        return "quality too low for the library" +
               (record.qualitySummary.empty() ? std::string() : ": " + record.qualitySummary);
    }
    if (blocker == kBlockerTierUnconfigured) {
        return "no library folder configured for " +
               (record.tierEligible.empty() ? std::string("its quality") : "music." + record.tierEligible);
    }
    if (blocker == kBlockerNamingFailed) return "no folder name can be built (artist or album missing)";
    return "cannot be placed (" + blocker + ")";
}

std::string reviewSignalText(const std::string &signal) {
    static const struct {
        const char *signal;
        const char *text;
    } kTexts[] = {
        {"files_changed", "files changed after the first scan"},
        {"low_confidence", "low confidence in the album"},
        {"tier_reject", "quality too low"},
        {"singles", "loose tracks, not identified"},
        {"iso_needs_manual_unpack", "disc image to unpack by hand"},
        {"flac_decoder_missing", "no FLAC decoder to check the audio"},
        {"flac_decode_failed", "a FLAC file does not decode"},
        {"archive_name_code_page_guessed", "file names in the archive may be garbled"},
        {"identification_unconfirmed", "release not confirmed"},
        {"unidentified", "release not identified"},
        {"assign_low_confidence", "low confidence in the collection"},
        {"assign_low_margin", "another collection fits almost as well"},
    };
    for (const auto &t : kTexts) {
        if (signal == t.signal) return t.text;
    }
    std::string out = signal;
    std::replace(out.begin(), out.end(), '_', ' ');
    return out;
}

const char *intakeStatusLabel(IntakeStatus status) {
    switch (status) {
        case IntakeStatus::New: return "New";
        case IntakeStatus::Resolved: return "Resolved";
        case IntakeStatus::Proposed: return "Proposed";
        case IntakeStatus::Approved: return "Approved";
        case IntakeStatus::Placing: return "Placing";
        case IntakeStatus::Placed: return "Placed";
        case IntakeStatus::GcDone: return "Local copy deleted";
        case IntakeStatus::Rejected: return "Rejected";
        case IntakeStatus::Unknown: return "Unknown";
    }
    return "Unknown";
}

bool statusHasVisual(const IntakeRecord &record) {
    switch (record.status) {
        case IntakeStatus::New:
        case IntakeStatus::Resolved:
        case IntakeStatus::Proposed:
        case IntakeStatus::Approved:
        case IntakeStatus::Placing:
        case IntakeStatus::Rejected:
            return true;
        case IntakeStatus::Placed:
            return record.placedVerified;
        case IntakeStatus::GcDone:
        case IntakeStatus::Unknown:
            return false;
    }
    return false;
}

IntakeRowVisual rowVisualFor(const IntakeRecord &record, const IntakePalette &palette) {
    IntakeRowVisual v;
    const bool review = recordNeedsReview(record);

    switch (record.status) {
        case IntakeStatus::New:
            // CR-004.8: needs_review on new is a tooltip, never amber.
            v.bgTint = palette.tintNew;
            v.icon = IntakeIcon::CircleOpen;
            break;
        case IntakeStatus::Resolved:
            if (review) {
                v.bgTint = palette.tintReview;
                v.icon = IntakeIcon::Warning;
                v.iconColor = rowIconColor(palette.tintReview);
            } else {
                v.bgTint = palette.tintNew;
                v.icon = IntakeIcon::CircleOpen;
            }
            break;
        case IntakeStatus::Proposed:
            v.icon = IntakeIcon::CircleLeftHalf;
            if (review) {
                v.bgTint = palette.tintReview;
                v.iconColor = rowIconColor(palette.tintReview);
            } else {
                v.bgTint = palette.tintProposed;
            }
            break;
        case IntakeStatus::Approved:
            v.bgTint = palette.tintApproved;
            v.icon = IntakeIcon::CircleRightHalf;
            break;
        case IntakeStatus::Placing:
            v.bgTint = palette.tintApproved;
            v.icon = IntakeIcon::ArrowRight;
            break;
        case IntakeStatus::Placed:
            if (record.placedVerified) {
                v.bgTint = palette.tintPlaced;
                v.icon = IntakeIcon::CircleFilled;
                v.iconColor = rowIconColor(palette.tintPlaced);
            }
            break;
        case IntakeStatus::Rejected:
            v.bgTint = palette.tintRejected;
            v.icon = IntakeIcon::Cross;
            v.strikethrough = true;
            break;
        case IntakeStatus::GcDone:
        case IntakeStatus::Unknown:
            break;
    }

    // A root whose status renders nothing keeps only its last error, as a
    // tooltip-only visual (no other row gains a tooltip).
    v.tooltip = statusHasVisual(record) ? tooltipFor(record) : record.lastError;
    return v;
}

JL_COMPONENT_END
