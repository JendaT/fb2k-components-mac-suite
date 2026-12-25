//
//  TraktorNml.h
//  foo_plorg
//
//  Reads and edits Traktor's collection.nml.
//
//  The file is large (170 MB and more), so a parsed document keeps the bytes
//  plus offsets into them and decodes strings on demand. Parsing is strict: a
//  construct Traktor is not known to write fails the parse. Edits are splices:
//  every byte that is not part of the edit stays as Traktor wrote it.
//

#pragma once

#include "common/Files.h"
#include "plorg/NmlLocation.h"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// The whole file in memory. Immutable, so it can be shared between threads.
class NmlBytes {
public:
    // Fails when the file changes while it is read: Traktor may save it at any
    // time.
    static std::shared_ptr<const NmlBytes> read(Files &files, const std::string &path, std::string &err);
    static std::shared_ptr<const NmlBytes> fromString(std::string text);

    NmlBytes(const NmlBytes &) = delete;
    NmlBytes &operator=(const NmlBytes &) = delete;

    const char *data() const { return _data; }
    size_t size() const { return _size; }

private:
    explicit NmlBytes(std::string text);
    explicit NmlBytes(Bytes file);

    // One of the two: a copy into a common type would need the memory twice.
    std::string _text;
    Bytes _file;
    const char *_data;
    size_t _size;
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

// Whether a parser that is not ours takes this text for well-formed XML.
using XmlCheck = std::function<bool(std::string_view xml)>;

// Proves that `after` is `before` plus exactly this edit: parses `after` again,
// compares it with `before` and gives it to the second parser. Without one it
// fails.
bool verifyEdit(const NmlDocument &before, const NmlEdit &edit,
                const std::shared_ptr<const NmlBytes> &after, const XmlCheck &accepts, std::string &err);

std::string newPlaylistUUID();  // 32 lowercase hex digits

JL_COMPONENT_END
