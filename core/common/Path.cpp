#include "common/Path.h"
#include <algorithm>

JL_BEGIN
namespace path {
namespace {
constexpr std::size_t kNone = std::string_view::npos;

struct Root {
    std::size_t length = 0;       // bytes of the path it takes, with one separator after it
    std::string text;             // written out, with its separator
    bool absolute = false;
    bool hasFolder = false;       // starts at a top folder, which ".." can't leave. "C:a" doesn't
    bool verbatim = false;        // "\\?\": Windows takes "/", "." and ".." in it as they are
};

bool isAsciiLetter(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
bool startsWithDrive(std::string_view s) { return s.size() >= 2 && isAsciiLetter(s[0]) && s[1] == ':'; }
char upperAscii(char c) { return c >= 'a' && c <= 'z' ? static_cast<char>(c - 'a' + 'A') : c; }
bool equalsAnyCase(std::string_view a, std::string_view b) {
    return std::equal(a.begin(), a.end(), b.begin(), b.end(), [](char x, char y) { return upperAscii(x) == upperAscii(y); });
}

struct Separators {
    bool slash = true, backslash = false;
    bool operator()(char c) const { return (slash && c == '/') || (backslash && c == '\\'); }
};
Separators separatorsOf(Style s) { return {true, s == Style::Windows}; }

// The next name at or after `at`, which moves behind it. Empty at the end.
std::string_view nextName(std::string_view p, std::size_t& at, Separators isSeparator) {
    while (at < p.size() && isSeparator(p[at])) ++at;
    const std::size_t begin = at;
    while (at < p.size() && !isSeparator(p[at])) ++at;
    return p.substr(begin, at - begin);
}

// Adds the server and share at `at` to the root.
void takeShare(std::string_view p, std::size_t at, Separators isSeparator, Root& root) {
    for (int i = 0; i < 2; ++i) {
        const std::string_view name = nextName(p, at, isSeparator);
        if (name.empty()) break;
        root.text.append(name) += '\\';
        root.length = at;
    }
}

Root windowsRoot(std::string_view p) {
    Root root;
    Separators isSeparator = separatorsOf(Style::Windows);
    const bool twoSeparators = p.size() >= 2 && isSeparator(p[0]) && isSeparator(p[1]);

    if (twoSeparators && p.size() >= 4 && (p[2] == '?' || p[2] == '.') && isSeparator(p[3])) {
        root.absolute = root.hasFolder = true;
        root.verbatim = p.starts_with("\\\\?\\");
        if (root.verbatim) isSeparator.slash = false;
        root.length = 4;
        root.text = {'\\', '\\', p[2], '\\'};
        std::size_t at = 4;
        const std::string_view first = nextName(p, at, isSeparator);
        if (!first.empty()) {
            root.text.append(first) += '\\';
            root.length = at;
            if (equalsAnyCase(first, "UNC")) takeShare(p, at, isSeparator, root);
        }
    } else if (twoSeparators && p.size() >= 3 && !isSeparator(p[2])) {
        root.absolute = root.hasFolder = true;
        root.text = "\\\\";
        takeShare(p, 2, isSeparator, root);
    } else if (startsWithDrive(p)) {
        root.length = 2;
        root.text = p.substr(0, 2);
        if (p.size() > 2 && isSeparator(p[2])) {
            root.absolute = root.hasFolder = true;
            root.text += '\\';
        }
    } else if (!p.empty() && isSeparator(p[0])) {
        root.hasFolder = true;                                     // the top folder of the current drive
        root.text = "\\";
    }
    if (root.hasFolder && root.length < p.size() && isSeparator(p[root.length])) ++root.length;
    return root;
}

Root rootOf(std::string_view p, Style s) {
    if (s == Style::Windows) return windowsRoot(p);
    Root root;
    if (p.starts_with('/')) root = {1, "/", true, true, false};
    return root;
}

struct Parts {
    Root root;
    std::vector<std::string_view> names;
};
Parts partsOf(std::string_view p, Style s) {
    Parts parts{rootOf(p, s), {}};
    Separators isSeparator = separatorsOf(s);
    if (parts.root.verbatim) isSeparator.slash = false;
    std::size_t at = parts.root.length;
    for (std::string_view name = nextName(p, at, isSeparator); !name.empty(); name = nextName(p, at, isSeparator))
        parts.names.push_back(name);
    return parts;
}

void resolveDots(Parts& parts) {
    if (parts.root.verbatim) return;
    std::vector<std::string_view> kept;
    for (const std::string_view name : parts.names) {
        if (name == ".") continue;
        if (name != "..") kept.push_back(name);
        else if (!kept.empty() && kept.back() != "..") kept.pop_back();
        else if (!parts.root.hasFolder) kept.push_back(name);
    }
    parts.names = std::move(kept);
}

// How many ".." the names begin with.
std::size_t stepsUp(const Parts& parts) {
    const auto& names = parts.names;
    return static_cast<std::size_t>(std::find_if(names.begin(), names.end(), [](std::string_view n) { return n != ".."; }) - names.begin());
}

std::string written(const Parts& parts, Style s) {
    std::string out = parts.root.text;
    for (std::size_t i = 0; i < parts.names.size(); ++i) {
        if (i > 0) out += s == Style::Windows ? '\\' : '/';
        out += parts.names[i];
    }
    return out;
}

// Foundation finds no extension if it has a space or a mark that turns the direction of writing, with which
// "gpj.exe" can be made to look like "exe.jpg".
bool canBeExtension(std::string_view s) {
    if (s.empty() || s.find(' ') != kNone || s.find("\xD8\x9C") != kNone) return false;   // U+061C
    for (std::size_t i = 0; i + 2 < s.size(); ++i) {
        if (s[i] != '\xE2') continue;
        const auto second = static_cast<unsigned char>(s[i + 1]), third = static_cast<unsigned char>(s[i + 2]);
        if (second == 0x80 && (third == 0x8E || third == 0x8F || (third >= 0xAA && third <= 0xAE))) return false;
        if (second == 0x81 && third >= 0xA6 && third <= 0xA9) return false;
    }
    return true;
}

// Where the dot of the extension is in fileName(p), or kNone.
std::size_t extensionDot(std::string_view p, std::string_view name, Style s) {
    const std::size_t dot = name.rfind('.');
    if (dot == kNone || !canBeExtension(name.substr(dot + 1))) return kNone;
    const std::string_view before = name.substr(0, dot);
    if (before.empty() || before == "." || before == "..") return kNone;
    if (s == Style::Windows && partsOf(p, s).names.empty()) return kNone;   // the root of a share with a dot in its name
    return dot;
}

bool isDeviceName(std::string_view name) {
    std::string_view base = name.substr(0, name.find('.'));
    while (base.ends_with(' ')) base.remove_suffix(1);             // "CON .txt" is the console too
    for (const std::string_view device : {"CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"})
        if (equalsAnyCase(base, device)) return true;
    if (base.size() < 4 || !(equalsAnyCase(base.substr(0, 3), "COM") || equalsAnyCase(base.substr(0, 3), "LPT"))) return false;
    const std::string_view number = base.substr(3);
    return (number.size() == 1 && number[0] >= '0' && number[0] <= '9')
        || number == "\xC2\xB9" || number == "\xC2\xB2" || number == "\xC2\xB3";   // superscript 1 to 3
}

bool isRefusedInName(char c, bool windows) {
    const auto u = static_cast<unsigned char>(c);
    return u < 0x20 || u == 0x7F || c == '/' || (windows && std::string_view("\\:*?\"<>|").find(c) != kNone);
}

void cutToBytes(std::string& s, std::size_t limit) {
    if (s.size() <= limit) return;
    std::size_t end = limit;
    // Back to the start of a character. In bytes that aren't UTF-8 there may be none: three steps are enough.
    for (int i = 0; i < 3 && end > 0 && (static_cast<unsigned char>(s[end]) & 0xC0) == 0x80; ++i) --end;
    if ((static_cast<unsigned char>(s[end]) & 0xC0) == 0x80) end = limit;
    s.resize(end);
}
}

std::string root(std::string_view p, Style s) {
    Root r = rootOf(p, s);
    return r.absolute ? std::move(r.text) : std::string();
}

bool isAbsolute(std::string_view p, Style s) { return rootOf(p, s).absolute; }

std::string normalize(std::string_view p, Style s) {
    Parts parts = partsOf(p, s);
    resolveDots(parts);
    // "a\..\C:\x" is inside the current folder, and "C:\x" isn't.
    if (s == Style::Windows && parts.root.text.empty() && !parts.names.empty() && startsWithDrive(parts.names[0]))
        parts.names.insert(parts.names.begin(), ".");
    std::string out = written(parts, s);
    return out.empty() && !p.empty() ? "." : out;
}

std::string join(std::string_view base, std::string_view child, Style s) {
    if (base.empty()) return written(partsOf(child, s), s);
    Parts parts = partsOf(base, s);
    std::size_t at = 0;
    const Separators isSeparator = separatorsOf(s);
    for (std::string_view name = nextName(child, at, isSeparator); !name.empty(); name = nextName(child, at, isSeparator))
        parts.names.push_back(name);
    return written(parts, s);
}

std::string_view fileName(std::string_view p, Style s) {
    const Parts parts = partsOf(p, s);
    return parts.names.empty() ? p.substr(0, parts.root.length) : parts.names.back();
}

std::string_view stem(std::string_view p, Style s) {
    const std::string_view name = fileName(p, s);
    return name.substr(0, extensionDot(p, name, s));
}

std::string_view extension(std::string_view p, Style s) {
    const std::string_view name = fileName(p, s);
    const std::size_t dot = extensionDot(p, name, s);
    return dot == kNone ? std::string_view() : name.substr(dot + 1);
}

std::string parent(std::string_view p, Style s) {
    Parts parts = partsOf(p, s);
    if (!parts.names.empty()) parts.names.pop_back();
    return written(parts, s);
}

std::vector<std::string_view> components(std::string_view p, Style s) {
    Parts parts = partsOf(p, s);
    if (parts.root.length > 0) parts.names.insert(parts.names.begin(), p.substr(0, parts.root.length));
    return std::move(parts.names);
}

bool isWithin(std::string_view p, std::string_view folder, Style s) {
    if (p.empty() || folder.empty()) return false;
    Parts inner = partsOf(p, s), outer = partsOf(folder, s);
    resolveDots(inner);
    resolveDots(outer);
    // Drive letters, servers and shares never differ by case alone.
    if (s == Style::Windows ? !equalsAnyCase(inner.root.text, outer.root.text) : inner.root.text != outer.root.text) return false;
    const std::size_t depth = outer.names.size();
    // Everything that climbs no higher than "../.." is in it. In "\\?\" the dots are a name.
    if (!outer.root.hasFolder && stepsUp(outer) == depth) return stepsUp(inner) <= depth;
    if (inner.names.size() < depth || !std::equal(outer.names.begin(), outer.names.end(), inner.names.begin())) return false;
    // Only "\\?\" still has a ".." here. Some calls resolve it all the same, so it counts as outside.
    return inner.names.size() == depth || inner.names[depth] != "..";
}

std::string safeFileName(std::string_view name, const NameRules& rules) {
    const bool windows = rules.windowsReserved;
    const bool usable = !isRefusedInName(rules.replacement, windows) && static_cast<unsigned char>(rules.replacement) < 0x80;
    const char replacement = usable ? rules.replacement : '_';
    const std::size_t limit = std::max<std::size_t>(rules.maxBytes, 1);
    const auto trimEnd = [&](std::string& s) {
        while (windows && !s.empty() && (s.back() == '.' || s.back() == ' ')) s.pop_back();
    };

    std::string out(name);
    for (char& c : out)
        if (isRefusedInName(c, windows)) c = replacement;
    trimEnd(out);
    cutToBytes(out, limit);
    trimEnd(out);
    if (windows && isDeviceName(out)) {                            // after the cut, which can leave "CON" of "Concert"
        out.insert(out.begin(), '_');
        cutToBytes(out, limit);
        trimEnd(out);
    }
    if (out.empty() || out == "." || out == "..") out = "_";
    return out;
}

std::optional<std::string> fromFb2k(std::string_view location) {
    constexpr std::string_view kScheme = "file://";
    if (location.size() <= kScheme.size() || !equalsAnyCase(location.substr(0, kScheme.size()), kScheme)) return std::nullopt;
    return std::string(location.substr(kScheme.size()));
}

std::string toFb2k(std::string_view p) { return std::string("file://").append(p); }
}
JL_END
