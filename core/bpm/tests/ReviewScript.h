//
//  ReviewScript.h
//  core/bpm
//
//  Plays fixtures/review.txt: an "Analyze BPM" run's tracks, what the user
//  does with them in the review window, and after each step what the window
//  shows. The model plays it in core, the Mac's window in the component's
//  tests; both have to show what the recorded window did.
//
//  Lines, tab-separated: "track", title, path, tag, where it is (file,
//  stream or remote), source (none, tidal or analysis), BPM, strength,
//  problem, with \xNN for a byte; "open"; "sort", keys with + or -; "check"
//  or "uncheck", row; "scale", factor, rows; "write". A line that begins with
//  ">" is what the window shows after the step above it.
//

#pragma once

#include "common/Numbers.h"
#include "common/Text.h"

#include <cstdint>
#include <fstream>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

struct ScriptTrack {
    std::string title, path, tag, place, source, problem;
    double bpm = 0.0, strength = 0.0;
};

struct ReviewPlayer {
    virtual ~ReviewPlayer() = default;
    virtual void open(const std::vector<ScriptTrack> &tracks) = 0;
    virtual void sort(const std::vector<std::pair<std::string, bool>> &columns) = 0;   // ascending or not, the last clicked first
    virtual void check(std::int64_t row, bool on) = 0;
    virtual void scale(const std::vector<std::int64_t> &rows, double factor) = 0;
    virtual std::vector<std::string> shown() = 0;
    virtual std::vector<std::string> write() = 0;
};

struct ScriptStep {
    std::string line;
    std::vector<std::string> got, expected;
};

inline std::string withBytes(std::string_view s) {
    std::string out;
    for (std::size_t i = 0; i < s.size(); i++) {
        if (s.substr(i, 2) == "\\x" && i + 3 < s.size()) {
            out += static_cast<char>(jl::num::parseInt(s.substr(i + 2, 2), 16).value_or(0));
            i += 3;
        } else {
            out += s[i];
        }
    }
    return out;
}

inline std::vector<ScriptStep> playReview(const std::string &path, ReviewPlayer &player) {
    std::ifstream in(path, std::ios::binary);
    std::vector<ScriptStep> steps;
    std::vector<ScriptTrack> tracks;
    const auto number = [](std::string_view s) { return jl::num::parseDouble(s).value_or(-1.0); };
    for (std::string line; std::getline(in, line);) {
        if (line.starts_with(">")) {
            if (!steps.empty()) steps.back().expected.push_back(line);
            continue;
        }
        steps.push_back({ line, {}, {} });
        const std::vector<std::string_view> f = jl::text::split(line, "\t");
        std::vector<std::string> &got = steps.back().got;
        if (f[0] == "track" && f.size() == 9) {
            tracks.push_back({ withBytes(f[1]), withBytes(f[2]), withBytes(f[3]), std::string(f[4]), std::string(f[5]),
                               withBytes(f[8]), number(f[6]), number(f[7]) });
            continue;
        }
        if (f[0] == "write") {
            got = player.write();
            continue;
        }
        if (f[0] == "open") {
            player.open(tracks);
        } else if (f[0] == "sort") {
            std::vector<std::pair<std::string, bool>> columns;
            for (std::string_view key : jl::text::split(f[1], " ")) columns.emplace_back(key.substr(0, key.size() - 1), key.ends_with("+"));
            player.sort(columns);
        } else if (f[0] == "check" || f[0] == "uncheck") {
            player.check(jl::num::leadingInt(f[1]), f[0] == "check");
        } else if (f[0] == "scale") {
            std::vector<std::int64_t> rows;
            for (std::string_view row : jl::text::split(f[2], " ")) rows.push_back(jl::num::leadingInt(row));
            player.scale(rows, number(f[1]));
        } else {
            continue;
        }
        got = player.shown();
    }
    return steps;
}
