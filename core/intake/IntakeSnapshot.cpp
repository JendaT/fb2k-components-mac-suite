//
//  IntakeSnapshot.cpp
//  foo_jl_intake
//

#include "intake/IntakeSnapshot.h"

#include "intake/IntakeLog.h"
#include "intake/IntakePath.h"

JL_COMPONENT_BEGIN(intake)

namespace {

// Adds every proper ancestor of `key` (a normalized match key) to `out`,
// the root included. Stops at the first one already there: its own ancestors
// went in with it.
void addAncestors(std::string_view key, PathMap<char> &out) {
    for (std::string_view a = parentKey(key); !a.empty(); a = parentKey(a)) {
        if (out.find(a) != nullptr) return;
        out.insert(a, 0, [](char, char) { return false; });
    }
}

} // anonymous namespace

bool singlesRootFor(const IntakeRecord &record, const RootMembers *members) {
    if (!record.placementBlocker.empty()) return record.placementBlocker == kBlockerSinglesSlot;
    if (members != nullptr) {
        switch (members->kind) {
            case MemberKind::Members:
                return members->singles;
            case MemberKind::None:
                return false;
            case MemberKind::WholeDirectory:
                if (members->source == MemberSource::Listed || members->source == MemberSource::Reused) return false;
                break;
        }
    }
    return record.album.empty();
}

std::shared_ptr<const IntakeSnapshot> IntakeSnapshot::build(std::vector<IntakeRecord> records,
                                                            MemberTable members,
                                                            const IntakePalette &palette, path::Style style) {
    auto snapshot = std::make_shared<IntakeSnapshot>(Token{}, style);
    IntakeSnapshot &s = *snapshot;
    s.records_ = std::move(records);
    s.members_ = std::move(members);
    s.byDirectory_.reserve(s.records_.size());
    s.byId_.reserve(s.records_.size());

    const bool debug = isLogEnabled(LogLevel::Debug);
    std::vector<IntakeRecord> &recs = s.records_;
    // Lowest id wins a tie, whatever the row order.
    auto lowerId = [&recs, debug](const char *map, std::string_view key) {
        return [&recs, debug, map, key](uint32_t existing, uint32_t candidate) {
            const bool replace = recs[candidate].id < recs[existing].id;
            if (debug) {
                logDebug(std::string("snapshot: ") + map + " key " + std::string(key) + " claimed by " +
                         recs[existing].id + " and " + recs[candidate].id + "; " +
                         recs[replace ? candidate : existing].id + " wins");
            }
            return replace;
        };
    };

    std::string joined;
    std::string normalized;
    for (uint32_t i = 0; i < recs.size(); i++) {
        IntakeRecord &r = recs[i];
        auto found = s.members_.find(r.id);
        r.singlesRoot = singlesRootFor(r, found == s.members_.end() ? nullptr : &found->second);
        r.visual = rowVisualFor(r, palette);
        r.badge = recordBadge(r, palette);
        r.fields = fieldValuesFor(r);
        s.byId_.try_emplace(r.id, i);  // parseStatusRows already dropped repeats
        if (r.rootKey.empty()) continue;

        const MemberKind kind = found == s.members_.end() ? MemberKind::WholeDirectory : found->second.kind;
        switch (kind) {
            case MemberKind::WholeDirectory:
                // Normalized like the member keys: a rootKey that Integration
                // rewrote (B3 mount alias of an NFD root_path) still meets
                // NFC queries. Idempotent on a key that is already normal.
                if (normalizePath(r.rootKey, normalized, style) != PathStatus::Ok) break;
                s.byDirectory_.insert(normalized, i, lowerId("directory", normalized));
                addAncestors(normalized, s.ancestors_);
                break;
            case MemberKind::Members:
                for (const std::string &relative : found->second.relativePaths) {
                    joined = r.rootKey;
                    if (joined.back() != '/') joined += '/';
                    joined += relative;
                    if (normalizePath(joined, normalized, style) != PathStatus::Ok) continue;
                    s.byMember_.insert(normalized, i, lowerId("member", normalized));
                    addAncestors(normalized, s.ancestors_);
                }
                break;
            case MemberKind::None:
                break;
        }
    }
    return snapshot;
}

std::shared_ptr<const IntakeSnapshot> IntakeSnapshot::empty() {
    // Never destroyed: the loader's lane may ask for it while exit() runs.
    static const auto &none = *new std::shared_ptr<const IntakeSnapshot>(std::make_shared<IntakeSnapshot>(Token{}));
    return none;
}

const IntakeRecord *IntakeSnapshot::lookupKey(std::string_view key) const {
    if (key.empty()) return nullptr;
    if (const uint32_t *hit = byMember_.find(key)) return &records_[*hit];
    if (const uint32_t *hit = byDirectory_.findNearest(key)) return &records_[*hit];
    return nullptr;
}

const IntakeRecord *IntakeSnapshot::lookup(std::string_view path) const {
    if (records_.empty() || path.empty()) return nullptr;
    std::string buffer;
    std::string_view key;
    if (normalizePath(path, buffer, key, style_) != PathStatus::Ok) return nullptr;
    return lookupKey(key);
}

bool IntakeSnapshot::mayMatchUnder(std::string_view key) const {
    if (key.empty() || records_.empty()) return false;
    // A key under `key` finds a directory key that is `key` or an ancestor
    // of it, or a directory or member key under `key`, whose ancestors
    // include `key`.
    return byDirectory_.findNearest(key) != nullptr || ancestors_.find(key) != nullptr;
}

const IntakeRecord *IntakeSnapshot::recordForId(std::string_view id) const {
    auto it = byId_.find(id);
    return it == byId_.end() ? nullptr : &records_[it->second];
}

JL_COMPONENT_END
