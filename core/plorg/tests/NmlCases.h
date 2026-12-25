//
//  NmlCases.h
//
//  What tests/fixtures/nml.txt was recorded from: seeded random collections with an edit each, and damaged ones.
//  The file that includes this one says first where NmlDocument and the others are, by a using directive.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <random>
#include <string>
#include <vector>

namespace nml_cases {

const uint32_t kEdits = 1000;
const uint32_t kDamagedGroups = 16, kDamagedPerGroup = 1000;

class Random {
public:
    explicit Random(uint32_t seed) : engine_(seed) {}
    size_t below(size_t n) { return static_cast<size_t>(engine_() % static_cast<uint32_t>(n)); }
    bool oneIn(size_t n) { return below(n) == 0; }

private:
    std::mt19937 engine_;
};

// As it stands in the file.
inline std::string rawText(Random &r) {
    static const char *const kParts[] = {
        "a", "B", "Track", " ", "01", "-", "[x]", "(y)", "'", ">", "&amp;", "&lt;", "&quot;", "&#xA;", "&#x159;", "&#237;",
        "\xC5\x99", "e\xCC\x81", "\xE3\x81\x82", "\xF0\x9F\x8E\xB5", ".", "/", "&apos;", "&#x9;",
    };
    std::string out;
    const size_t parts = 1 + r.below(4);
    for (size_t i = 0; i < parts; i++) out += kParts[r.below(sizeof(kParts) / sizeof(kParts[0]))];
    return out;
}

// As an edit gives it, now and then impossible.
inline std::string plainText(Random &r) {
    static const char *const kParts[] = {
        "a", "B", "New", " ", "02", "<", ">", "&", "\"", "'", "\n", "\r", "\t", "\xC5\x99", "e\xCC\x81", "\xF0\x9F\x8E\xB5", ".", "/", "&amp;",
    };
    std::string out;
    const size_t parts = 1 + r.below(4);
    for (size_t i = 0; i < parts; i++) out += kParts[r.below(sizeof(kParts) / sizeof(kParts[0]))];
    if (r.oneIn(150)) out += '\x01';
    if (r.oneIn(150)) out += '\xFF';
    if (r.oneIn(150)) out += "\xEF\xBF\xBF";
    return out;
}

inline std::string hexId(uint32_t n) {
    std::string out(32, '0');
    for (size_t i = 0; n > 0; i++, n /= 16) out[31 - i] = "0123456789abcdef"[n % 16];
    return out;
}

struct Document {
    std::string xml;
    std::vector<std::string> keys;  // as they stand in the file
    uint32_t lists = 0;
};

inline std::string nodeXml(Random &r, Document &d, size_t depth) {
    std::string name = "$ROOT";
    if (depth > 0) {
        name = rawText(r);
        name += std::to_string(r.below(1000));
    }
    if (depth == 0 || (depth < 4 && r.oneIn(3))) {
        const size_t count = r.below(5);
        std::string children;
        for (size_t i = 0; i < count; i++) children += nodeXml(r, d, depth + 1);
        return "<NODE TYPE=\"FOLDER\" NAME=\"" + name + "\"><SUBNODES COUNT=\"" + std::to_string(count) + "\">" + children +
               "</SUBNODES>\n</NODE>\n";
    }
    if (r.oneIn(12)) return "<NODE TYPE=\"SMARTLIST\" NAME=\"" + name + "\"><SMARTLIST X=\"1\"></SMARTLIST>\n</NODE>\n";
    const size_t count = d.keys.empty() ? 0 : r.below(6);
    std::string entries;
    for (size_t i = 0; i < count; i++) {
        entries += "<ENTRY><PRIMARYKEY TYPE=\"TRACK\" KEY=\"" + d.keys[r.below(d.keys.size())] + "\"></PRIMARYKEY>\n</ENTRY>\n";
    }
    d.lists++;
    const std::string id = hexId(d.lists);
    const std::string type = r.oneIn(15) ? "OTHER" : "LIST";
    return "<NODE TYPE=\"PLAYLIST\" NAME=\"" + name + "\"><PLAYLIST ENTRIES=\"" + std::to_string(count) + "\" TYPE=\"" + type +
           "\" UUID=\"" + id + "\">" + entries + "</PLAYLIST>\n</NODE>\n";
}

inline Document document(Random &r) {
    Document d;
    const size_t tracks = r.below(9);
    std::string entries;
    for (size_t i = 0; i < tracks; i++) {
        const std::string volume = r.oneIn(3) ? "boot" : "Disk";
        const std::string dir = r.oneIn(4) ? "/:" : "/:" + rawText(r) + "/:";
        const std::string file = std::to_string(i) + rawText(r) + ".flac";
        d.keys.push_back(volume + dir + file);
        const std::string title = rawText(r);
        entries += "<ENTRY TITLE=\"" + title + "\"";
        if (!r.oneIn(3)) entries += " ARTIST=\"" + rawText(r) + "\"";
        entries += "><LOCATION DIR=\"" + dir + "\" FILE=\"" + file + "\" VOLUME=\"" + volume + "\" VOLUMEID=\"" + volume + "\"></LOCATION>\n";
        if (r.oneIn(2)) entries += "<TEMPO BPM=\"120.000000\"></TEMPO>\n";
        entries += "</ENTRY>\n";
    }
    const std::string collection = "<COLLECTION ENTRIES=\"" + std::to_string(tracks) + "\">" + entries + "</COLLECTION>\n";
    const std::string playlists = "<PLAYLISTS>" + nodeXml(r, d, 0) + "</PLAYLISTS>\n";
    d.xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n<NML VERSION=\"20\"><HEAD COMPANY=\"x\"></HEAD>\n";
    d.xml += r.oneIn(6) ? playlists + collection : collection + "<SETS ENTRIES=\"0\"></SETS>\n" + playlists;
    d.xml += "</NML>\n";
    return d;
}

template <typename Edit, typename Entry, typename Node, typename Doc>
Edit edit(Random &r, const Doc &doc) {
    Edit out;
    std::vector<std::string> keys;
    for (size_t i = 0; i < doc.entryCount(); i++) keys.push_back(doc.entryLocation(i).key());

    const size_t entries = r.below(4);
    for (size_t i = 0; i < entries; i++) {
        Entry e;
        e.loc.volume = r.oneIn(100) ? "" : "Disk";
        if (r.oneIn(4)) e.loc.volumeId = "id" + plainText(r);
        e.loc.dir = r.oneIn(100) ? "/x" : r.oneIn(3) ? "/:" : "/:" + plainText(r) + "/:";
        if (!r.oneIn(100)) e.loc.file = "n" + std::to_string(i);
        e.loc.file += plainText(r) + ".mp3";
        if (!r.oneIn(4)) e.title = plainText(r);
        if (!r.oneIn(4)) e.artist = plainText(r);
        if (!r.oneIn(4)) e.album = plainText(r);
        static const char *const kDates[] = {"", "2026/12/10", "2026/1/2", "0001/01/01", "2026/12/31"};
        static const char *const kBadDates[] = {"2026/12/32", "0/1/1", "20261/1/1", "2026//1", "2026/001/1", "/1/1", "2026/0/1", "2026/12/"};
        e.importDate = r.oneIn(60) ? kBadDates[r.below(8)] : kDates[r.below(5)];
        if (!r.oneIn(3)) e.sizeKB = r.below(100000);
        keys.push_back(e.loc.key());
        out.newEntries.push_back(e);
    }

    std::vector<size_t> folders;
    std::vector<std::string> lists;
    for (size_t i = 0; i < doc.nodes().size(); i++) {
        std::string why;
        if (doc.nodes()[i].folder) folders.push_back(i);
        else if (doc.playlistEditable(static_cast<int>(i), why) || r.oneIn(100)) lists.push_back(doc.nodes()[i].uuid);
    }
    const size_t nodes = r.below(5);
    std::vector<std::string> made;
    for (size_t i = 0; i < nodes; i++) {
        Node n;
        n.folder = r.oneIn(2);
        n.tempId = r.oneIn(80) ? "t0" : "t" + std::to_string(i);
        n.name = r.oneIn(100) ? "a\\b" : plainText(r) + std::to_string(i);
        if (!made.empty() && r.oneIn(2)) n.parentTempId = made[r.below(made.size())];
        else n.parent = static_cast<int>(r.oneIn(80) ? r.below(99) : folders[r.below(folders.size())]);
        if (n.folder) {
            made.push_back(n.tempId);
        } else {
            n.uuid = hexId(static_cast<uint32_t>(0xA000 + i));
            lists.push_back(n.uuid);
        }
        out.newNodes.push_back(n);
    }

    for (const std::string &uuid : lists) {
        if (r.oneIn(2)) continue;
        std::vector<std::string> list;
        const size_t count = keys.empty() ? 0 : r.below(6);
        for (size_t i = 0; i < count; i++) list.push_back(r.oneIn(200) ? "Disk/:none" : keys[r.below(keys.size())]);
        out.playlistKeys[uuid] = list;
    }
    return out;
}

inline std::string damaged(Random &r, std::string xml) {
    static const std::string alphabet = "<>/=\"&;#x0 \n!?-ENTRYNODE\xC5\x99";
    const size_t changes = 1 + r.below(3);
    for (size_t c = 0; c < changes; c++) {
        const size_t at = r.below(xml.size());
        const size_t kind = r.below(5);
        if (kind == 0) {
            xml[at] = alphabet[r.below(alphabet.size())];
        } else if (kind == 1) {
            xml.erase(at, 1 + r.below(40));
        } else if (kind == 2) {
            const size_t from = r.below(xml.size());
            const std::string piece = xml.substr(from, r.below(60));
            xml.insert(at, piece);
        } else if (kind == 3) {
            xml[at] = static_cast<char>(static_cast<unsigned char>(r.below(256)));
        } else {
            xml[at] = static_cast<char>('0' + static_cast<int>(r.below(10)));
        }
        if (xml.empty()) xml = "<";
    }
    return xml;
}

// Everything a reader sees of it, as text.
template <typename Doc>
std::string shown(const Doc &doc) {
    std::string out;
    auto add = [&](const std::string &s) { out += s + '\n'; };
    for (size_t i = 0; i < doc.nodes().size(); i++) {
        const auto &n = doc.nodes()[i];
        std::string why;
        const bool editable = doc.playlistEditable(static_cast<int>(i), why);
        add(std::to_string(n.parent) + (n.folder ? " folder " : " list ") + n.name + " " + n.uuid + " " + std::to_string(n.entryCount) +
            " " + std::to_string(n.children.size()) + (editable ? " editable" : " " + why));
        for (const std::string &key : doc.playlistKeys(static_cast<int>(i))) add(key + " " + std::to_string(doc.findEntry(key)));
    }
    for (size_t i = 0; i < doc.entryCount(); i++) {
        const auto l = doc.entryLocation(i);
        add(l.key() + " " + l.volumeId + " " + doc.entryArtist(i) + " - " + doc.entryTitle(i) + (doc.entryAnalysed(i) ? " analysed" : ""));
    }
    return out;
}

} // namespace nml_cases
