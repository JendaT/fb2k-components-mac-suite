#include "playback_controls/MenuCommands.h"
#include "common/Text.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

std::optional<CommandRef> refOf(const Item& item) {
    if (item.type != ItemType::Command || !item.command) return std::nullopt;
    return CommandRef{.context = item.context, .command = *item.command, .sub = item.sub.value_or(Uuid{}),
                      .selection = item.context && item.selection};
}

Item itemFor(const CommandEntry& entry) {
    Item item(ItemType::Command);
    item.context = entry.ref.context;
    item.selection = entry.ref.selection;
    item.command = entry.ref.command;
    if (entry.ref.sub != Uuid{}) item.sub = entry.ref.sub;
    item.path = entry.path;
    item.label = entry.name;                                   // the path doesn't tell where a name with a slash begins
    return item;
}

std::vector<std::size_t> searchCommands(const std::vector<CommandEntry>& all, std::string_view text) {
    std::vector<std::string> words;
    const std::string trimmed = text::replaceAll(text::trim(text), "/", " ");
    for (const std::string_view word : text::split(trimmed, " ")) {
        if (!word.empty()) words.emplace_back(word);
    }
    const auto hasAll = [&](const std::string& where) {
        return std::ranges::all_of(words, [&](const std::string& word) {
            return text::find(where, word, text::FoldCase | text::FoldDiacritics).has_value();
        });
    };
    std::vector<std::size_t> inName, inPath;
    for (std::size_t i = 0; i < all.size(); i++) {
        if (hasAll(all[i].name)) inName.push_back(i);
        else if (hasAll(all[i].path)) inPath.push_back(i);
    }
    inName.insert(inName.end(), inPath.begin(), inPath.end());
    return inName;
}

CommandBoard::CommandBoard(std::shared_ptr<Executor> executor, MenuCommands& menus, std::function<bool()> closing)
    : menus_(menus), executor_(std::move(executor)), closing_(std::move(closing)),
      changes_(executor_, kWait, [this] { tell(); }) {}

std::vector<CommandEntry> CommandBoard::list() {
    if (quit_ || closing_()) return {};
    return menus_.list();
}

CommandState CommandBoard::state(const CommandRef& ref) {
    if (quit_ || closing_()) return {};
    if (ref.context) {
        const std::size_t tracks = menus_.tracks(ref, kMostTracks + 1);
        if (tracks == 0 || tracks > kMostTracks) {
            const bool there = menus_.available(ref);
            return {.available = there, .enabled = there && tracks > 0};
        }
    }
    return menus_.state(ref);
}

void CommandBoard::run(const CommandRef& ref) {
    executor_->postMain(life_.guard([this, ref] {
        if (state(ref).enabled) menus_.run(ref);               // it may have changed since the button showed it
        executor_->postMain(life_.guard([this] { tell(); }));
    }));
}

void CommandBoard::follow(CommandListener& panel, std::vector<CommandRef> refs) {
    std::erase_if(panels_, [&](const auto& p) { return p.first == &panel; });
    if (!refs.empty()) panels_.emplace_back(&panel, std::move(refs));
    watch();
}

void CommandBoard::quit() {
    changes_.drop();
    panels_.clear();
    watch();
    quit_ = true;
}

void CommandBoard::tell() {
    if (quit_ || closing_()) return;
    const auto now = panels_;
    for (const auto& told : now) {
        const bool stays = std::ranges::any_of(panels_, [&](const auto& p) { return p.first == told.first; });
        if (stays) told.first->commandsChanged();
    }
}

void CommandBoard::watch() {
    if (quit_) return;
    std::vector<CommandRef> all;
    for (const auto& panel : panels_) all.insert(all.end(), panel.second.begin(), panel.second.end());
    std::ranges::sort(all);
    const auto twice = std::ranges::unique(all);
    all.erase(twice.begin(), twice.end());
    if (all == watched_) return;
    watched_ = std::move(all);
    if (watched_.empty()) changes_.drop();
    menus_.watch(watched_);
}

JL_COMPONENT_END
