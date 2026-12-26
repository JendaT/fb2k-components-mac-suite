//
//  SyncMap.h
//
//  The playlist sync map: which local playlist each TIDAL playlist is synced
//  with, and what its file holds. Where the file is and when it is written is
//  up to the sync.
//
//  A local playlist is identified by its GUID. The names stay in the file for
//  older builds, for hosts without playlist GUIDs, and because the name sync
//  gave tells a playlist the user has renamed from one that still follows
//  TIDAL.
//
//  Not thread-safe.
//

#pragma once

#include "common/DateTime.h"
#include "common/Json.h"
#include <map>
#include <set>

JL_COMPONENT_BEGIN(tidal)

using TextMap = std::map<std::string, std::string, std::less<>>;
using TextSet = std::set<std::string, std::less<>>;

/// The text for `key`, or nullptr.
const std::string *lookUp(const TextMap &map, std::string_view key);

/// What the sync map says about names and GUIDs.
struct SyncEntries {
    /// Playlist UUID (or favorites key) -> the name sync last gave the local
    /// playlist. A rename by the user doesn't change it.
    TextMap uuidToName;
    /// The other direction; of two UUIDs with one name, the last one recorded.
    TextMap nameToUuid;
    /// Playlist UUID -> GUID of the local playlist. No entry until the playlist
    /// has been matched by name once; no two UUIDs have the same GUID.
    TextMap uuidToGuid;

    /// UUID -> given name for every entry of the map. Usually uuidToName; a UUID
    /// that only nameToUuid knows counts when exactly one name leads to it.
    TextMap names() const;
};

/// The GUID text used in the map (upper case, no braces); missing when `value`
/// is not a GUID or is the null GUID.
std::optional<std::string> playlistGuid(std::string_view value);

class SyncMap {
public:
    const SyncEntries &entries() const { return entries_; }

    /// GUIDs of playlists that were synced, lost their TIDAL playlist and stayed.
    /// Push doesn't create them on TIDAL again. Linking one ends that.
    const TextSet &keptGuids() const { return kept_; }

    /// The TIDAL account the entries belong to; missing in files from before it
    /// was recorded. Never log it.
    const std::optional<std::string> &userId() const { return userId_; }

    /// Records the account when none is recorded yet.
    void takeUserId(std::string_view userId);

    /// The file could not be read and the entries are lost. A Push would create
    /// every playlist again on TIDAL, so it waits for a Pull to link them.
    bool needsPull = false;

    /// Why a sync with this account must not run, as a message for the user;
    /// missing when it may. `userId` is empty when nobody is signed in.
    std::optional<std::string> refusal(std::string_view userId, bool push) const;

    /// Records a playlist sync has created, renamed or linked. Another UUID that
    /// had the same playlist loses its entry: a playlist is synced with one TIDAL
    /// playlist. No `guid` on a host without playlist GUIDs.
    void setName(const std::string &name, const std::optional<std::string> &guid, const std::string &uuid);

    /// Adds GUIDs found by name (see SyncPlanner.h). An entry that has one keeps
    /// it. A UUID without an entry gets one with its name in `names`. Returns
    /// whether anything was added.
    bool adoptGuids(const TextMap &guidByUuid, const TextMap &names);

    void remove(const std::string &uuid);

    /// Removes the entry and keeps its playlist's GUID among keptGuids.
    void unlink(const std::string &uuid);

    /// What the file holds. Older builds read the two name dictionaries and
    /// ignore the GUIDs; they refuse a file with anything but text in it.
    Json stored() const;

    /// Missing when `stored` is no sync map. Values of the wrong kind, GUIDs of
    /// unknown UUIDs and a GUID claimed by two UUIDs are left out; such an entry
    /// goes by name again.
    static std::optional<SyncMap> fromStored(const Json &stored);

    /// The empty map for a file that can't be read. With `keepsFile` the file
    /// could not be moved aside either: the map must never be written over it.
    static SyncMap ofUnreadableFile(bool keepsFile);
    bool keepsFile() const { return keepsFile_; }

private:
    SyncEntries entries_;
    TextSet kept_;
    std::optional<std::string> userId_;
    bool keepsFile_ = false;
};

/// The name an unreadable file is moved to: "<name>.unreadable-<date>", in
/// local time.
std::string unreadableFileName(std::string_view fileName, const CivilTime &now);

/// For the log. `reason` is empty for a file that is no sync map; `moveError`
/// is missing when the file is now called `movedTo`.
std::string unreadableFileMessage(std::string_view fileName, std::string_view reason, std::string_view movedTo,
                                  const std::optional<std::string> &moveError);

/// Why a map that keepsFile() isn't written.
inline constexpr std::string_view kSyncMapNotWritten = "the unreadable file could not be moved aside";

JL_COMPONENT_END
