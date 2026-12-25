#pragma once
#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

// What a parser made of a JSON text, and of that text with each of its values left out or replaced in turn, against
// a recorded file. A block of the file is a value's place and its replacements that gave the same result, then the
// lines of that result which the text as it is doesn't give, and "-" before the name of each line that is gone.
// INTAKE_RECORD=1 in the environment writes the file instead: only for a wanted change of behaviour.

namespace recorded {
using Lines = std::vector<std::string>;

inline bool recording() { return std::getenv("INTAKE_RECORD") != nullptr; }

inline std::string readFile(const std::string& path) {
    std::ifstream in(path, std::ios::binary);
    std::ostringstream text;
    text << in.rdbuf();
    return text.str();
}
inline void writeFile(const std::string& path, const std::string& text) {
    std::ofstream(path, std::ios::binary) << text;
}

struct Place {
    std::string name;                  // "/0/proposal/confidence"
    size_t begin, end;                 // the value
    size_t memberBegin, memberEnd;     // with its key and one comma: what is cut to leave it out
};

// The places of all values in a valid JSON text.
class Places {
public:
    explicit Places(std::string_view text) : text_(text) { value(""); }
    std::vector<Place> found;

private:
    std::string_view text_;
    size_t at_ = 0;

    void space() { while (at_ < text_.size() && std::isspace(static_cast<unsigned char>(text_[at_]))) ++at_; }
    std::string string() {
        const size_t begin = ++at_;
        while (text_[at_] != '"') at_ += text_[at_] == '\\' ? 2 : 1;
        return std::string(text_.substr(begin, at_++ - begin));
    }
    size_t value(const std::string& name) {
        space();
        const size_t index = found.size(), begin = at_;
        found.push_back({name, begin, 0, begin, 0});
        const char c = text_[at_];
        if (c == '"') string();
        else if (c == '{' || c == '[') members(name, c == '{');
        else while (at_ < text_.size() && std::string_view(",]} \n\r\t").find(text_[at_]) == std::string_view::npos) ++at_;
        found[index].end = found[index].memberEnd = at_;
        return index;
    }
    void members(const std::string& name, bool object) {
        ++at_;
        size_t before = 0;             // the last comma, 0 for the first member
        for (size_t i = 0;; ++i) {
            space();
            if (text_[at_] == '}' || text_[at_] == ']') { ++at_; return; }
            const size_t memberBegin = at_;
            std::string key = std::to_string(i);
            if (object) { key = string(); space(); ++at_; }
            const size_t index = value(name + "/" + key);
            space();
            const bool more = text_[at_] == ',';
            found[index].memberBegin = more || !before ? memberBegin : before;
            if (more) { before = at_++; found[index].memberEnd = at_; }
        }
    }
};

inline std::vector<std::string> replacements(char first) {
    std::vector<std::string> all = {"null", "true", "false", "0", "-1", "1.5", "\"\"", "\"x\"", "[]", "{}"};
    if (first == '-' || (first >= '0' && first <= '9'))
        for (const char* n : {"1", "1.0", "1e2", "-0", "-0.0", "2147483648", "9223372036854775807", "9223372036854775808",
                              "18446744073709551616", "1e400", "\"7\""}) all.push_back(n);
    if (first == '"')
        for (const char* s : {"\"a\\u0000b\"", "\" x \"", "\"/\"", "\"/a/../b/\"", "\"e\\u0301\"", "\"\\ud83d\\ude00\"",
                              "\"\\ud83d\"", "7"}) all.push_back(s);
    if (first == 't' || first == 'f') all.push_back("1");
    return all;
}

template <class Dump> std::string blocks(const std::string& text, Dump dump) {
    const Lines base = dump(text);
    std::string out = "# as it is\n";
    for (const std::string& line : base) out += line + "\n";
    for (const Place& place : Places(text).found) {
        std::vector<std::pair<std::string, std::string>> groups;  // the result, the replacements that gave it
        const auto add = [&](const std::string& label, const std::string& changed) {
            const Lines now = dump(changed);
            std::string result;
            for (const std::string& l : now) if (std::find(base.begin(), base.end(), l) == base.end()) result += l + "\n";
            for (const std::string& l : base) {
                const std::string start = l.substr(0, l.find('=') + 1);
                if (std::none_of(now.begin(), now.end(), [&](const std::string& n) { return n.starts_with(start); }))
                    result += "-" + start.substr(0, start.size() - 1) + "\n";
            }
            for (auto& group : groups) if (group.first == result) { group.second += "  " + label; return; }
            groups.push_back({result, label});
        };
        if (!place.name.empty())
            add("(left out)", text.substr(0, place.memberBegin) + text.substr(place.memberEnd));
        for (const std::string& r : replacements(text[place.begin]))
            add(r, text.substr(0, place.begin) + r + text.substr(place.end));
        for (const auto& group : groups) out += "# " + (place.name.empty() ? "/" : place.name) + ": " + group.second + "\n" + group.first;
    }
    return out;
}

// Calls same(name, bool) for each block, and once for the number of blocks. With `only`, `now` has the recorded
// blocks that begin with it, and another test the rest: such a file can't be recorded again.
template <class Same>
void compare(const std::string& path, const std::string& now, Same same, const std::string& only = {}) {
    if (recording() && only.empty()) writeFile(path, now);
    const auto split = [](const std::string& text) {
        std::vector<std::string> all;
        for (size_t at = 0; at < text.size();) {
            const size_t next = text.find("\n# ", at);
            const size_t end = next == std::string::npos ? text.size() : next + 1;
            all.push_back(text.substr(at, end - at));
            at = end;
        }
        return all;
    };
    std::vector<std::string> want = split(readFile(path));
    std::erase_if(want, [&](const std::string& block) { return !block.starts_with(only); });
    const std::vector<std::string> have = split(now);
    same("the number of blocks in " + path, !want.empty() && want.size() == have.size());
    for (size_t i = 0; i < std::min(want.size(), have.size()); ++i)
        same(want[i] == have[i] ? std::string() : path + ": got\n" + have[i] + "expected\n" + want[i], want[i] == have[i]);
}
}
