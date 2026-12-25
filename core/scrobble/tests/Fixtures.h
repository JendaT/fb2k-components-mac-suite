#pragma once
#include <fstream>
#include <iterator>
#include "common/Text.h"
// The lines of a file in fixtures/, each split at its tabs. Empty lines are left out.
inline std::vector<std::vector<std::string>> fixtureLines(const char* name) {
    std::ifstream file(std::string(JL_FIXTURES) + "/" + name, std::ios::binary);
    const std::string all((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    std::vector<std::vector<std::string>> lines;
    for (const std::string_view line : jl::text::split(all, "\n")) {
        if (line.empty()) continue;
        std::vector<std::string>& fields = lines.emplace_back();
        for (const std::string_view field : jl::text::split(line, "\t")) fields.emplace_back(field);
    }
    return lines;
}
inline std::string joined(const std::vector<std::string>& fields, const char* separator) {
    std::string out;
    for (const std::string& f : fields) out += (&f == fields.data() ? "" : separator) + f;
    return out;
}
