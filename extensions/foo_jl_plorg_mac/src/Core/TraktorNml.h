//
//  TraktorNml.h
//  foo_plorg_mac
//
//  Reads and edits Traktor's collection.nml. Foundation + POSIX only (no
//  foobar2000 SDK), so Scripts/run_tests.sh compiles it standalone.
//
//  The file is large (170 MB and more), so a parsed document keeps the bytes
//  plus offsets into them and decodes strings on demand. Parsing is strict: a
//  construct Traktor is not known to write fails the parse. Edits are splices:
//  every byte that is not part of the edit stays as Traktor wrote it.
//

#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace plorg_link {

// The whole file in memory. Immutable, so it can be shared between threads.
class NmlBytes {
public:
    // read(), not mmap: Traktor may replace the file at any time. Fails when
    // the file changes while it is read.
    static std::shared_ptr<const NmlBytes> readFile(const std::string &path, std::string &err);
    static std::shared_ptr<const NmlBytes> fromString(std::string text);

    const char *data() const { return _text.data(); }
    size_t size() const { return _text.size(); }

private:
    explicit NmlBytes(std::string text) : _text(std::move(text)) {}
    std::string _text;
};

// Where Traktor says a file is, XML-decoded but otherwise as stored:
// volume "Disk", dir "/:folder/:sub/:", file "01 Track.flac".
struct NmlLocation {
    std::string volume, volumeId, dir, file;
    std::string key() const { return volume + dir + file; }  // a playlist's PRIMARYKEY
};

struct NmlNode {
    bool folder = false;
    std::string name;
    int parent = -1;
    std::vector<int> children;  // in file order
    std::string uuid;           // playlists only
    size_t entryCount = 0;
};

// Const after parse(), so safe to read from any thread.
class NmlDocument {
public:
    // nullptr with a readable err on anything unexpected; err is "cancelled"
    // when *cancel became true.
    static std::unique_ptr<NmlDocument> parse(std::shared_ptr<const NmlBytes> bytes, std::string &err,
                                              const std::atomic<bool> *cancel = nullptr);
    ~NmlDocument();

    const std::vector<NmlNode> &nodes() const;        // [0] is $ROOT; parents before children
    int findPlaylist(const std::string &uuid) const;  // node index or -1
    std::vector<std::string> playlistKeys(int node) const;
    // False with the reason for a folder, a smart playlist, or a playlist that
    // holds something a rewrite would lose.
    bool playlistEditable(int node, std::string &why) const;

    size_t entryCount() const;
    NmlLocation entryLocation(size_t i) const;
    std::string entryTitle(size_t i) const;
    std::string entryArtist(size_t i) const;
    bool entryAnalysed(size_t i) const;             // has a TEMPO element
    int findEntry(const std::string &key) const;    // entry index or -1

    struct Impl;
    const Impl &impl() const { return *_impl; }  // for applyEdit and verifyEdit

private:
    NmlDocument();
    std::unique_ptr<Impl> _impl;
};

struct NmlNewEntry {
    NmlLocation loc;  // volumeId "" = same as volume
    std::string title, artist, album, importDate /* 2026/12/10 */;
    uint64_t sizeKB = 0;
};

// parent: index of an existing folder, or -1 with parentTempId naming another
// new folder. uuid: newPlaylistUUID() for a playlist, "" for a folder.
struct NmlNewNode {
    std::string tempId;
    bool folder = false;
    int parent = -1;
    std::string parentTempId, name, uuid;
};

struct NmlEdit {
    std::vector<NmlNewEntry> newEntries;
    std::vector<NmlNewNode> newNodes;
    std::map<std::string, std::vector<std::string>> playlistKeys;  // uuid -> full new key list
};

// out = the document's bytes with the edit spliced in. Refuses an edit that
// makes no sense (unknown folder or playlist, key without an entry, ...).
bool applyEdit(const NmlDocument &doc, const NmlEdit &edit, std::string &out, std::string &err);

// Proves that `after` is `before` plus exactly this edit: parses `after` again,
// compares it with `before` and runs NSXMLParser over it.
bool verifyEdit(const NmlDocument &before, const NmlEdit &edit,
                const std::shared_ptr<const NmlBytes> &after, std::string &err);

std::string newPlaylistUUID();  // 32 lowercase hex digits

} // namespace plorg_link
