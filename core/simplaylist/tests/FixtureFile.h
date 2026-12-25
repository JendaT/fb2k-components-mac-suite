//
//  FixtureFile.h
//  foo_simplaylist_mac
//
//  Reference data in fixtures, as lines of tab-separated fields with C escapes (\t, \n, \\ and
//  \xHH for every other byte outside printable ASCII), so invalid UTF-8 and two Unicode forms of one text survive an
//  editor. A line that starts with # is a comment.
//
//  Compiled with SPL_RECORD_FIXTURES a suite writes what the code answers now over what was recorded. Only for a change
//  of behaviour that is meant, or a new case.
//

#pragma once

#include "TestHarness.h"

#include <algorithm>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

namespace fixture {

using Fields = std::vector<std::string>;

// Tests of the component have no JL_FIXTURES.
inline std::string path(const char *name) {
#ifdef JL_FIXTURES
    return std::string(JL_FIXTURES) + "/" + name;
#else
    const std::string here = __FILE__;
    return here.substr(0, here.rfind('/')) + "/fixtures/" + name;
#endif
}

#ifdef SPL_RECORD_FIXTURES
inline constexpr bool kRecording = true;
#else
inline constexpr bool kRecording = false;
#endif

inline std::string escaped(std::string_view text) {
    std::string out;
    for (const char c : text) {
        const unsigned char byte = (unsigned char)c;
        if (c == '\t') out += "\\t";
        else if (c == '\n') out += "\\n";
        else if (c == '\\') out += "\\\\";
        else if (byte < 0x20 || byte > 0x7E) {
            char hex[5];
            std::snprintf(hex, sizeof(hex), "\\x%02X", byte);
            out += hex;
        } else out += c;
    }
    return out;
}

inline std::string unescaped(std::string_view text) {
    std::string out;
    for (size_t i = 0; i < text.size(); i++) {
        if (text[i] != '\\' || i + 1 >= text.size()) {
            out += text[i];
            continue;
        }
        const char kind = text[++i];
        if (kind == 't') out += '\t';
        else if (kind == 'n') out += '\n';
        else if (kind == 'x' && i + 2 < text.size()) {
            out += (char)std::strtol(std::string(text.substr(i + 1, 2)).c_str(), nullptr, 16);
            i += 2;
        } else out += kind;
    }
    return out;
}

inline std::vector<std::string> readLines(const char *name) {
    std::ifstream in(path(name), std::ios::binary);
    std::vector<std::string> lines;
    for (std::string line; std::getline(in, line);) lines.push_back(line);
    CHECK(!lines.empty(), name);
    return lines;
}

inline void writeLines(const char *name, const std::vector<std::string> &lines) {
    std::ofstream out(path(name), std::ios::binary | std::ios::trunc);
    for (const std::string &line : lines) out << line << '\n';
    out.flush();
    CHECK(out.good(), "the fixture was written");
    printf("recorded %s: %zu lines\n", name, lines.size());
}

// Each line's fields after the first inputs ones are what answer gives for those. Compared, or written when recording.
template <class Answer>
void checkTable(const char *name, size_t inputs, Answer answer) {
    std::vector<std::string> lines = readLines(name);
    size_t cases = 0;
    for (size_t n = 0; n < lines.size(); n++) {
        if (lines[n].empty() || lines[n][0] == '#') continue;
        cases++;
        Fields fields;
        std::stringstream split(lines[n]);
        for (std::string field; std::getline(split, field, '\t');) fields.push_back(unescaped(field));
        if (!lines[n].empty() && lines[n].back() == '\t') fields.push_back("");
        fields.resize(std::max(fields.size(), inputs));
        const Fields given(fields.begin(), fields.begin() + (std::ptrdiff_t)inputs);
        const Fields got = answer(given);
        std::string line;
        for (const std::string &field : given) line += (&field == &given[0] ? "" : "\t") + escaped(field);
        for (const std::string &field : got) line += "\t" + escaped(field);
        if (kRecording) {
            lines[n] = line;
            continue;
        }
        g_checks++;
        if (line != lines[n]) FAIL_AT(name, (int)n + 1, "\n  recorded %s\n  now      %s", lines[n].c_str(), line.c_str());
    }
    if (kRecording) writeLines(name, lines);
    CHECK(cases > 0, "the fixture has cases");
}

// A whole text, line by line.
inline void checkLines(const char *name, const std::vector<std::string> &now) {
    if (kRecording) {
        writeLines(name, now);
        return;
    }
    const std::vector<std::string> recorded = readLines(name);
    for (size_t n = 0; n < std::max(recorded.size(), now.size()); n++) {
        g_checks++;
        const std::string a = n < recorded.size() ? recorded[n] : "(end)";
        const std::string b = n < now.size() ? now[n] : "(end)";
        if (a == b) continue;
        FAIL_AT(name, (int)n + 1, "\n  recorded %s\n  now      %s", a.c_str(), b.c_str());
        return;  // every later line would be shifted
    }
}

}  // namespace fixture
