//
//  FolderRuleEditor.cpp
//  foo_plorg
//

#include "plorg/FolderRuleEditor.h"

#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(plorg)

void FolderRuleEditor::load() {
    if (const auto saved = services_.links.savedRules()) {
        show(*saved);
    } else {
        suggest();
    }
}

void FolderRuleEditor::show(const std::vector<FolderRule> &rules) {
    rows_ = rules;
    for (FolderRule &rule : rows_) rule.folder = services_.shorten(rule.folder);
    view_.loaded();
}

void FolderRuleEditor::suggest() {
    busy_ = true;
    message_ = {"Reading Traktor's collection...", false};
    view_.refresh();
    services_.links.suggestRules(life_.guard([this](const std::vector<FolderRule> &rules, const std::optional<std::string> &problem) {
        busy_ = false;
        message_ = problem ? Message{*problem, true} : Message{"Suggested from Traktor's collection.", false};
        view_.refresh();
        if (!problem) show(rules);
    }));
}

void FolderRuleEditor::setText(size_t row, Column column, const std::string &typed) {
    if (row >= rows_.size()) return;
    FolderRule &rule = rows_[row];
    std::string text(text::trim(typed));
    if (column == Column::Prefix) {
        rule.prefix = std::move(text);
    } else if (column == Column::Folder) {
        rule.folder = std::move(text);
    } else if (text != rule.volume) {
        // So that a disk is known again should it get another name.
        const std::vector<MirrorVolume> disks = services_.disks();
        const auto disk = std::ranges::find(disks, text, &MirrorVolume::name);
        rule.volumeUUID = disk == disks.end() ? "" : disk->uuid;
        rule.volume = std::move(text);
    }
}

void FolderRuleEditor::setNewTracks(size_t row, bool on) {
    if (row < rows_.size()) rows_[row].newTracks = on;
}

size_t FolderRuleEditor::add() {
    rows_.emplace_back();
    return rows_.size() - 1;
}

std::optional<size_t> FolderRuleEditor::remove(size_t row) {
    if (row < rows_.size()) rows_.erase(rows_.begin() + static_cast<std::ptrdiff_t>(row));
    if (rows_.empty()) return std::nullopt;
    return std::min(row, rows_.size() - 1);
}

// "~name" stays as it is when there is no such user, and passes.
bool FolderRuleEditor::isWhole(const std::string &folder) const {
    return path::isAbsolute(folder, services_.style) || folder.starts_with('~');
}

std::optional<size_t> FolderRuleEditor::save() {
    std::vector<FolderRule> rules;
    for (size_t i = 0; i < rows_.size(); i++) {
        FolderRule rule = rows_[i];
        if (rule.volume.empty() && rule.prefix.empty() && rule.folder.empty()) continue;
        rule.folder = services_.expand(rule.folder);
        if (rule.volume.empty()) {
            message_ = {"Enter the name of the Traktor disk.", true};
            return i;
        }
        if (!isWhole(rule.folder)) {
            message_ = {services_.style == path::Style::Windows ? "Enter the whole path of the foobar2000 folder."
                                                                : "Enter the whole path of the foobar2000 folder, from / or ~/.",
                        true};
            return i;
        }
        rules.push_back(std::move(rule));
    }
    services_.links.saveRules(rules);
    return std::nullopt;
}

JL_COMPONENT_END
