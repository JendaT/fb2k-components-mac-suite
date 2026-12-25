//
//  TraktorNml.cpp
//  foo_plorg
//
//  Reads and edits Traktor's collection.nml. See TraktorNml.h.
//

#include "plorg/TraktorNml.h"

#include "common/Codec.h"
#include "plorg/PlorgDisk.h"

#include <algorithm>
#include <cstring>
#include <set>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

const size_t kMaxFileSize = 0x7FFFFFFF;  // offsets are 32-bit
const size_t kMaxDepth = 200;            // of nested elements; the second parser on the Mac stops at 256
const size_t kMaxAttributes = 64;        // per element
const size_t kCancelCheckInterval = 4096;
const size_t kXMLPiece = 4 * 1024 * 1024;  // see isValidXML

const char kRootName[] = "$ROOT";

struct Span {
    uint32_t off = 0;
    uint32_t len = 0;
};

// --- Text -------------------------------------------------------------------

bool isSpace(char c) {
    return c == ' ' || c == '\n' || c == '\t' || c == '\r';
}

bool isNameStart(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
}

bool isNameChar(char c) {
    return isNameStart(c) || (c >= '0' && c <= '9') || c == '-' || c == '.' || c == ':';
}

bool isXmlChar(uint32_t c) {
    if (c < 0x20) return c == '\t' || c == '\n' || c == '\r';
    return c <= 0xD7FF || (c >= 0xE000 && c <= 0xFFFD) || (c >= 0x10000 && c <= 0x10FFFF);
}

// Valid UTF-8 made of characters XML allows; control characters below 0x20 are
// not looked at here.
bool isValidUTF8(const char *data, size_t size) {
    const unsigned char *p = (const unsigned char *)data;
    size_t i = 0;
    while (i < size) {
        if (i + 8 <= size) {
            uint64_t word;
            memcpy(&word, p + i, 8);
            if ((word & 0x8080808080808080ULL) == 0) {
                i += 8;
                continue;
            }
        }
        unsigned char c = p[i];
        if (c < 0x80) {
            i++;
            continue;
        }
        size_t extra;
        uint32_t value, least;
        if ((c & 0xE0) == 0xC0) { extra = 1; value = c & 0x1F; least = 0x80; }
        else if ((c & 0xF0) == 0xE0) { extra = 2; value = c & 0x0F; least = 0x800; }
        else if ((c & 0xF8) == 0xF0) { extra = 3; value = c & 0x07; least = 0x10000; }
        else return false;
        if (size - i <= extra) return false;
        for (size_t k = 1; k <= extra; k++) {
            unsigned char cc = p[i + k];
            if ((cc & 0xC0) != 0x80) return false;
            value = (value << 6) | (cc & 0x3F);
        }
        if (value < least || !isXmlChar(value)) return false;
        i += extra + 1;
    }
    return true;
}

// Text that can be written into an attribute.
bool isWritableText(const std::string &s) {
    for (char c : s) {
        if (!isXmlChar((unsigned char)c)) return false;
    }
    return isValidUTF8(s.data(), s.size());
}

void appendUTF8(std::string &out, uint32_t c) {
    if (c < 0x80) {
        out += (char)c;
    } else if (c < 0x800) {
        out += (char)(0xC0 | (c >> 6));
        out += (char)(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
        out += (char)(0xE0 | (c >> 12));
        out += (char)(0x80 | ((c >> 6) & 0x3F));
        out += (char)(0x80 | (c & 0x3F));
    } else {
        out += (char)(0xF0 | (c >> 18));
        out += (char)(0x80 | ((c >> 12) & 0x3F));
        out += (char)(0x80 | ((c >> 6) & 0x3F));
        out += (char)(0x80 | (c & 0x3F));
    }
}

// Reads the entity at p[0] == '&'. Returns its length with the ';', 0 when it
// is not one of the five XML entities or a numeric one.
size_t readEntity(const char *p, size_t size, uint32_t &value) {
    size_t end = 1;
    while (end < size && end < 12 && p[end] != ';') end++;
    if (end >= size || p[end] != ';') return 0;
    const char *name = p + 1;
    size_t len = end - 1;
    auto is = [&](const char *s) { return strlen(s) == len && memcmp(name, s, len) == 0; };
    if (is("amp")) value = '&';
    else if (is("lt")) value = '<';
    else if (is("gt")) value = '>';
    else if (is("quot")) value = '"';
    else if (is("apos")) value = '\'';
    else if (len >= 2 && name[0] == '#') {
        bool hex = name[1] == 'x';
        size_t i = hex ? 2 : 1;
        if (i >= len) return 0;
        uint32_t v = 0;
        for (; i < len; i++) {
            char c = name[i];
            uint32_t digit;
            if (c >= '0' && c <= '9') digit = (uint32_t)(c - '0');
            else if (hex && c >= 'a' && c <= 'f') digit = (uint32_t)(c - 'a' + 10);
            else if (hex && c >= 'A' && c <= 'F') digit = (uint32_t)(c - 'A' + 10);
            else return 0;
            v = v * (hex ? 16 : 10) + digit;
            if (v > 0x10FFFF) return 0;
        }
        if (!isXmlChar(v)) return 0;
        value = v;
    } else {
        return 0;
    }
    return end + 1;
}

// Appends an attribute value that was checked during the parse, decoded.
void appendDecoded(std::string &out, const char *p, size_t len) {
    size_t i = 0;
    while (i < len) {
        const char *amp = (const char *)memchr(p + i, '&', len - i);
        size_t stop = amp ? (size_t)(amp - p) : len;
        out.append(p + i, stop - i);
        i = stop;
        if (i >= len) break;
        uint32_t c = 0;
        size_t n = readEntity(p + i, len - i, c);
        if (n == 0) {  // cannot happen after a successful parse
            out += p[i++];
            continue;
        }
        appendUTF8(out, c);
        i += n;
    }
}

// Escapes the way Traktor does: a raw '>' stays, line breaks become entities.
void appendEscaped(std::string &out, const std::string &s) {
    for (char c : s) {
        switch (c) {
            case '&': out += "&amp;"; break;
            case '<': out += "&lt;"; break;
            case '"': out += "&quot;"; break;
            case '\n': out += "&#xA;"; break;
            case '\r': out += "&#xD;"; break;
            case '\t': out += "&#x9;"; break;
            default: out += c;
        }
    }
}

void appendAttribute(std::string &out, const char *name, const std::string &value) {
    out += ' ';
    out += name;
    out += "=\"";
    appendEscaped(out, value);
    out += '"';
}

uint64_t hashKey(const std::string &s) {
    Fnv1a64 h;
    h.add(ByteView((const uint8_t *)s.data(), s.size()));
    return h.state;
}

// For error messages: quoted and kept short.
std::string quoted(const std::string &s) {
    const size_t kMax = 120;
    if (s.size() <= kMax) return "\"" + s + "\"";
    size_t end = kMax;
    while (end > 0 && ((unsigned char)s[end] & 0xC0) == 0x80) end--;
    return "\"" + s.substr(0, end) + "...\"";
}

bool isPlaylistUUID(const std::string &s) {
    if (s.size() != 32) return false;
    for (char c : s) {
        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
    }
    return true;
}

// --- Tokenizer ----------------------------------------------------------------

struct Attribute {
    Span name, value;
};

enum class Token { Open, Close, End, Error };

// Start and end tags only: no text, comments, CDATA, processing instructions,
// DOCTYPE or self-closing tags, none of which Traktor writes. Checks nesting.
class Scanner {
public:
    Scanner(const char *data, size_t size, const std::atomic<bool> *cancel)
        : _data(data), _size(size), _cancel(cancel) {}

    size_t tagStart = 0;  // offset of '<' of the last tag
    size_t pos = 0;       // just after it
    std::string error;

    size_t depth() const { return _stack.size(); }

    Token fail(const std::string &what) { return failAt(what, pos); }

    Token failAt(const std::string &what, size_t where) {
        if (error.empty()) error = what + " at byte " + std::to_string(where);
        return Token::Error;
    }

    // The XML declaration.
    bool prolog() {
        static const char kStart[] = "<?xml ";
        size_t limit = std::min(_size, (size_t)200);
        std::string head(_data, limit);
        size_t end = head.find("?>");
        if (head.compare(0, sizeof(kStart) - 1, kStart) != 0 || end == std::string::npos ||
            head.substr(0, end).find("encoding=\"UTF-8\"") == std::string::npos) {
            fail("the file does not start with a UTF-8 XML declaration");
            return false;
        }
        pos = end + 2;
        return true;
    }

    Token next() {
        if (!error.empty()) return Token::Error;
        while (pos < _size && isSpace(_data[pos])) pos++;
        if (pos >= _size) {
            if (!_stack.empty()) return fail("the file ends too early");
            return Token::End;
        }
        if (_data[pos] != '<') return fail("unexpected text");
        tagStart = pos++;
        if (pos >= _size) return fail("the file ends too early");
        if (_data[pos] == '/') return closeTag();
        if (_data[pos] == '!' || _data[pos] == '?') {
            return failAt("unexpected comment, CDATA or instruction", tagStart);
        }
        return openTag();
    }

    bool is(const char *name) const {
        size_t len = strlen(name);
        return _name.len == len && memcmp(_data + _name.off, name, len) == 0;
    }

    std::string name() const { return std::string(_data + _name.off, _name.len); }

    size_t attributeCount() const { return _attributeCount; }

    const Attribute *attribute(const char *name) const {
        size_t len = strlen(name);
        for (size_t i = 0; i < _attributeCount; i++) {
            const Attribute &a = _attributes[i];
            if (a.name.len == len && memcmp(_data + a.name.off, name, len) == 0) return &a;
        }
        return nullptr;
    }

    // After an Open: skips to just after the matching end tag.
    bool skipElement() {
        size_t target = _stack.size() - 1;
        while (_stack.size() > target) {
            Token t = next();
            if (t == Token::Error) return false;
            if (t == Token::End) {
                fail("the file ends too early");
                return false;
            }
        }
        return true;
    }

private:
    const char *_data;
    size_t _size;
    const std::atomic<bool> *_cancel;
    std::vector<Span> _stack;  // names of the open elements
    Span _name;
    Attribute _attributes[kMaxAttributes];
    size_t _attributeCount = 0;
    size_t _tags = 0;

    bool readName(Span &out) {
        size_t start = pos;
        if (pos >= _size || !isNameStart(_data[pos])) return false;
        while (pos < _size && isNameChar(_data[pos])) pos++;
        out.off = (uint32_t)start;
        out.len = (uint32_t)(pos - start);
        return true;
    }

    Token closeTag() {
        pos++;
        Span name;
        if (!readName(name)) return fail("bad end tag");
        while (pos < _size && isSpace(_data[pos])) pos++;
        if (pos >= _size) return fail("the file ends too early");
        if (_data[pos] != '>') return fail("bad end tag");
        pos++;
        if (_stack.empty() || _stack.back().len != name.len ||
            memcmp(_data + _stack.back().off, _data + name.off, name.len) != 0) {
            return failAt("the end tag " + quoted(std::string(_data + name.off, name.len)) +
                              " has no matching start tag", tagStart);
        }
        _stack.pop_back();
        _name = name;
        _attributeCount = 0;
        return Token::Close;
    }

    Token openTag() {
        if (++_tags % kCancelCheckInterval == 0 && _cancel && _cancel->load()) {
            error = "cancelled";
            return Token::Error;
        }
        if (!readName(_name)) return fail("bad start tag");
        _attributeCount = 0;
        for (;;) {
            size_t before = pos;
            while (pos < _size && isSpace(_data[pos])) pos++;
            if (pos >= _size) return fail("the file ends too early");
            char c = _data[pos];
            if (c == '>') {
                pos++;
                break;
            }
            if (c == '/') return fail("unexpected self-closing element " + quoted(name()));
            if (pos == before) return fail("bad start tag " + quoted(name()));
            if (!readAttribute()) return Token::Error;
        }
        if (_stack.size() >= kMaxDepth) return failAt("the elements are nested too deep", tagStart);
        _stack.push_back(_name);
        return Token::Open;
    }

    bool readAttribute() {
        if (_attributeCount >= kMaxAttributes) {
            fail("too many attributes in " + quoted(name()));
            return false;
        }
        Attribute a;
        if (!readName(a.name)) {
            fail("bad attribute in " + quoted(name()));
            return false;
        }
        if (_size - pos < 2 || _data[pos] != '=' || _data[pos + 1] != '"') {
            fail("bad attribute in " + quoted(name()));
            return false;
        }
        pos += 2;
        size_t start = pos;
        for (;;) {
            while (pos < _size && !stopsValue((unsigned char)_data[pos])) pos++;
            if (pos >= _size) {
                fail("the file ends too early");
                return false;
            }
            char c = _data[pos];
            if (c == '"') break;
            uint32_t value = 0;
            size_t len = c == '&' ? readEntity(_data + pos, _size - pos, value) : 0;
            if (len == 0) {
                fail(std::string(c == '&' ? "unknown entity" : "unexpected character") +
                     " in an attribute of " + quoted(name()));
                return false;
            }
            pos += len;
        }
        a.value.off = (uint32_t)start;
        a.value.len = (uint32_t)(pos - start);
        pos++;
        for (size_t i = 0; i < _attributeCount; i++) {
            const Span &other = _attributes[i].name;
            if (other.len == a.name.len &&
                memcmp(_data + other.off, _data + a.name.off, other.len) == 0) {
                fail("an attribute of " + quoted(name()) + " appears twice");
                return false;
            }
        }
        _attributes[_attributeCount++] = a;
        return true;
    }

    static bool stopsValue(unsigned char c) {
        return c == '"' || c == '&' || c == '<' || c < 0x20;
    }
};

struct EntryRec {
    uint32_t start = 0, end = 0;  // "<ENTRY" ... "</ENTRY>"
    Span volume, volumeId, dir, file, title, artist;
    bool analysed = false;
};

enum class NodeKind { Folder, Playlist, Smart };

// Offsets of one NODE. `head` is everything up to the first child of SUBNODES
// or PLAYLIST, `count` the value of COUNT or ENTRIES inside it.
struct NodeRec {
    NodeKind kind = NodeKind::Folder;
    uint32_t start = 0, end = 0;  // "<NODE" ... "</NODE>"
    uint32_t headEnd = 0;         // just after <SUBNODES ...> or <PLAYLIST ...>
    uint32_t contentEnd = 0;      // at </SUBNODES> or </PLAYLIST>
    Span count;
    uint32_t firstKey = 0, keyCount = 0;
    std::string problem;          // why the playlist cannot be edited; "" = it can
};

} // namespace

struct NmlDocument::Impl {
    std::shared_ptr<const NmlBytes> bytes;

    uint32_t collectionStart = 0;       // at <COLLECTION
    uint32_t collectionHeadEnd = 0;     // just after it
    uint32_t collectionContentEnd = 0;  // at </COLLECTION>
    Span collectionCount;
    uint32_t playlistsStart = 0, playlistsHeadEnd = 0, playlistsContentEnd = 0;

    std::vector<EntryRec> entries;
    std::vector<std::pair<uint64_t, uint32_t>> entryIndex;  // (hash of key, entry), sorted
    std::vector<NmlNode> nodes;
    std::vector<NodeRec> nodeRecs;                          // parallel to nodes
    std::vector<Span> keys;                                 // of all playlists
    std::map<std::string, int> playlistByUUID;

    std::string text(const Span &s) const {
        std::string out;
        appendDecoded(out, bytes->data() + s.off, s.len);
        return out;
    }

    void entryKey(const EntryRec &e, std::string &out) const {
        out.clear();
        for (const Span *s : {&e.volume, &e.dir, &e.file}) {
            appendDecoded(out, bytes->data() + s->off, s->len);
        }
    }

    std::string raw(size_t from, size_t to) const {
        return std::string(bytes->data() + from, to - from);
    }
};

namespace {

// --- Parser ---------------------------------------------------------------------

class Parser {
public:
    Parser(NmlDocument::Impl &impl, const std::atomic<bool> *cancel)
        : _d(impl), _s(impl.bytes->data(), impl.bytes->size(), cancel) {}

    bool run(std::string &err) {
        bool ok = document();
        if (!ok) err = _s.error.empty() ? std::string("the file cannot be read") : _s.error;
        return ok;
    }

private:
    NmlDocument::Impl &_d;
    Scanner _s;

    bool fail(const std::string &what) {
        _s.failAt(what, _s.tagStart);
        return false;
    }

    // The next tag must be a start tag with this name.
    bool expectOpen(const char *name) {
        Token t = _s.next();
        if (t == Token::Error) return false;
        if (t == Token::Open && _s.is(name)) return true;
        return fail(std::string("expected ") + name);
    }

    bool expectClose(const char *name) {
        Token t = _s.next();
        if (t == Token::Error) return false;
        if (t == Token::Close && _s.is(name)) return true;
        return fail(std::string("expected the end of ") + name);
    }

    bool required(const char *attribute, Span &out) {
        const Attribute *a = _s.attribute(attribute);
        if (!a) return fail(_s.name() + " has no " + attribute);
        out = a->value;
        return true;
    }

    bool parseCount(const Span &s, size_t &out) {
        if (s.len == 0 || s.len > 9) return fail("bad count");
        size_t n = 0;
        for (uint32_t i = 0; i < s.len; i++) {
            char c = _d.bytes->data()[s.off + i];
            if (c < '0' || c > '9') return fail("bad count");
            n = n * 10 + (size_t)(c - '0');
        }
        out = n;
        return true;
    }

    bool checkCount(const char *what, size_t stated, size_t found) {
        if (stated == found) return true;
        return fail(std::string(what) + " says " + std::to_string(stated) + " but holds " +
                    std::to_string(found));
    }

    bool document() {
        if (!_s.prolog() || !expectOpen("NML")) return false;
        Span version;
        if (!required("VERSION", version)) return false;
        if (_d.text(version) != "20") {
            return fail("NML version " + quoted(_d.text(version)) + " is not supported");
        }
        bool haveCollection = false, havePlaylists = false;
        for (;;) {
            Token t = _s.next();
            if (t == Token::Error) return false;
            if (t == Token::Close) break;  // </NML>
            if (_s.is("COLLECTION")) {
                if (haveCollection) return fail("more than one COLLECTION");
                haveCollection = true;
                if (!collection()) return false;
            } else if (_s.is("PLAYLISTS")) {
                if (havePlaylists) return fail("more than one PLAYLISTS");
                havePlaylists = true;
                if (!playlists()) return false;
            } else if (!_s.skipElement()) {
                return false;
            }
        }
        if (!haveCollection) return fail("there is no COLLECTION");
        if (!havePlaylists) return fail("there is no PLAYLISTS");
        Token t = _s.next();
        if (t == Token::Error) return false;
        if (t != Token::End) return fail("unexpected content after the end of NML");
        indexEntries();
        indexPlaylists();
        return true;
    }

    bool collection() {
        _d.collectionStart = (uint32_t)_s.tagStart;
        _d.collectionHeadEnd = (uint32_t)_s.pos;
        size_t stated = 0;
        if (!required("ENTRIES", _d.collectionCount) || !parseCount(_d.collectionCount, stated)) {
            return false;
        }
        for (;;) {
            Token t = _s.next();
            if (t == Token::Error) return false;
            if (t == Token::Close) break;
            if (!_s.is("ENTRY")) return fail("unexpected " + quoted(_s.name()) + " in COLLECTION");
            if (!entry()) return false;
        }
        _d.collectionContentEnd = (uint32_t)_s.tagStart;
        return checkCount("COLLECTION", stated, _d.entries.size());
    }

    bool entry() {
        EntryRec e;
        e.start = (uint32_t)_s.tagStart;
        if (const Attribute *a = _s.attribute("TITLE")) e.title = a->value;
        if (const Attribute *a = _s.attribute("ARTIST")) e.artist = a->value;
        bool haveLocation = false;
        for (;;) {
            Token t = _s.next();
            if (t == Token::Error) return false;
            if (t == Token::Close) break;
            if (_s.is("LOCATION")) {
                if (haveLocation) return fail("a track has more than one LOCATION");
                haveLocation = true;
                if (!required("VOLUME", e.volume) || !required("VOLUMEID", e.volumeId) ||
                    !required("DIR", e.dir) || !required("FILE", e.file)) {
                    return false;
                }
            } else if (_s.is("TEMPO")) {
                e.analysed = true;
            }
            if (!_s.skipElement()) return false;
        }
        if (!haveLocation) return fail("a track has no LOCATION");
        e.end = (uint32_t)_s.pos;
        _d.entries.push_back(e);
        return true;
    }

    bool playlists() {
        _d.playlistsStart = (uint32_t)_s.tagStart;
        _d.playlistsHeadEnd = (uint32_t)_s.pos;
        if (!expectOpen("NODE")) return false;

        std::vector<std::pair<int, size_t>> open;  // folders being read, with their stated COUNT
        if (!node(open)) return false;
        if (open.empty() || _d.nodes[0].name != kRootName) return fail("the playlist tree has no root");
        while (!open.empty()) {
            Token t = _s.next();
            if (t == Token::Error) return false;
            if (t == Token::Open) {
                if (!_s.is("NODE")) return fail("unexpected " + quoted(_s.name()) + " in a playlist folder");
                if (!node(open)) return false;
                continue;
            }
            // </SUBNODES>
            int index = open.back().first;
            _d.nodeRecs[(size_t)index].contentEnd = (uint32_t)_s.tagStart;
            if (!checkCount("a playlist folder", open.back().second,
                            _d.nodes[(size_t)index].children.size())) {
                return false;
            }
            if (!expectClose("NODE")) return false;
            _d.nodeRecs[(size_t)index].end = (uint32_t)_s.pos;
            open.pop_back();
        }
        if (!expectClose("PLAYLISTS")) return false;
        _d.playlistsContentEnd = (uint32_t)_s.tagStart;
        return true;
    }

    // After <NODE ...>. A folder is left open and pushed on `open`.
    bool node(std::vector<std::pair<int, size_t>> &open) {
        NodeRec rec;
        rec.start = (uint32_t)_s.tagStart;
        Span type, name;
        if (!required("TYPE", type) || !required("NAME", name)) return false;

        NmlNode n;
        n.name = _d.text(name);
        n.parent = open.empty() ? -1 : open.back().first;
        int index = (int)_d.nodes.size();
        if (n.parent >= 0) _d.nodes[(size_t)n.parent].children.push_back(index);

        const std::string kind = _d.text(type);
        size_t stated = 0;
        if (kind == "FOLDER") {
            rec.kind = NodeKind::Folder;
            n.folder = true;
            if (!expectOpen("SUBNODES") || !required("COUNT", rec.count) ||
                !parseCount(rec.count, stated)) {
                return false;
            }
            rec.headEnd = (uint32_t)_s.pos;
            open.emplace_back(index, stated);
        } else if (kind == "PLAYLIST") {
            rec.kind = NodeKind::Playlist;
            if (!playlist(rec, n)) return false;
        } else if (kind == "SMARTLIST") {
            // Left alone as a whole: listed, but never read or written.
            rec.kind = NodeKind::Smart;
            rec.problem = "it is a smart playlist";
            if (!_s.skipElement()) return false;
            rec.end = (uint32_t)_s.pos;
        } else {
            return fail("unknown playlist type " + quoted(kind));
        }
        _d.nodes.push_back(std::move(n));
        _d.nodeRecs.push_back(std::move(rec));
        return true;
    }

    bool playlist(NodeRec &rec, NmlNode &n) {
        if (!expectOpen("PLAYLIST")) return false;
        size_t stated = 0;
        if (!required("ENTRIES", rec.count) || !parseCount(rec.count, stated)) return false;
        rec.headEnd = (uint32_t)_s.pos;
        if (const Attribute *a = _s.attribute("UUID")) n.uuid = _d.text(a->value);
        const Attribute *type = _s.attribute("TYPE");
        if (!type || _d.text(type->value) != "LIST") rec.problem = "it is not a plain list";
        else if (n.uuid.empty()) rec.problem = "it has no ID";

        rec.firstKey = (uint32_t)_d.keys.size();
        for (;;) {
            Token t = _s.next();
            if (t == Token::Error) return false;
            if (t == Token::Close) break;
            if (!_s.is("ENTRY")) return fail("unexpected " + quoted(_s.name()) + " in a playlist");
            if (!playlistEntry(rec)) return false;
        }
        rec.contentEnd = (uint32_t)_s.tagStart;
        rec.keyCount = (uint32_t)(_d.keys.size() - rec.firstKey);
        n.entryCount = rec.keyCount;
        if (!checkCount("a playlist", stated, rec.keyCount)) return false;
        if (!expectClose("NODE")) return false;
        rec.end = (uint32_t)_s.pos;
        return true;
    }

    bool playlistEntry(NodeRec &rec) {
        static const char kExtra[] = "its entries hold more than a track";
        if (_s.attributeCount() != 0) rec.problem = kExtra;
        bool haveKey = false;
        for (;;) {
            Token t = _s.next();
            if (t == Token::Error) return false;
            if (t == Token::Close) break;
            if (!_s.is("PRIMARYKEY")) {
                rec.problem = kExtra;
                if (!_s.skipElement()) return false;
                continue;
            }
            if (haveKey) return fail("a playlist entry has more than one PRIMARYKEY");
            haveKey = true;
            Span key, type;
            if (!required("KEY", key) || !required("TYPE", type)) return false;
            if (_s.attributeCount() != 2 || _d.text(type) != "TRACK") rec.problem = kExtra;
            _d.keys.push_back(key);
            if (!expectClose("PRIMARYKEY")) return false;
        }
        if (!haveKey) return fail("a playlist entry has no PRIMARYKEY");
        return true;
    }

    void indexEntries() {
        _d.entryIndex.reserve(_d.entries.size());
        std::string key;
        for (size_t i = 0; i < _d.entries.size(); i++) {
            _d.entryKey(_d.entries[i], key);
            _d.entryIndex.emplace_back(hashKey(key), (uint32_t)i);
        }
        std::sort(_d.entryIndex.begin(), _d.entryIndex.end());
    }

    void indexPlaylists() {
        for (size_t i = 0; i < _d.nodes.size(); i++) {
            const std::string &uuid = _d.nodes[i].uuid;
            if (uuid.empty()) continue;
            auto added = _d.playlistByUUID.emplace(uuid, (int)i);
            if (added.second) continue;
            static const char kSame[] = "another playlist has the same ID";
            _d.nodeRecs[i].problem = kSame;
            _d.nodeRecs[(size_t)added.first->second].problem = kSame;
        }
    }
};

// --- Writing ------------------------------------------------------------------

std::string renderEntry(const NmlNewEntry &e) {
    std::string title = e.title;
    if (title.empty()) {  // every entry has a title: the file name without its extension
        size_t dot = e.loc.file.rfind('.');
        title = (dot == std::string::npos || dot == 0) ? e.loc.file : e.loc.file.substr(0, dot);
    }
    std::string out = "<ENTRY";
    appendAttribute(out, "TITLE", title);
    if (!e.artist.empty()) appendAttribute(out, "ARTIST", e.artist);
    out += "><LOCATION";
    appendAttribute(out, "DIR", e.loc.dir);
    appendAttribute(out, "FILE", e.loc.file);
    appendAttribute(out, "VOLUME", e.loc.volume);
    appendAttribute(out, "VOLUMEID", e.loc.volumeId.empty() ? e.loc.volume : e.loc.volumeId);
    out += "></LOCATION>\n";
    if (!e.album.empty()) {
        out += "<ALBUM";
        appendAttribute(out, "TITLE", e.album);
        out += "></ALBUM>\n";
    }
    out += "<MODIFICATION_INFO AUTHOR_TYPE=\"importer\"></MODIFICATION_INFO>\n<INFO";
    if (!e.importDate.empty()) appendAttribute(out, "IMPORT_DATE", e.importDate);
    if (e.sizeKB > 0) appendAttribute(out, "FILESIZE", std::to_string(e.sizeKB));
    out += "></INFO>\n</ENTRY>\n";
    return out;
}

std::string renderKeys(const std::vector<std::string> &keys) {
    std::string out;
    for (const std::string &key : keys) {
        out += "<ENTRY><PRIMARYKEY TYPE=\"TRACK\"";
        appendAttribute(out, "KEY", key);
        out += "></PRIMARYKEY>\n</ENTRY>\n";
    }
    return out;
}

// 1 to maxDigits digits at `at`, which moves past them. -1: none, or more.
int readNumber(const std::string &s, size_t &at, size_t maxDigits) {
    const size_t start = at;
    int value = 0;
    while (at < s.size() && s[at] >= '0' && s[at] <= '9') {
        if (at - start == maxDigits) return -1;
        value = value * 10 + (s[at++] - '0');
    }
    return at == start ? -1 : value;
}

bool isImportDate(const std::string &s) {
    size_t at = 0;
    const int year = readNumber(s, at, 4);
    if (year <= 0 || at >= s.size() || s[at++] != '/') return false;
    const int month = readNumber(s, at, 2);
    if (month < 1 || month > 12 || at >= s.size() || s[at++] != '/') return false;
    const int day = readNumber(s, at, 2);
    return day >= 1 && day <= 31 && at == s.size();
}

class Editor {
public:
    Editor(const NmlDocument &doc, const NmlEdit &edit) : _doc(doc), _d(doc.impl()), _edit(edit) {}

    bool run(std::string &out, std::string &err) {
        if (!checkEntries(err) || !checkNodes(err) || !checkPlaylists(err)) return false;
        spliceCollection();
        spliceNewNodes();
        splicePlaylists();
        return build(out, err);
    }

private:
    struct Splice {
        size_t off, len;
        std::string text;
    };

    const NmlDocument &_doc;
    const NmlDocument::Impl &_d;
    const NmlEdit &_edit;
    std::vector<Splice> _splices;
    std::set<std::string> _newKeys;
    std::map<std::string, std::vector<const NmlNewNode *>> _byTempParent;
    std::map<int, std::vector<const NmlNewNode *>> _byParent;

    bool checkEntries(std::string &err) {
        for (const NmlNewEntry &e : _edit.newEntries) {
            const NmlLocation &l = e.loc;
            const std::string key = l.key();
            if (l.volume.empty() || l.file.empty() || l.dir.size() < 2 ||
                l.dir.compare(0, 2, "/:") != 0 || l.dir.compare(l.dir.size() - 2, 2, "/:") != 0) {
                err = "a new track has no proper location: " + quoted(key);
                return false;
            }
            for (const std::string *s : {&l.volume, &l.volumeId, &l.dir, &l.file, &e.title, &e.artist, &e.album}) {
                if (!isWritableText(*s)) {
                    err = "a new track has text that cannot be written: " + quoted(key);
                    return false;
                }
            }
            if (!e.importDate.empty() && !isImportDate(e.importDate)) {
                err = "bad import date " + quoted(e.importDate);
                return false;
            }
            if (_doc.findEntry(key) >= 0 || !_newKeys.insert(key).second) {
                err = "a new track is in the collection already: " + quoted(key);
                return false;
            }
        }
        return true;
    }

    bool checkNodes(std::string &err) {
        std::map<std::string, const NmlNewNode *> byTempId;
        std::set<std::string> uuids;
        for (const NmlNewNode &n : _edit.newNodes) {
            if (n.name.empty() || n.name.find('\\') != std::string::npos || !isWritableText(n.name)) {
                err = "Traktor does not allow the name " + quoted(n.name);
                return false;
            }
            if (!n.tempId.empty() && !byTempId.emplace(n.tempId, &n).second) {
                err = "two new folders or playlists share an ID";
                return false;
            }
            if (n.folder) {
                if (!n.uuid.empty()) {
                    err = "a new folder cannot have an ID: " + quoted(n.name);
                    return false;
                }
                continue;
            }
            if (!isPlaylistUUID(n.uuid) || _doc.findPlaylist(n.uuid) >= 0 ||
                !uuids.insert(n.uuid).second) {
                err = "the new playlist " + quoted(n.name) + " has no proper ID of its own";
                return false;
            }
        }

        size_t placed = 0;
        std::set<std::string> folderNames;  // "parent\0name" of new folders
        for (const NmlNewNode &n : _edit.newNodes) {
            bool hasParent = n.parent >= 0, hasTempParent = !n.parentTempId.empty();
            auto temp = byTempId.find(n.parentTempId);
            bool ok = hasParent != hasTempParent;
            if (ok && hasParent) {
                ok = (size_t)n.parent < _doc.nodes().size() && _doc.nodes()[(size_t)n.parent].folder;
            }
            if (ok && hasTempParent) ok = temp != byTempId.end() && temp->second->folder;
            if (!ok) {
                err = "there is no folder to put " + quoted(n.name) + " in";
                return false;
            }
            if (n.folder) {
                bool taken = !folderNames.insert((hasParent ? std::to_string(n.parent) : "t" + n.parentTempId) +
                                                 std::string(1, '\0') + n.name).second;
                if (hasParent) {
                    for (int c : _doc.nodes()[(size_t)n.parent].children) {
                        const NmlNode &sibling = _doc.nodes()[(size_t)c];
                        if (sibling.folder && sibling.name == n.name) taken = true;
                    }
                }
                if (taken) {
                    err = "there is a folder " + quoted(n.name) + " already";
                    return false;
                }
            }
            if (hasParent) _byParent[n.parent].push_back(&n);
            else _byTempParent[n.parentTempId].push_back(&n);
        }
        // New folders that contain each other hang on no existing folder.
        for (const auto &p : _byParent) placed += countBelow(p.second);
        if (placed != _edit.newNodes.size()) {
            err = "the new folders contain each other";
            return false;
        }
        return true;
    }

    // Nodes reachable from these. Each node has one parent, so a cycle is
    // never entered from outside it.
    size_t countBelow(const std::vector<const NmlNewNode *> &nodes) const {
        size_t n = 0;
        std::vector<const NmlNewNode *> todo(nodes);
        while (!todo.empty()) {
            const NmlNewNode *node = todo.back();
            todo.pop_back();
            n++;
            if (!node->folder || node->tempId.empty()) continue;
            auto kids = _byTempParent.find(node->tempId);
            if (kids != _byTempParent.end()) todo.insert(todo.end(), kids->second.begin(), kids->second.end());
        }
        return n;
    }

    bool checkPlaylists(std::string &err) {
        std::set<std::string> created;
        for (const NmlNewNode &n : _edit.newNodes) {
            if (!n.folder) created.insert(n.uuid);
        }
        for (const auto &p : _edit.playlistKeys) {
            if (!created.count(p.first)) {
                int node = _doc.findPlaylist(p.first);
                if (node < 0) {
                    err = "the playlist " + quoted(p.first) + " is gone";
                    return false;
                }
                std::string why;
                if (!_doc.playlistEditable(node, why)) {
                    err = "the playlist " + quoted(_doc.nodes()[(size_t)node].name) +
                          " cannot be changed: " + why;
                    return false;
                }
            }
            for (const std::string &key : p.second) {
                if (!_newKeys.count(key) && _doc.findEntry(key) < 0) {
                    err = "a playlist track is not in the collection: " + quoted(key);
                    return false;
                }
            }
        }
        return true;
    }

    void splice(size_t off, size_t len, std::string text) {
        _splices.push_back({off, len, std::move(text)});
    }

    void spliceCollection() {
        if (_edit.newEntries.empty()) return;
        splice(_d.collectionCount.off, _d.collectionCount.len,
               std::to_string(_d.entries.size() + _edit.newEntries.size()));
        std::string text;
        for (const NmlNewEntry &e : _edit.newEntries) text += renderEntry(e);
        splice(_d.collectionContentEnd, 0, std::move(text));
    }

    std::string renderNode(const NmlNewNode &n, size_t depth = 0) const {
        std::string out = std::string("<NODE TYPE=\"") + (n.folder ? "FOLDER" : "PLAYLIST") + "\"";
        appendAttribute(out, "NAME", n.name);
        if (n.folder) {
            std::vector<const NmlNewNode *> children;
            auto kids = _byTempParent.find(n.tempId);
            if (!n.tempId.empty() && kids != _byTempParent.end()) children = kids->second;
            out += "><SUBNODES COUNT=\"" + std::to_string(children.size()) + "\">";
            if (depth < kMaxDepth) out += renderNodes(children, true, depth + 1) + renderNodes(children, false, depth + 1);
            out += "</SUBNODES>\n</NODE>\n";
        } else {
            auto keys = _edit.playlistKeys.find(n.uuid);
            size_t count = keys == _edit.playlistKeys.end() ? 0 : keys->second.size();
            out += "><PLAYLIST ENTRIES=\"" + std::to_string(count) + "\" TYPE=\"LIST\" UUID=\"" + n.uuid + "\">";
            if (count > 0) out += renderKeys(keys->second);
            out += "</PLAYLIST>\n</NODE>\n";
        }
        return out;
    }

    std::string renderNodes(const std::vector<const NmlNewNode *> &nodes, bool folders, size_t depth = 0) const {
        std::string out;
        for (const NmlNewNode *n : nodes) {
            if (n->folder == folders) out += renderNode(*n, depth);
        }
        return out;
    }

    // Traktor lists folders before playlists: new folders go after the last
    // folder, new playlists at the end.
    void spliceNewNodes() {
        for (const auto &p : _byParent) {
            const NmlNode &parent = _doc.nodes()[(size_t)p.first];
            const NodeRec &rec = _d.nodeRecs[(size_t)p.first];
            splice(rec.count.off, rec.count.len, std::to_string(parent.children.size() + p.second.size()));
            size_t folderPos = rec.contentEnd;
            for (int c : parent.children) {
                if (_doc.nodes()[(size_t)c].folder) continue;
                folderPos = _d.nodeRecs[(size_t)c].start;
                break;
            }
            std::string folders = renderNodes(p.second, true), lists = renderNodes(p.second, false);
            if (!folders.empty()) splice(folderPos, 0, std::move(folders));
            if (!lists.empty()) splice(rec.contentEnd, 0, std::move(lists));
        }
    }

    void splicePlaylists() {
        for (const auto &p : _edit.playlistKeys) {
            int node = _doc.findPlaylist(p.first);
            if (node < 0 || _doc.playlistKeys(node) == p.second) continue;
            const NodeRec &rec = _d.nodeRecs[(size_t)node];
            splice(rec.count.off, rec.count.len, std::to_string(p.second.size()));
            splice(rec.headEnd, rec.contentEnd - rec.headEnd, renderKeys(p.second));
        }
    }

    bool build(std::string &out, std::string &err) {
        std::stable_sort(_splices.begin(), _splices.end(),
                         [](const Splice &a, const Splice &b) { return a.off < b.off; });
        size_t size = _d.bytes->size(), at = 0;
        for (const Splice &s : _splices) {
            if (s.off < at) {
                err = "two parts of the edit overlap";
                return false;
            }
            at = s.off + s.len;
            size = size - s.len + s.text.size();
        }
        if (size > kMaxFileSize) {
            err = "the collection would become too large";
            return false;
        }
        std::string result;
        result.reserve(size);
        at = 0;
        for (const Splice &s : _splices) {
            result.append(_d.bytes->data() + at, s.off - at);
            result += s.text;
            at = s.off + s.len;
        }
        result.append(_d.bytes->data() + at, _d.bytes->size() - at);
        out = std::move(result);
        return true;
    }
};

// --- Verifying ------------------------------------------------------------------

class Verifier {
public:
    Verifier(const NmlDocument &before, const NmlEdit &edit, const NmlDocument &after)
        : _before(before), _after(after), _b(before.impl()), _a(after.impl()), _edit(edit) {}

    bool run(std::string &err) {
        bool ok = outside() && collection() && tree() && keysHaveEntries();
        if (!ok) err = _err;
        return ok;
    }

private:
    const NmlDocument &_before, &_after;
    const NmlDocument::Impl &_b, &_a;
    const NmlEdit &_edit;
    std::string _err;
    std::set<const NmlNewNode *> _found;  // new nodes seen in `after`

    bool fail(const std::string &what) {
        _err = what;
        return false;
    }

    bool sameBytes(size_t b0, size_t b1, size_t a0, size_t a1) const {
        return b1 - b0 == a1 - a0 && memcmp(_b.bytes->data() + b0, _a.bytes->data() + a0, b1 - b0) == 0;
    }

    // Equal apart from the count inside.
    bool sameHead(size_t b0, size_t b1, const Span &bCount, size_t a0, size_t a1, const Span &aCount) const {
        return sameBytes(b0, bCount.off, a0, aCount.off) &&
               sameBytes(bCount.off + bCount.len, b1, aCount.off + aCount.len, a1);
    }

    bool outside() {
        bool collectionFirst = _b.collectionStart < _b.playlistsStart;
        if (collectionFirst != (_a.collectionStart < _a.playlistsStart)) return fail("the file was reordered");

        size_t b1 = collectionFirst ? _b.collectionStart : _b.playlistsStart;
        size_t a1 = collectionFirst ? _a.collectionStart : _a.playlistsStart;
        size_t b2 = collectionFirst ? _b.collectionContentEnd : _b.playlistsContentEnd;
        size_t a2 = collectionFirst ? _a.collectionContentEnd : _a.playlistsContentEnd;
        size_t b3 = collectionFirst ? _b.playlistsStart : _b.collectionStart;
        size_t a3 = collectionFirst ? _a.playlistsStart : _a.collectionStart;
        size_t b4 = collectionFirst ? _b.playlistsContentEnd : _b.collectionContentEnd;
        size_t a4 = collectionFirst ? _a.playlistsContentEnd : _a.collectionContentEnd;

        if (!sameBytes(0, b1, 0, a1) || !sameBytes(b2, b3, a2, a3) ||
            !sameBytes(b4, _b.bytes->size(), a4, _a.bytes->size()) ||
            !sameHead(_b.collectionStart, _b.collectionHeadEnd, _b.collectionCount,
                      _a.collectionStart, _a.collectionHeadEnd, _a.collectionCount) ||
            !sameBytes(_b.playlistsStart, _b.playlistsHeadEnd, _a.playlistsStart, _a.playlistsHeadEnd)) {
            return fail("something outside the tracks and playlists changed");
        }
        return true;
    }

    bool collection() {
        size_t old = _b.entries.size(), added = _edit.newEntries.size();
        if (_a.entries.size() != old + added) {
            return fail("the collection has " + std::to_string(_a.entries.size()) + " tracks instead of " +
                        std::to_string(old + added));
        }
        for (size_t i = 0; i < old; i++) {
            const EntryRec &b = _b.entries[i], &a = _a.entries[i];
            if (!sameBytes(b.start, b.end, a.start, a.end)) {
                return fail("a track changed: " + quoted(_before.entryLocation(i).key()));
            }
        }
        for (size_t i = 0; i < added; i++) {
            const NmlNewEntry &want = _edit.newEntries[i];
            const EntryRec &a = _a.entries[old + i];
            NmlLocation got = _after.entryLocation(old + i);
            if (got.volume != want.loc.volume || got.dir != want.loc.dir || got.file != want.loc.file ||
                _a.raw(a.start, a.end) + "\n" != renderEntry(want)) {
                return fail("a new track is not as planned: " + quoted(want.loc.key()));
            }
        }
        return true;
    }

    bool tree() {
        if (!sameFolder(0, 0)) return false;
        if (_found.size() != _edit.newNodes.size()) return fail("a new folder or playlist is missing");
        return true;
    }

    // Walks both trees. Old nodes must be there in their order; whatever else
    // is there must be a new node of the edit. Parse limits the depth.
    bool sameFolder(int b, int a) {
        const NmlNode &bn = _before.nodes()[(size_t)b], &an = _after.nodes()[(size_t)a];
        const NodeRec &br = _b.nodeRecs[(size_t)b], &ar = _a.nodeRecs[(size_t)a];
        if (!sameHead(br.start, br.headEnd, br.count, ar.start, ar.headEnd, ar.count)) {
            return fail("the folder " + quoted(bn.name) + " changed");
        }
        size_t next = 0;
        for (int child : an.children) {
            const NmlNode &c = _after.nodes()[(size_t)child];
            if (const NmlNewNode *planned = plannedNode(c, [&](const NmlNewNode &n) { return n.parent == b; })) {
                if (!newNode(*planned, child)) return false;
                continue;
            }
            if (next >= bn.children.size()) return fail("there is an unplanned playlist: " + quoted(c.name));
            if (!sameNode(bn.children[next++], child)) return false;
        }
        if (next != bn.children.size()) {
            return fail("a playlist is gone: " +
                        quoted(_before.nodes()[(size_t)bn.children[next]].name));
        }
        return true;
    }

    bool sameNode(int b, int a) {
        const NmlNode &bn = _before.nodes()[(size_t)b], &an = _after.nodes()[(size_t)a];
        const NodeRec &br = _b.nodeRecs[(size_t)b], &ar = _a.nodeRecs[(size_t)a];
        if (bn.folder != an.folder || bn.name != an.name || bn.uuid != an.uuid || br.kind != ar.kind) {
            return fail(quoted(bn.name) + " became " + quoted(an.name));
        }
        if (bn.folder) return sameFolder(b, a);
        auto planned = _edit.playlistKeys.find(bn.uuid);
        if (br.kind != NodeKind::Playlist || planned == _edit.playlistKeys.end()) {
            if (sameBytes(br.start, br.end, ar.start, ar.end)) return true;
            return fail("a playlist that was not to change did: " + quoted(bn.name));
        }
        if (!sameHead(br.start, br.headEnd, br.count, ar.start, ar.headEnd, ar.count)) {
            return fail("the playlist " + quoted(bn.name) + " changed");
        }
        return keysAsPlanned(a, planned->second);
    }

    template <typename Where>
    const NmlNewNode *plannedNode(const NmlNode &n, Where where) const {
        for (const NmlNewNode &p : _edit.newNodes) {
            if (p.folder == n.folder && p.name == n.name && p.uuid == n.uuid && where(p) && !_found.count(&p)) {
                return &p;
            }
        }
        return nullptr;
    }

    bool newNode(const NmlNewNode &planned, int a) {
        _found.insert(&planned);
        const NmlNode &an = _after.nodes()[(size_t)a];
        if (!planned.folder) {
            auto keys = _edit.playlistKeys.find(planned.uuid);
            return keysAsPlanned(a, keys == _edit.playlistKeys.end() ? std::vector<std::string>() : keys->second);
        }
        for (int child : an.children) {
            const NmlNode &c = _after.nodes()[(size_t)child];
            const NmlNewNode *p = plannedNode(c, [&](const NmlNewNode &n) {
                return n.parent < 0 && !planned.tempId.empty() && n.parentTempId == planned.tempId;
            });
            if (!p) return fail("there is an unplanned playlist: " + quoted(c.name));
            if (!newNode(*p, child)) return false;
        }
        return true;
    }

    bool keysAsPlanned(int a, const std::vector<std::string> &keys) {
        std::string why;
        if (_after.playlistEditable(a, why) && _after.playlistKeys(a) == keys) return true;
        return fail("a playlist is not as planned: " + quoted(_after.nodes()[(size_t)a].name));
    }

    bool keysHaveEntries() {
        std::string key;
        for (size_t i = 0; i < _after.nodes().size(); i++) {
            for (const std::string &k : _after.playlistKeys((int)i)) {
                if (_after.findEntry(k) >= 0) continue;
                return fail("the playlist " + quoted(_after.nodes()[i].name) +
                            " holds a track that is not in the collection: " + quoted(k));
            }
        }
        return true;
    }
};

// --- The second opinion on the syntax -------------------------------------------

// The Mac's parser holds about ten times the text in memory, 1.7 GB for a large
// collection. So a parser gets the file in pieces: runs of whole tracks, each wrapped
// in an element of its own, and then the file without the tracks. Together
// they are valid exactly when the file is.
bool isValidXML(const NmlDocument::Impl &d, const XmlCheck &accepts, std::string &err) {
    const std::vector<EntryRec> &entries = d.entries;
    auto invalid = [&](size_t start) {
        err = "the changed file is not valid XML after byte " + std::to_string(start);
        return false;
    };
    size_t first = 0;
    while (first < entries.size()) {
        size_t last = first;
        while (last + 1 < entries.size() && entries[last].end - entries[first].start < kXMLPiece) last++;
        // With the white space up to the next run.
        size_t end = last + 1 < entries.size() ? entries[last + 1].start : entries[last].end;
        if (!accepts("<x>" + d.raw(entries[first].start, end) + "</x>")) {
            return invalid(entries[first].start);
        }
        first = last + 1;
    }
    size_t from = entries.empty() ? d.collectionContentEnd : entries.front().start;
    size_t to = entries.empty() ? d.collectionContentEnd : entries.back().end;
    return accepts(d.raw(0, from) + d.raw(to, d.bytes->size())) || invalid(0);
}

} // namespace

// --- Public -----------------------------------------------------------------------

NmlBytes::NmlBytes(std::string text)
    : _text(std::move(text)), _data(_text.data()), _size(_text.size()) {}

NmlBytes::NmlBytes(Bytes file)
    : _file(std::move(file)), _data(reinterpret_cast<const char *>(_file.data())), _size(_file.size()) {}

std::shared_ptr<const NmlBytes> NmlBytes::read(Files &files, const std::string &path, std::string &err) {
    const Result<FileInfo> before = files.stat(path);
    if (!before) {
        err = "cannot open the collection: " + reasonOf(before.error());
        return nullptr;
    }
    if (before.value().type != FileInfo::Type::File) {
        err = "the collection is not a file";
        return nullptr;
    }
    if (before.value().size > kMaxFileSize) {
        err = "the collection is too large";
        return nullptr;
    }
    Result<Bytes> bytes = files.read(path, kMaxFileSize);
    if (!bytes && bytes.error().kind != ErrorKind::TooLarge) {
        const ErrorKind kind = bytes.error().kind;
        const bool opened = kind != ErrorKind::Denied && kind != ErrorKind::NotFound;
        err = std::string("cannot ") + (opened ? "read" : "open") + " the collection: " + reasonOf(bytes.error());
        return nullptr;
    }
    const Result<FileInfo> after = files.stat(path);
    const auto &was = before.value();
    if (!bytes || !after || bytes.value().size() != was.size || after.value().size != was.size ||
        after.value().modified != was.modified || after.value().volume != was.volume || after.value().id != was.id) {
        err = "the collection changed while it was read";
        return nullptr;
    }
    return std::shared_ptr<const NmlBytes>(new NmlBytes(std::move(bytes.value())));
}

std::shared_ptr<const NmlBytes> NmlBytes::fromString(std::string text) {
    return std::shared_ptr<const NmlBytes>(new NmlBytes(std::move(text)));
}

NmlDocument::NmlDocument() : _impl(new Impl) {}
NmlDocument::~NmlDocument() = default;

std::unique_ptr<NmlDocument> NmlDocument::parse(std::shared_ptr<const NmlBytes> bytes, std::string &err,
                                                const std::atomic<bool> *cancel) {
    if (!bytes || bytes->size() == 0) {
        err = "the file is empty";
        return nullptr;
    }
    if (bytes->size() > kMaxFileSize) {
        err = "the file is too large";
        return nullptr;
    }
    if (cancel && cancel->load()) {
        err = "cancelled";
        return nullptr;
    }
    if (!isValidUTF8(bytes->data(), bytes->size())) {
        err = "the file is not valid UTF-8";
        return nullptr;
    }
    std::unique_ptr<NmlDocument> doc(new NmlDocument());
    doc->_impl->bytes = std::move(bytes);
    if (!Parser(*doc->_impl, cancel).run(err)) return nullptr;
    return doc;
}

const std::vector<NmlNode> &NmlDocument::nodes() const {
    return _impl->nodes;
}

int NmlDocument::findPlaylist(const std::string &uuid) const {
    auto it = _impl->playlistByUUID.find(uuid);
    return it == _impl->playlistByUUID.end() ? -1 : it->second;
}

std::vector<std::string> NmlDocument::playlistKeys(int node) const {
    std::vector<std::string> out;
    if (node < 0 || (size_t)node >= _impl->nodeRecs.size()) return out;
    const NodeRec &rec = _impl->nodeRecs[(size_t)node];
    out.reserve(rec.keyCount);
    for (uint32_t i = 0; i < rec.keyCount; i++) out.push_back(_impl->text(_impl->keys[rec.firstKey + i]));
    return out;
}

bool NmlDocument::playlistEditable(int node, std::string &why) const {
    if (node < 0 || (size_t)node >= _impl->nodeRecs.size() || _impl->nodes[(size_t)node].folder) {
        why = "it is not a playlist";
        return false;
    }
    why = _impl->nodeRecs[(size_t)node].problem;
    return why.empty();
}

size_t NmlDocument::entryCount() const {
    return _impl->entries.size();
}

NmlLocation NmlDocument::entryLocation(size_t i) const {
    NmlLocation l;
    if (i >= _impl->entries.size()) return l;
    const EntryRec &e = _impl->entries[i];
    l.volume = _impl->text(e.volume);
    l.volumeId = _impl->text(e.volumeId);
    l.dir = _impl->text(e.dir);
    l.file = _impl->text(e.file);
    return l;
}

std::string NmlDocument::entryTitle(size_t i) const {
    return i < _impl->entries.size() ? _impl->text(_impl->entries[i].title) : std::string();
}

std::string NmlDocument::entryArtist(size_t i) const {
    return i < _impl->entries.size() ? _impl->text(_impl->entries[i].artist) : std::string();
}

bool NmlDocument::entryAnalysed(size_t i) const {
    return i < _impl->entries.size() && _impl->entries[i].analysed;
}

int NmlDocument::findEntry(const std::string &key) const {
    const auto &index = _impl->entryIndex;
    uint64_t h = hashKey(key);
    auto it = std::lower_bound(index.begin(), index.end(), std::make_pair(h, (uint32_t)0));
    std::string found;
    for (; it != index.end() && it->first == h; ++it) {
        _impl->entryKey(_impl->entries[it->second], found);
        if (found == key) return (int)it->second;
    }
    return -1;
}

bool applyEdit(const NmlDocument &doc, const NmlEdit &edit, std::string &out, std::string &err) {
    return Editor(doc, edit).run(out, err);
}

bool verifyEdit(const NmlDocument &before, const NmlEdit &edit,
                const std::shared_ptr<const NmlBytes> &after, const XmlCheck &accepts, std::string &err) {
    if (!accepts) {
        err = "there is no second parser to check the changed file with";
        return false;
    }
    std::string why;
    std::unique_ptr<NmlDocument> doc = NmlDocument::parse(after, why);
    if (!doc) {
        err = "the changed file cannot be read: " + why;
        return false;
    }
    if (!Verifier(before, edit, *doc).run(err)) return false;
    return isValidXML(doc->impl(), accepts, err);
}

std::string newPlaylistUUID() {
    return hexLower(Uuid::random().bytes);
}

JL_COMPONENT_END
