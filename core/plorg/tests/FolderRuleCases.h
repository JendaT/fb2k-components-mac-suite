//
//  FolderRuleCases.h
//
//  What tests/fixtures/folder_rules.txt was recorded from: the sheet with the folders of Traktor's disks being edited. A
//  FolderRuleSubject takes what the user does and gives what the sheet shows.
//

#pragma once

#include "plorg/LinkModel.h"
#include "plorg/tests/TreeCases.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace folder_rule_cases {

using jl::plorg::FolderRule;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;
using Rules = std::vector<FolderRule>;

inline const std::string kHome = "/Users/me";
inline std::string shortened(const std::string &path) {
    if (path == kHome) return "~";
    return path.starts_with(kHome + '/') ? '~' + path.substr(kHome.size()) : path;
}
inline std::string expanded(const std::string &path) {  // "~nobody" is no user
    return path == "~" || path.starts_with("~/") ? kHome + path.substr(1) : path;
}

inline std::string described(const Rules &rules) {
    std::string out;
    for (const FolderRule &rule : rules) {
        out += "  " + shown(rule.volume) + ' ' + shown(rule.prefix) + ' ' + shown(rule.folder) + ' ' + shown(rule.volumeUUID) + (rule.newTracks ? " new\n" : "\n");
    }
    return out;
}

struct World {
    std::optional<Rules> saved;
    std::vector<std::pair<std::string, std::string>> disks;  // name, UUID
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
};

struct FolderRuleSubject {
    virtual ~FolderRuleSubject() = default;
    virtual void open() = 0;
    virtual void answer(const Rules &rules, const std::optional<std::string> &problem) = 0;
    virtual void suggest() = 0;
    virtual size_t rows() = 0;
    virtual void select(size_t row) = 0;
    virtual void type(size_t row, size_t column, const std::string &text) = 0;  // disk, prefix, folder
    virtual void tick(size_t row, bool on) = 0;
    virtual void add() = 0;
    virtual void remove() = 0;   // the selected row
    virtual void save() = 0;     // notes "beep" or "saved"
    virtual bool closed() = 0;
    virtual std::string screen() = 0;
};

struct Screen {
    std::string text;
    void row(bool selected, const std::string &disk, const std::string &prefix, const std::string &folder, bool newTracks) {
        text += (selected ? "> " : "  ") + shown(disk) + ' ' + shown(prefix) + ' ' + shown(folder) + (newTracks ? " [x]\n" : " [ ]\n");
    }
    void rest(const std::string &message, bool problem, bool busy, bool canRemove) {
        if (!message.empty()) text += (problem ? "problem " : "message ") + shown(message) + '\n';
        text += std::string(busy ? "busy" : "suggest") + (canRemove ? " remove\n" : "\n");
    }
};

inline Rules someRules(Random &r) {
    Rules out;
    for (size_t i = r.below(5); i > 0; i--) {
        FolderRule rule;
        rule.volume = r.of(Strings{"Disk", "Macintosh HD", "\u0158eka", "C:"});
        rule.prefix = r.of(Strings{"", "Music", "Music/In"});
        rule.folder = r.of(Strings{"/Volumes/Disk", kHome + "/Music", kHome, kHome + "x", "/", "Music", ""});
        rule.volumeUUID = r.oneIn(2) ? "ID" + std::to_string(i) : "";
        rule.newTracks = r.oneIn(3);
        out.push_back(rule);
    }
    return out;
}

inline std::string run(uint32_t seed, World &world, FolderRuleSubject &t) {
    Random r(seed);
    if (r.oneIn(2)) world.saved = someRules(r);
    world.disks = {{"Disk", "1111"}, {"SSD", "2222"}, {"Disk", "3333"}, {"\u0158eka", ""}};
    bool waiting = !world.saved;
    const auto after = [&](const std::string &what) { world.note(what + '\n' + t.screen()); };
    t.open();
    after("open");
    const size_t steps = 5 + r.below(20);
    for (size_t step = 0; step < steps && !t.closed(); step++) {
        const size_t kind = r.below(16);
        const size_t some = r.below(8);
        const size_t rows = t.rows();
        if (kind < 6) {
            const size_t column = r.below(3);
            const std::string text = r.of(Strings{"", " ", "Disk", " SSD ", "\u0158eka", "Music", "/Volumes/X", "~/Music", "~", "~nobody/x", "/", "a/b", "\n/New\n", "R\u030Ceka"});
            if (rows == 0) continue;
            t.type(some % rows, column, text);
        } else if (kind == 6) {
            const bool on = r.oneIn(2);
            if (rows == 0) continue;
            t.tick(some % rows, on);
        } else if (kind < 9) {
            t.add();
        } else if (kind == 9) {
            t.remove();
        } else if (kind == 10) {
            if (rows == 0) continue;
            t.select(some % rows);
        } else if (kind == 11 && !waiting) {
            waiting = true;
            t.suggest();
        } else if (kind < 14 && waiting) {
            waiting = false;
            const Rules rules = someRules(r);
            t.answer(rules, r.oneIn(4) ? std::optional<std::string>("Traktor's collection can't be read.") : std::nullopt);
        } else {
            t.save();
        }
        after("step " + std::to_string(kind));
    }
    return world.log;
}

inline constexpr uint32_t kSeeds = 600;

} // namespace folder_rule_cases
