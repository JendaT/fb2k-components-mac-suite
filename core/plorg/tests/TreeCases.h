//
//  TreeCases.h
//
//  What tests/fixtures/tree.txt was recorded from: names, seeded random trees and tree files, and what is done with
//  them. A TreeSubject takes and gives plain values, so that any implementation of the tree can stand behind it.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <random>
#include <string>
#include <utility>
#include <vector>

namespace tree_cases {

struct Spec {
    bool folder = false, expanded = false;
    std::string name;
    std::vector<Spec> children;
};
using Forest = std::vector<Spec>;
using Strings = std::vector<std::string>;

// A node is named by the indexes on the way to it, "0.2"; "none" is no node, "out" one that is no longer in the tree.
struct TreeSubject {
    virtual ~TreeSubject() = default;
    virtual std::string escaped(const std::string &component) = 0;
    virtual std::string unescaped(const std::string &component) = 0;
    virtual std::string encoded(const Strings &components) = 0;
    virtual Strings split(const std::string &name) = 0;

    virtual std::string yaml(const Forest &tree, const std::optional<std::string> &format) = 0;
    virtual bool parseConfig(const std::string &text, Forest &tree, std::optional<std::string> &format) = 0;
    virtual Forest parseList(const std::string &text) = 0;
    virtual std::optional<Forest> fromJson(const std::string &text) = 0;   // the nodes in an array; nothing: no JSON

    // Each works on a tree of its own, and leaves in it what became of it.
    virtual Strings names(const Forest &tree, const std::string &format, int count) = 0;   // display name, path, formatted
    virtual std::string find(Forest &tree, const std::string &name) = 0;
    virtual std::string findAt(Forest &tree, const Strings &components) = 0;
    virtual std::string findFolder(Forest &tree, const Strings &components) = 0;
    virtual std::string findFoobar(Forest &tree, const std::string &name) = 0;
    virtual std::string follow(Forest &tree, const std::string &from, const std::string &to, bool decode) = 0;
    virtual int merge(Forest &tree, const Forest &added) = 0;
    virtual int count(const Forest &tree) = 0;
};

// One call of it in an expression: compilers evaluate two in different orders.
class Random {
public:
    explicit Random(uint32_t seed) : engine_(seed) {}
    size_t below(size_t n) { return static_cast<size_t>(engine_() % static_cast<uint32_t>(n)); }
    bool oneIn(size_t n) { return below(n) == 0; }
    template <class T> const T &of(const std::vector<T> &v) { return v[below(v.size())]; }

private:
    std::mt19937 engine_;
};

inline const std::string kSeparator = " \xC2\xBB ";

// Marks that join what is before them, spaces of all kinds, and what the file and the formats use themselves.
inline std::string oddText(Random &r) {
    static const Strings kParts = {
        "a", "B", "Ambient", " ", "\xC2\xBB", "\xC2\xBB\xC2\xBB", kSeparator, "\"", "\\", "\\\"", "'", ",", "(", ")", "%node_name%", "%count%",
        "$if(", "\xCC\x81", "\xE2\x80\x8D", "\xEF\xB8\x8F", "\xC5\x99", "r\xCC\x8C", "\xF0\x9F\x8E\xB5", "\xC2\xA0", "\xE2\x80\x8B", "\xE3\x80\x80",
        "\t", "#", ":", "- folder:", "true", "\xEF\xBB\xBF", "\xE0\xA5\x8D", std::string(1, '\0'), "\xEF\xBF\xBD",
    };
    std::string out;
    const size_t parts = 1 + r.below(5);
    for (size_t i = 0; i < parts; i++) out += r.of(kParts);
    return out;
}

// Few names, so that they meet.
inline std::string name(Random &r) {
    static const Strings kNames = {"A", "B", "C", "Jazz", "Inbox", "A \xC2\xBB B", "\xC5\x98", "R\xCC\x8C", ""};
    return r.oneIn(4) ? oddText(r) : r.of(kNames);
}

inline Forest forest(Random &r, size_t depth = 0) {
    Forest out;
    const size_t nodes = r.below(depth == 0 ? 6 : 4);
    for (size_t i = 0; i < nodes; i++) {
        Spec s;
        s.folder = depth < 4 && r.oneIn(2);
        s.name = name(r);
        s.expanded = s.folder && r.oneIn(2);
        if (s.folder) s.children = forest(r, depth + 1);
        out.push_back(std::move(s));
    }
    return out;
}

// Somewhere in the tree, or somewhere else.
inline Strings way(Random &r, const Forest &tree) {
    Strings out;
    const Forest *level = &tree;
    while (!level->empty()) {
        const Spec &s = r.of(*level);
        out.push_back(s.name);
        if (!s.folder || r.oneIn(5)) break;
        level = &s.children;
    }
    if (out.empty() || r.oneIn(4)) {
        const size_t at = r.below(out.size() + 1);
        out.insert(out.begin() + static_cast<std::ptrdiff_t>(at), name(r));
    }
    return out;
}

inline std::string format(Random &r) {
    static const Strings kParts = {
        "%node_name%", "%count%", "%is_folder%", "$if(", "$if(%is_folder%,", "$if(%node_name%,", ",", ")", "'", " ", "[", "]", "x", "0", "yes",
        "$if(,a,b)", "$if(x,'a,b',c)", "\xCC\x81", "\xC5\x99", "%count", "(",
    };
    std::string out;
    const size_t parts = r.below(12);
    for (size_t i = 0; i < parts; i++) out += r.of(kParts);
    return out;
}

// A tree file as a hand could have left it.
inline std::string handmade(Random &r) {
    static const Strings kEnds = {"\n", "\n", "\n", "\n", "\r\n", "\r", "\xC2\x85", "\xE2\x80\xA8", "\n\n", "\n \n", "\x0B"};
    std::string out;
    if (r.oneIn(8)) out += "\xEF\xBB\xBF";
    if (!r.oneIn(3)) {
        out += "node_format: \"" + format(r) + "\"";
        out += r.of(kEnds);
    }
    if (!r.oneIn(10)) out += "tree:" + r.of(kEnds);
    const size_t lines = r.below(14);
    for (size_t i = 0; i < lines; i++) {
        out += std::string(r.below(9), ' ');
        if (r.oneIn(20)) out += '\t';
        switch (r.below(9)) {
            case 0: case 1: out += "- folder: \"" + name(r) + "\""; break;
            case 2: case 3: out += "- playlist: \"" + name(r) + "\""; break;
            case 4: out += "- playlist:" + name(r); break;
            case 5: out += "items:" + std::string(r.oneIn(4) ? " []" : ""); break;
            case 6: out += "expanded: " + std::string(r.oneIn(3) ? "false" : "true"); break;
            case 7: out += oddText(r); break;
            default: out += r.oneIn(2) ? "# note" : "- folder: \""; break;
        }
        out += r.of(kEnds);
    }
    return out;
}

inline Strings jsonTexts() {
    return {
        "[]", "{}", "x", "[null, 1, \"a\", [], {}]",
        "[{\"playlist\": \"P\"}, {\"folder\": \"F\"}, {\"folder\": \"G\", \"playlist\": \"H\", \"items\": [{\"playlist\": \"I\"}]}]",
        "[{\"folder\": \"F\", \"expanded\": true}, {\"folder\": \"F\", \"expanded\": false}, {\"folder\": \"F\", \"expanded\": 1},"
        " {\"folder\": \"F\", \"expanded\": 0}, {\"folder\": \"F\", \"expanded\": 0.5}, {\"folder\": \"F\", \"expanded\": \"true\"},"
        " {\"folder\": \"F\", \"expanded\": null}, {\"folder\": \"F\", \"expanded\": -1}, {\"folder\": \"F\", \"expanded\": 1e30}]",
        "[{\"folder\": 1, \"playlist\": \"P\"}, {\"folder\": null}, {\"playlist\": 2}, {\"folder\": \"F\", \"items\": {\"playlist\": \"P\"}}]",
        "[{\"folder\": \"F\", \"items\": [null, 3, {\"folder\": \"G\", \"items\": [{\"playlist\": \"\\u0159 \\ufeffx\"}]}, {\"playlist\": \"\"}]}]",
        "[{\"folder\": \"F\", \"folder\": \"G\"},]",
    };
}

// --- What came out, as text

inline std::string shown(const std::string &s) {
    std::string out = "\"";
    for (const char c : s) {
        const unsigned char u = static_cast<unsigned char>(c);
        if (u >= 0x20 && u < 0x7F && c != '"' && c != '\\') out += c;
        else (out += '\\') += {"0123456789ABCDEF"[u >> 4], "0123456789ABCDEF"[u & 15]};
    }
    return out + '"';
}
inline std::string shown(const std::optional<std::string> &s) { return s ? shown(*s) : "-"; }
inline std::string shown(const Strings &v) {
    std::string out = "[";
    for (const std::string &s : v) out += (out.size() > 1 ? " " : "") + shown(s);
    return out + "]";
}
inline std::string shown(const Forest &tree) {
    std::string out = "(";
    for (const Spec &s : tree) {
        out += (out.size() > 1 ? " " : "") + shown(s.name);
        if (s.folder) out += (s.expanded ? "+" : "/") + shown(s.children);
    }
    return out + ")";
}

struct Case {
    std::string name;
    std::function<std::string(TreeSubject &)> run;
};

inline std::string parsed(TreeSubject &t, const std::string &text) {
    Forest tree;
    std::optional<std::string> format;
    const bool ok = t.parseConfig(text, tree, format);
    return std::string(ok ? "yes " : "no ") + shown(format) + ' ' + shown(tree) + ' ' + shown(t.parseList(text));
}

inline std::string worked(TreeSubject &t, Random &r) {
    const Forest tree = forest(r);
    const Strings components = way(r, tree), other = way(r, tree);
    const std::string one = r.oneIn(2) ? t.encoded(components) : components.back(), two = r.oneIn(2) ? t.encoded(other) : other.back();
    std::string out;
    const auto did = [&](const std::string &result, const Forest &after) { out += result + ' ' + shown(after) + '\n'; };
    Forest work = tree;
    did(t.find(work, components.back()), work);
    did(t.findAt(work = tree, components), work);
    did(t.findFolder(work = tree, components), work);
    did(t.findFoobar(work = tree, one), work);
    did(t.follow(work = tree, one, two, true), work);
    did(t.follow(work = tree, one, two, false), work);
    const Forest added = forest(r);
    const int merged = t.merge(work = tree, added);
    did(std::to_string(merged), work);
    return out + std::to_string(t.count(tree));
}

inline std::vector<Case> cases() {
    std::vector<Case> out;
    for (uint32_t seed = 0; seed < 300; seed++) {
        out.push_back({"name " + std::to_string(seed), [seed](TreeSubject &t) {
            Random r(seed);
            const Strings parts = {oddText(r), name(r), oddText(r)};
            const std::string joined = parts[0] + kSeparator + parts[1] + kSeparator + parts[2];
            return shown(t.escaped(parts[0])) + shown(t.unescaped(parts[0])) + shown(t.encoded(parts)) + shown(t.split(t.encoded(parts))) + shown(t.split(joined));
        }});
    }
    for (uint32_t seed = 0; seed < 400; seed++) {
        out.push_back({"file " + std::to_string(seed), [seed](TreeSubject &t) {
            Random r(1000 + seed);
            const Forest tree = forest(r);
            const std::string text = t.yaml(tree, r.oneIn(5) ? std::nullopt : std::optional(format(r)));
            return text + parsed(t, text);
        }});
    }
    for (uint32_t seed = 0; seed < 600; seed++) {
        out.push_back({"handmade " + std::to_string(seed), [seed](TreeSubject &t) {
            Random r(2000 + seed);
            return parsed(t, handmade(r));
        }});
    }
    for (uint32_t seed = 0; seed < 600; seed++) {
        out.push_back({"format " + std::to_string(seed), [seed](TreeSubject &t) {
            Random r(3000 + seed);
            const Forest tree = forest(r);
            const std::string pattern = format(r);
            return shown(t.names(tree, pattern, static_cast<int>(r.below(2000)) - 1));
        }});
    }
    for (uint32_t seed = 0; seed < 600; seed++) {
        out.push_back({"work " + std::to_string(seed), [seed](TreeSubject &t) {
            Random r(4000 + seed);
            return worked(t, r);
        }});
    }
    size_t n = 0;
    for (const std::string &text : jsonTexts()) {
        out.push_back({"json " + std::to_string(n++), [text](TreeSubject &t) {
            const std::optional<Forest> tree = t.fromJson(text);
            return tree ? shown(*tree) : "-";
        }});
    }
    return out;
}

inline std::string hashed(const std::string &s) {
    uint64_t h = 14695981039346656037u;
    for (const char c : s) h = (h ^ static_cast<unsigned char>(c)) * 1099511628211u;
    std::string out(16, '0');
    for (size_t i = 16; i-- > 0; h >>= 4) out[i] = "0123456789abcdef"[h & 15];
    return out;
}

} // namespace tree_cases
