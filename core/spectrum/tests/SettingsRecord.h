#pragma once
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <map>
#include "common/Numbers.h"
#include "common/Settings.h"
#include "common/tests/Check.h"
// Reads fixtures/settings.txt, tab separated: the rows of the preferences page; what the panel and each row show when
// nothing is stored ("default"); then for sets of stored values ("given") what differs from that ("shows"), or what
// is written after a control was moved ("change", then "writes").
namespace record {
using Words = std::vector<std::string>;
using Fields = std::map<std::string, std::string>;
using Values = std::vector<std::pair<std::string, std::int64_t>>;
struct Shown { Values given; Fields shows; };                      // all fields, those of the default included
struct Change { Values given; std::string row, value; Values writes; };
struct File { std::vector<Words> rows; Words presets; std::vector<Shown> shown; std::vector<Change> changes; };

inline Words split(const std::string& s, char at) {
    Words out(1);
    for (const char c : s) {
        if (c == at) out.emplace_back();
        else out.back() += c;
    }
    return out;
}
inline Fields fields(const Words& words, Fields out = {}) {
    for (std::size_t i = 1; i < words.size(); ++i) {
        const std::size_t equals = words[i].find('=');
        out[words[i].substr(0, equals)] = words[i].substr(equals + 1);
    }
    return out;
}
inline Values values(const Words& words) {
    Values out;
    for (std::size_t i = 1; i < words.size(); ++i) {
        const std::size_t equals = words[i].find('=');
        out.emplace_back("foo_jl_spectrum." + words[i].substr(0, equals), jl::num::parseInt(words[i].substr(equals + 1)).value());
    }
    return out;
}
inline File load() {
    File out;
    std::ifstream file(JL_FIXTURES "/settings.txt", std::ios::binary);
    Fields defaults;
    Values given;
    for (std::string line; std::getline(file, line);) {
        const Words words = split(line, '\t');
        if (words[0] == "row") out.rows.push_back(words);
        else if (words[0] == "preset row") out.presets = words;
        else if (words[0] == "default") out.shown.push_back({{}, defaults = fields(words)});
        else if (words[0] == "given") given = values(words);
        else if (words[0] == "shows") out.shown.push_back({given, fields(words, defaults)});
        else if (words[0] == "change") out.changes.push_back({given, words.at(1), words.at(2), {}});
        else if (words[0] == "writes") out.changes.back().writes = values(words);
    }
    CHECK_EQ(out.rows.size(), 49);
    CHECK_EQ(out.shown.size(), 215);
    CHECK_EQ(out.changes.size(), 151);
    return out;
}
inline std::unique_ptr<jl::SettingsStore> stored(const Values& given) {
    auto store = jl::makeMemorySettings();
    for (const auto& [key, value] : given) store->setInt(key, value);
    return store;
}
inline std::string text(const Values& values) {
    std::string out;
    for (const auto& [key, value] : values) out += key + "=" + std::to_string(value) + " ";
    return out;
}
}
