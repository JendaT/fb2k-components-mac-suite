//
//  IntakeView.cpp
//  foo_jl_intake
//

#include "intake/IntakeView.h"

#include "intake/IntakePath.h"

JL_COMPONENT_BEGIN(intake)

const char *const kInertTooltipPrefix = "intake inactive: ";

IntakeRowVisual inertVisual(const std::string &reason) {
    IntakeRowVisual v;
    v.tooltip = std::string(kInertTooltipPrefix) + reason;
    return v;
}

std::shared_ptr<const IntakeView> IntakeView::make(std::shared_ptr<const IntakeSnapshot> snapshot,
                                                   std::shared_ptr<const MountAliases> aliases,
                                                   std::string inertReason,
                                                   std::shared_ptr<const LibraryIndex> library, path::Style style) {
    return std::make_shared<IntakeView>(Token{}, std::move(snapshot), std::move(aliases), std::move(inertReason),
                                        std::move(library), style);
}

IntakeView::IntakeView(Token, std::shared_ptr<const IntakeSnapshot> snapshot,
                       std::shared_ptr<const MountAliases> aliases, std::string inertReason,
                       std::shared_ptr<const LibraryIndex> library, path::Style style)
    : snapshot_(snapshot ? std::move(snapshot) : IntakeSnapshot::empty()),
      aliases_(aliases ? std::move(aliases) : MountAliases::none()),
      library_(library ? std::move(library) : LibraryIndex::empty()),
      inertReason_(std::move(inertReason)), style_(style) {
    if (!inertReason_.empty()) inertVisual_ = inertVisual(inertReason_);
}

bool IntakeView::mayHaveRecord(std::string_view path, ViewScratch &scratch) const {
    if (snapshot_->isEmpty() || path.empty()) return false;
    std::string_view head;
    if (style_ == path::Style::Windows || !asciiFolderOf(path, head)) return true;
    // ASCII: normalizePath composes nothing, and copies only
    // a folder that is not already normal.
    std::string_view headKey;
    if (normalizePath(head, scratch.normalized, headKey, path::Style::Posix) != PathStatus::Ok) return true;
    // A mount point below the folder may give the row another alias.
    if (aliases_->hasMountBelow(headKey)) return true;
    // `headKey` views `path` or scratch.normalized, never scratch.aliased.
    return snapshot_->mayMatchUnder(aliases_->rewrite(headKey, scratch.aliased));
}

const IntakeRecord *IntakeView::recordFor(std::string_view path, ViewScratch &scratch) const {
    if (snapshot_->isEmpty() || path.empty()) return nullptr;
    if (!mayHaveRecord(path, scratch)) return nullptr;
    std::string_view key;
    if (normalizePath(path, scratch.normalized, key, style_) != PathStatus::Ok) return nullptr;
    // `key` views `path` or scratch.normalized, never scratch.aliased.
    return snapshot_->lookupKey(aliases_->rewrite(key, scratch.aliased));
}

bool IntakeView::matchKey(std::string_view path, ViewScratch &scratch, std::string &out) const {
    out.clear();
    if (path.empty()) return false;
    std::string_view key;
    if (normalizePath(path, scratch.normalized, key, style_) != PathStatus::Ok) return false;
    out.assign(aliases_->rewrite(key, scratch.aliased));
    return true;
}

bool IntakeView::underOffShareLink(std::string_view path, ViewScratch &scratch) const {
    if (aliases_->links().empty() || path.empty()) return false;
    std::string_view key;
    if (normalizePath(path, scratch.normalized, key, style_) != PathStatus::Ok) return false;
    return aliases_->underOffShareLink(key);
}

const IntakeRecord *IntakeView::libraryRecordFor(std::string_view path, ViewScratch &scratch) const {
    if (library_->isEmpty() || snapshot_->isEmpty() || path.empty()) return nullptr;
    std::string_view key;
    if (normalizePath(path, scratch.normalized, key, style_) != PathStatus::Ok) return nullptr;
    const std::string *rootId = library_->rootForKey(aliases_->rewrite(key, scratch.aliased));
    if (rootId == nullptr) return nullptr;
    const IntakeRecord *record = snapshot_->recordForId(*rootId);
    if (record == nullptr || !record->hasPlaced) return nullptr;
    if (record->status == IntakeStatus::Placed && record->placedVerified) return record;
    if (record->status == IntakeStatus::GcDone) return record;  // its tombstone (tag plan step 7)
    return nullptr;
}

const IntakeRowVisual *IntakeView::visualFor(std::string_view path, ViewScratch &scratch) const {
    const IntakeRecord *record = recordFor(path, scratch);
    if (!record) return nullptr;
    if (!inertReason_.empty()) return &inertVisual_;
    return record->visual.isNone() ? nullptr : &record->visual;
}

JL_COMPONENT_END
