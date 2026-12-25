//
//  StoreScript.h
//  foo_simplaylist_mac
//
//  A launch's reads and saves of the stored columns and presets, as a script: a stand-in for foobar2000's config store and
//  for the columns that other components provide, and what plays the lines of a fixture against them. "== " starts a
//  launch, "> " is what happens, and the lines below it are what was written, said in the console and answered.
//
//  The Mac's suites play the same scripts through the component's own store files over Tests/FakeStoreSdk, core's through
//  its classes, so both platforms are held to one record.
//

#pragma once

#include "FixtureFile.h"

#include <cstdint>
#include <functional>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>

namespace store_script {

struct ProvidedColumn {
    std::optional<std::string> name, pattern, sort;  // none: the provider answers null
    unsigned flags = 0;
    std::string guid;  // 36 characters, empty for the null one
};

struct Host {
    std::map<std::string, std::string> texts;  // keys without the component's prefix
    std::map<std::string, std::int64_t> numbers;
    std::set<std::string> unreadable, refused, lost;
    bool gone = false;  // no store at all
    std::vector<std::vector<ProvidedColumn>> providers;
    int providerThrowsAt = -1;  // the column of the first provider whose name can't be asked for
    std::vector<std::string> trace;
    std::function<std::string(const std::string &)> shown = [](const std::string &value) { return fixture::escaped(value); };

    void note(const std::string &line) { trace.push_back("    " + line); }

    std::string readText(const std::string &key) {
        if (unreadable.count(key)) throw std::runtime_error("no answer");
        const auto at = texts.find(key);
        return at == texts.end() ? std::string() : at->second;
    }
    void writeText(const std::string &key, const std::string &value) {
        if (refused.count(key)) throw std::runtime_error("refused");
        if (lost.count(key)) return;
        texts[key] = value;
        // A copy of a damaged document is its bytes.
        const bool copy = key.size() > 8 && key.compare(key.size() - 8, 8, ".corrupt") == 0;
        note(key + " = " + (copy ? fixture::escaped(value) : shown(value)));
    }
    std::int64_t readNumber(const std::string &key, std::int64_t fallback) {
        if (unreadable.count(key)) throw std::runtime_error("no answer");
        const auto at = numbers.find(key);
        return at == numbers.end() ? fallback : at->second;
    }
    void writeNumber(const std::string &key, std::int64_t value) {
        if (refused.count(key)) throw std::runtime_error("refused");
        if (lost.count(key)) return;
        numbers[key] = value;
        note(key + " = " + std::to_string(value));
    }
};

inline Host &host() {
    static Host instance;
    return instance;
}

// A column as an answer shows it.
struct Shown {
    std::optional<std::string> id;
    std::string name, pattern;
    double width = 0;
    int alignment = 0;
    bool stretch = false, hidden = false;
};

inline std::string yes(bool value) { return value ? "yes" : "no"; }

inline void noteColumn(const Shown &column) {
    char width[40];
    std::snprintf(width, sizeof(width), "%.17g", column.width);
    static const char *const sides[] = {"left", "center", "right"};
    host().note("[" + fixture::escaped(column.id.value_or("(none)")) + "|" + fixture::escaped(column.name) + "|" +
                fixture::escaped(column.pattern) + "|" + width + "|" + sides[column.alignment] +
                (column.stretch ? "|stretch" : "") + (column.hidden ? "|hidden" : "") + "]");
}

using Words = std::vector<std::string>;

// The first words of a line, the last one with all that's left.
inline Words split(const std::string &text, char by, std::size_t most = SIZE_MAX) {
    Words out;
    std::size_t from = 0;
    while (out.size() + 1 < most) {
        const std::size_t to = text.find(by, from);
        if (to == std::string::npos) break;
        out.push_back(text.substr(from, to - from));
        from = to + 1;
    }
    out.push_back(text.substr(from));
    return out;
}

inline std::optional<std::string> providedText(const std::string &text) {
    return text == "-" ? std::nullopt : std::optional<std::string>(fixture::unescaped(text));
}

// Whether the stand-ins took it.
inline bool setStage(const std::string &line) {
    Host &h = host();
    const Words words = split(line, ' ', 3);
    const std::string &what = words[0];
    if (what == "store" && words.size() == 3) h.texts[words[1]] = fixture::unescaped(words[2]);
    else if (what == "number" && words.size() == 3) h.numbers[words[1]] = std::stoi(words[2]);
    else if (what == "unreadable" && words.size() == 2) h.unreadable.insert(words[1]);
    else if (what == "refused" && words.size() == 2) h.refused.insert(words[1]);
    else if (what == "lost" && words.size() == 2) h.lost.insert(words[1]);
    else if (what == "well") { h.unreadable.clear(); h.refused.clear(); h.lost.clear(); h.gone = false; h.providerThrowsAt = -1; }
    else if (what == "gone") h.gone = true;
    else if (what == "service") h.providers.emplace_back();
    else if (what == "throws" && words.size() == 2) h.providerThrowsAt = std::stoi(words[1]);
    else if (what == "provides") {
        // name|pattern|flags|GUID or nothing|sort script
        const Words fields = split(line.substr(line.find(' ') + 1), '|');
        ProvidedColumn column;
        column.name = providedText(fields.at(0));
        column.pattern = providedText(fields.at(1));
        column.flags = (unsigned)std::stoi(fields.at(2));
        column.guid = fields.at(3);
        column.sort = providedText(fields.at(4));
        if (h.providers.empty()) h.providers.emplace_back();
        h.providers.back().push_back(column);
    } else return false;
    return true;
}

// The launches of a fixture: each its "== " line and its "> " lines.
inline std::vector<std::vector<std::string>> launches(const char *name) {
    std::vector<std::vector<std::string>> out;
    for (const std::string &line : fixture::readLines(name)) {
        if (line.rfind("== ", 0) == 0) out.push_back({line});
        else if (line.rfind("> ", 0) == 0 && !out.empty()) out.back().push_back(line);
    }
    return out;
}

// Ids made during the launch differ each time: custom.(new 1) and so on stand for them, by first appearance.
inline void nameNewIds(const std::vector<std::string> &launch, std::vector<std::string> &trace) {
    std::vector<std::string> made;
    for (std::string &line : trace) {
        for (std::size_t at = line.find("custom."); at != std::string::npos; at = line.find("custom.", at + 1)) {
            const std::string id = line.substr(at, 43);
            if (id.size() < 43 || id.find_first_not_of("0123456789ABCDEF-", 7) != std::string::npos) continue;
            bool given = false;
            for (const std::string &input : launch) given = given || input.find(id) != std::string::npos;
            if (given) continue;
            std::size_t n = 0;
            while (n < made.size() && made[n] != id) n++;
            if (n == made.size()) made.push_back(id);
            line.replace(at, 43, "custom.(new " + std::to_string(n + 1) + ")");
        }
    }
}

// One launch. perform gets each line the stand-ins don't take, split at its spaces into at most three.
template <class Perform>
std::vector<std::string> play(const std::vector<std::string> &launch, Perform perform) {
    auto shown = host().shown;
    host() = Host();
    host().shown = std::move(shown);
    for (std::size_t i = 1; i < launch.size(); i++) {
        host().trace.push_back(launch[i]);
        const std::string line = launch[i].substr(2);
        if (!setStage(line)) perform(split(line, ' ', 3));
    }
    std::vector<std::string> trace = host().trace;
    nameNewIds(launch, trace);
    trace.insert(trace.begin(), launch[0]);
    return trace;
}

// The comment lines at the top, then every launch as it went.
inline void check(const char *name, const std::vector<std::vector<std::string>> &traces) {
    std::vector<std::string> now;
    for (const std::string &line : fixture::readLines(name)) {
        if (line.rfind("#", 0) != 0) break;
        now.push_back(line);
    }
    for (const auto &trace : traces) now.insert(now.end(), trace.begin(), trace.end());
    CHECK(!traces.empty(), "the script has launches");
    fixture::checkLines(name, now);
}

}  // namespace store_script
