//
//  IntakePath.cpp
//  foo_jl_intake
//

#include "intake/IntakePath.h"

#include <functional>
#include <utility>

#include "common/Text.h"

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr std::string_view kFileScheme = "file://";

bool isAlpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

bool isDigit(char c) {
    return c >= '0' && c <= '9';
}

// RFC 3986: scheme = ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ).
bool isScheme(std::string_view s) {
    if (s.empty() || !isAlpha(s[0])) return false;
    for (char c : s) {
        if (!isAlpha(c) && !isDigit(c) && c != '+' && c != '-' && c != '.') return false;
    }
    return true;
}

bool equalsIgnoringASCIICase(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = static_cast<char>(x - 'A' + 'a');
        if (y >= 'A' && y <= 'Z') y = static_cast<char>(y - 'A' + 'a');
        if (x != y) return false;
    }
    return true;
}

bool hasNonASCII(std::string_view s) {
    for (char c : s) {
        if (static_cast<unsigned char>(c) & 0x80) return true;
    }
    return false;
}

// True when `p` (which starts with '/') is ASCII and already in normal form,
// so it can be returned as is. One pass, no allocation.
bool isNormalASCII(std::string_view p) {
    const size_t n = p.size();
    for (size_t i = 0; i < n; i++) {
        const char c = p[i];
        if (static_cast<unsigned char>(c) & 0x80) return false;
        if (c != '/') continue;
        if (i + 1 == n) return n == 1;          // trailing '/', unless the path is "/"
        const char next = p[i + 1];
        if (next == '/') return false;          // "//"
        if (next != '.') continue;
        if (i + 2 == n || p[i + 2] == '/') return false;   // "/." segment
        if (p[i + 2] == '.' && (i + 3 == n || p[i + 3] == '/')) return false;  // "/.."
    }
    return true;
}

// Lexical normalisation of `p` (which starts with '/') into `out`.
void normalizeLexically(std::string_view p, std::string &out) {
    out.clear();
    out.reserve(p.size());
    const size_t n = p.size();
    size_t i = 0;
    while (i < n) {
        while (i < n && p[i] == '/') i++;
        size_t j = i;
        while (j < n && p[j] != '/') j++;
        const std::string_view seg = p.substr(i, j - i);
        i = j;
        if (seg.empty() || seg == ".") continue;
        if (seg == "..") {
            // Pop the last segment; at the top, ".." stays at "/".
            const size_t slash = out.rfind('/');
            out.resize(slash == std::string::npos ? 0 : slash);
            continue;
        }
        out += '/';
        out.append(seg.data(), seg.size());
    }
    if (out.empty()) out = "/";
}

// The key of a drive or share path (the header says how it is written).
PathStatus windowsKey(std::string_view p, std::string &out) {
    if (!path::isAbsolute(p, path::Style::Windows)) return PathStatus::Relative;
    std::string key = path::normalize(p, path::Style::Windows);
    for (char &c : key) {
        if (c == '\\') c = '/';
    }
    if (key.size() > 1 && key[1] == ':' && key[0] >= 'a' && key[0] <= 'z') {
        key[0] = static_cast<char>(key[0] - 'a' + 'A');
    }
    if (hasNonASCII(key)) {
        if (std::optional<std::string> composedKey = composed(key)) key = std::move(*composedKey);
    }
    out = std::move(key);
    return PathStatus::Ok;
}

size_t replacementCharacters(std::string_view s) {
    size_t count = 0;
    for (size_t at = s.find("\uFFFD"); at != std::string_view::npos; at = s.find("\uFFFD", at + 3)) count++;
    return count;
}

} // anonymous namespace

std::string withStrayA9Replaced(std::string_view s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (size_t i = 0; i < s.size();) {
        const unsigned char c = static_cast<unsigned char>(s[i]);
        if (c == 0xA9) {
            out += "\uFFFD";
            i++;
            continue;
        }
        const size_t length = c < 0xC0 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
        out += s.substr(i, length);
        i += length;
    }
    return out;
}

std::optional<std::string> composed(std::string_view s) {
    std::string repaired;
    if (!text::isValidUtf8(s)) {
        repaired = withStrayA9Replaced(s);
        if (!text::isValidUtf8(repaired)) return std::nullopt;
        s = repaired;
    }
    std::string out = text::normalize(s, text::Form::Composed);
    if (replacementCharacters(out) != replacementCharacters(s)) return std::nullopt;
    return out;
}

PathStatus normalizePath(std::string_view input, std::string &buffer, std::string_view &out, path::Style style) {
    out = std::string_view();
    if (input.empty()) return PathStatus::Empty;

    // The keys of shares are the same in either style, and pass a second time.
    if (style == path::Style::Windows && !input.starts_with("/smbfs:")) {
        const size_t sep = input.find("://");
        const bool hasScheme = sep != std::string_view::npos && isScheme(input.substr(0, sep)) && sep > 1;
        if (hasScheme) {
            if (!equalsIgnoringASCIICase(input.substr(0, sep + 3), kFileScheme)) return PathStatus::UnhandledScheme;
            input.remove_prefix(kFileScheme.size());
            if (input.empty()) return PathStatus::Empty;
        }
        const PathStatus status = windowsKey(input, buffer);
        if (status == PathStatus::Ok) out = buffer;
        return status;
    }

    std::string_view p = input;
    if (p[0] != '/') {
        const size_t sep = p.find("://");
        if (sep == std::string_view::npos || !isScheme(p.substr(0, sep))) {
            return PathStatus::Relative;
        }
        if (!equalsIgnoringASCIICase(p.substr(0, sep + 3), kFileScheme)) {
            return PathStatus::UnhandledScheme;
        }
        p.remove_prefix(kFileScheme.size());
        if (p.empty()) return PathStatus::Empty;
        // "file://host/path": a remote host is not a local path.
        if (p[0] != '/') return PathStatus::UnhandledScheme;
    }

    if (isNormalASCII(p)) {
        out = p;
        return PathStatus::Ok;
    }

    // `input` may view `buffer` itself (a path written into the reusable
    // buffer, then normalized in place). normalizeLexically clears and
    // appends to `buffer` while reading `p`, so copy it out first.
    // std::less gives a total order even for unrelated pointers.
    const std::less<const char *> before;
    const char *const bufBegin = buffer.data();
    if (before(p.data(), bufBegin + buffer.capacity()) &&
        before(bufBegin, p.data() + p.size())) {
        const std::string copy(p);
        normalizeLexically(copy, buffer);
    } else {
        normalizeLexically(p, buffer);
    }
    if (hasNonASCII(buffer)) {
        if (std::optional<std::string> key = composed(buffer)) buffer = std::move(*key);
    }
    out = buffer;
    return PathStatus::Ok;
}

bool asciiFolderOf(std::string_view input, std::string_view &head) {
    head = std::string_view();
    if (input.empty()) return false;
    std::string_view p = input;
    if (p[0] != '/') {
        // normalizePath accepts "file://" (any case) and then needs a '/'.
        if (p.size() < kFileScheme.size() ||
            !equalsIgnoringASCIICase(p.substr(0, kFileScheme.size()), kFileScheme)) {
            return false;
        }
        p.remove_prefix(kFileScheme.size());
        if (p.empty() || p[0] != '/') return false;
    }
    size_t first = 0;
    while (first < p.size() && !(static_cast<unsigned char>(p[first]) & 0x80)) first++;
    if (first == p.size()) return false;  // ASCII
    const size_t slash = p.rfind('/', first);
    if (slash == std::string_view::npos || slash == 0) return false;  // non-ASCII in the first segment
    // A ".." segment after the head could pop into it ("/a/b/é/../../c").
    const std::string_view rest = p.substr(slash + 1);
    size_t start = 0;
    while (start <= rest.size()) {
        size_t end = rest.find('/', start);
        if (end == std::string_view::npos) end = rest.size();
        if (end - start == 2 && rest[start] == '.' && rest[start + 1] == '.') return false;
        start = end + 1;
    }
    head = p.substr(0, slash);
    return true;
}

std::string pathOfKey(std::string_view key, path::Style style) {
    std::string out(key);
    if (style == path::Style::Windows) {
        for (char &c : out) {
            if (c == '/') c = '\\';
        }
    }
    return out;
}

PathStatus normalizePath(std::string_view input, std::string &out, path::Style style) {
    std::string buffer;
    std::string_view view;
    const PathStatus status = normalizePath(input, buffer, view, style);
    if (status != PathStatus::Ok) {
        out.clear();
    } else if (view.data() == buffer.data()) {
        out.swap(buffer);
    } else {
        out.assign(view.data(), view.size());
    }
    return status;
}

std::string_view parentKey(std::string_view key) {
    size_t root = 0;  // the length of a drive's or share's root
    if (key.size() > 2 && isAlpha(key[0]) && key[1] == ':' && key[2] == '/') {
        root = 3;
    } else if (key.size() > 2 && key[0] == '/' && key[1] == '/') {
        const size_t share = key.find('/', 2);
        const size_t end = share == std::string_view::npos ? share : key.find('/', share + 1);
        root = end == std::string_view::npos ? key.size() : end + 1;
    }
    if (key.size() <= 1 || key.size() == root) return {};
    const size_t slash = key.rfind('/');
    if (slash == std::string_view::npos) return {};
    return key.substr(0, slash < root ? root : slash == 0 ? 1 : slash);
}

bool isKeyUnder(std::string_view key, std::string_view base, bool foldCase) {
    if (base.empty() || key.size() < base.size()) return false;
    const std::string_view head = key.substr(0, base.size());
    if (foldCase ? !equalsIgnoringASCIICase(head, base) : head != base) return false;
    return key.size() == base.size() || base.back() == '/' || key[base.size()] == '/';
}

std::string pathInFolder(std::string_view directory, std::string_view name, path::Style style) {
    if (style == path::Style::Windows) return path::join(directory, name, style);
    std::string out(directory);
    if (out.empty() || out.back() != '/') out += '/';
    out += name;
    return out;
}

std::string lastComponent(const std::string &path, path::Style style) {
    const std::string_view separators = style == path::Style::Windows ? "/\\" : "/";
    size_t end = path.size();
    while (end > 1 && separators.find(path[end - 1]) != std::string_view::npos) end--;
    const size_t slash = path.find_last_of(separators, end - 1);
    return slash == std::string::npos ? path.substr(0, end) : path.substr(slash + 1, end - slash - 1);
}

const char *pathStatusName(PathStatus status) {
    switch (status) {
        case PathStatus::Ok: return "Ok";
        case PathStatus::Empty: return "Empty";
        case PathStatus::Relative: return "Relative";
        case PathStatus::UnhandledScheme: return "UnhandledScheme";
    }
    return "Unknown";
}

JL_COMPONENT_END
