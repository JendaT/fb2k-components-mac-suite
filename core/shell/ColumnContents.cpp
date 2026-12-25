//
//  ColumnContents.cpp
//  foo_jl_shell
//

#include "shell/ColumnContents.h"

#include "shell/ShellPages.h"

#include <algorithm>

JL_COMPONENT_BEGIN(shell)

PanePlan planPane(const std::vector<std::string>& existing, const std::vector<std::string>& elements,
                  const std::vector<std::string>& keep) {
    const auto contains = [](const std::vector<std::string>& list, const std::string& element) {
        return std::find(list.begin(), list.end(), element) != list.end();
    };
    PanePlan plan;
    std::map<std::string, std::size_t> usable;
    for (std::size_t i = 0; i < existing.size(); ++i) {
        const std::string& element = existing[i];
        const bool wanted = contains(elements, element) || contains(keep, element);
        if (!wanted || !usable.emplace(element, i).second) plan.remove.push_back(i);
    }
    const auto take = [&](const std::string& element) -> std::optional<std::size_t> {
        const auto found = usable.find(element);
        if (found == usable.end()) return std::nullopt;
        const std::size_t index = found->second;
        usable.erase(found);
        return index;
    };
    for (const std::string& element : elements) plan.panels.push_back({element, paneKindOf(element), take(element)});
    for (const std::string& element : keep) {
        if (const auto index = take(element)) plan.park.push_back(*index);
    }
    return plan;
}

ColumnContents::Change ColumnContents::set(std::vector<std::string> elements, std::vector<std::string> keep, std::string overlay) {
    const Change change{elements != elements_ || keep != keep_, overlay != overlay_};
    elements_ = std::move(elements);
    keep_ = std::move(keep);
    overlay_ = std::move(overlay);
    return change;
}

ColumnContents::OverlaySlot ColumnContents::overlaySlot(const std::optional<std::string>& current) const {
    if (overlay_.empty() || current == overlay_) return OverlaySlot::Keep;
    return current ? OverlaySlot::Replace : OverlaySlot::Create;
}

bool ColumnContents::followsPage(const std::vector<std::string>& pages) const {
    return hasPane() && foldFollowsPage(browserPageIndex(pages) >= 0, !overlay_.empty());
}

std::optional<bool> ColumnContents::foldForPage(const std::vector<std::string>& pages, const std::string& element) const {
    if (!followsPage(pages)) return std::nullopt;
    return pageWantsPaneOpen(parsePageFolds(config_.loadString(keys::kPaneOpenPages, "")), element, sharedOpen());
}

void ColumnContents::rememberFold(const std::vector<std::string>& pages, const std::string& selected, bool open, bool sharedBefore) {
    if (selected.empty() || !followsPage(pages)) return;
    const PageFolds folds = parsePageFolds(config_.loadString(keys::kPaneOpenPages, ""));
    config_.saveString(keys::kPaneOpenPages, pageFoldsToStored(foldsAfterToggle(folds, pages, selected, open, sharedBefore)));
}

JL_COMPONENT_END
