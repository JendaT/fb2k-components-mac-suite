//
//  GroupPresets.h
//  foo_simplaylist_mac
//
//  Group presets: the model, its JSON (the config key group_presets), and what a launch reads and saves of it.
//
//  Fields that this build doesn't know survive a save, at the root, in a preset, its header, its group column and its
//  subgroups. A stored document that can't be read in full goes to group_presets.corrupt before anything replaces it.
//
//  Unit tested in tests/GroupPresetsTests.cpp, tests/PresetStoreTests.cpp and the component's Tests/GroupPresetTests.mm.
//

#pragma once

#include "ConfigIO.h"
#include "common/Json.h"

#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace presets {

// What ticking "Use different pattern for the group" fills in for a preset that has none (P9-6). The field's placeholder,
// PrefsText.h's kGroupPatternPlaceholder, is the same text.
inline constexpr const char *kDefaultGroupingPattern = "['['%date%']' ][%album%]";

// The built-in preset that shows the album artist and keeps an album whose tracks credit different artists in one group
// (D356, P11-2), defined in ConfigDefaults.h's default presets: header [%album artist% - ][%album%], which falls back to
// each track's artist, and the group pattern kAlbumFolderGroupingPattern, so where groups start goes by the
// album and its album artist tag or folder rather than by the header's text. Group column and disc subgroup as
// "Artist - album / cover". New installs have it in the default presets; a stored list gets it once
// (Store::addAlbumArtistPresetOnce).
inline constexpr const char *kAlbumArtistName = "Album artist - album / cover";
// "[%album%]|$if2($meta(album artist),$directory_path(%path%))" (D359, D368): the album and its album artist tag, or
// the folder a track sits in when it has none. $meta(album artist) reads the ALBUM ARTIST field with no fallback to the
// artist (the probe's p9t-gp run found it empty with no such tag and set from a cue sheet's disc PERFORMER), the field
// the header's %album artist% reads first, so key and header agree on it. With the tag, an album stays one group across
// folders of its own (CD1, CD2). Without it, the tracks of one album in one folder give one text whatever their artist
// credits, so they form one group; two albums of one title in two folders give two. A track with no album tag gives
// "|" and its tag or folder. Trade-offs: an album without the tag whose discs sit in folders of their own shows a group
// per folder; two albums of one title with one album artist, side by side, merge. Unverified: whether foobar2000 on the
// Mac reads a file's ALBUMARTIST tag as ALBUM ARTIST; a field it kept under the name ALBUMARTIST isn't read here, so
// such an album groups by folder. Holds no field PatternWarnings.h notes, so Preferences shows no note under it.
inline constexpr const char *kAlbumFolderGroupingPattern = "[%album%]|$if2($meta(album artist),$directory_path(%path%))";

// What a part of a group shows: its text, or a picture.
enum class Display { Text, Front, Back, Disc, Artist };
Display displayFromText(std::string_view text);  // without regard to case; Text for anything else
const char *displayText(Display display);

struct Subgroup {
    std::string pattern;
    Display display = Display::Text;
    Json stored;  // the entry as it was read, so that its other fields survive a save
};

struct Preset {
    std::string name;
    std::string sortingPattern = "%path_sort%";
    std::string headerPattern;
    Display headerDisplay = Display::Text;
    // With it in effect, where its text changes from one track to the next decides where a group starts, and the header
    // pattern only names the group (P9-D9). Stored with its flag, both only while the pattern isn't empty. A stored
    // pattern with no flag reads as on. Unticking keeps the pattern; clearing it removes both keys at the next save.
    std::string groupingPattern;
    bool groupingPatternEnabled = false;
    std::string columnPattern;
    Display columnDisplay = Display::Front;
    std::vector<Subgroup> subgroups;
    Json stored;

    // The group pattern detection uses (P9-D10): the pattern while it's enabled, isn't empty, the
    // header pattern isn't empty and the two differ. Otherwise empty, and the header decides.
    std::string effectiveGroupingPattern() const;
    // "Use different pattern for the group" (P9-6): ticking a preset with no pattern fills in the default one.
    void tickGroupingPattern(bool ticked);
    // The first subgroup's, which is the only one Preferences shows. Clearing it keeps the subgroup, and those after it.
    std::string subgroupPattern() const;
    void setSubgroupPattern(const std::string &pattern);
};

std::vector<Preset> parse(std::string_view json);
// The active preset as it's stored, whatever its range; 0 if it isn't there or no number.
std::int64_t activeIndex(std::string_view json);
// Whether every preset in it can be read, so re-encoding it would lose nothing. Not so for
// malformed JSON, or for an entry parse would skip.
bool isWhole(std::string_view json);
// Over what's stored: the root's fields this build doesn't know stay, and so does a schema number higher than its own. A
// document that isn't an object has nothing to keep.
std::string write(const std::vector<Preset> &presets, std::int64_t activeIndex, std::string_view storedJson = {});

// What adding a built-in preset once did. Every outcome but Stopped leaves the flag set, so the preset is never added
// again, even after the user removes it from the list.
enum class Addition {
    AlreadyAdded,  // the flag was set: nothing else read, nothing written
    InDefaults,    // no stored list: the default presets the readers fall back to hold it; flag set
    NameTaken,     // a stored preset has its name: the list left as it is; flag set
    Appended,      // appended to the stored list, the active preset as it was; flag set
    Stopped        // a read failed, the stored list can't be read in full, or a write failed. What was written stays; the
                   // next launch goes again (and finds the name if it was saved)
};
struct AdditionIO {
    std::function<bool()> added;
    // A store that can't answer says Unreadable, never Missing.
    std::function<simplaylist_config::ConfigRead(std::string &json)> readStored;
    std::function<bool(const std::vector<Preset> &presets, std::int64_t activeIndex)> save;  // false if nothing was written
    std::function<bool()> markAdded;  // sets the flag; true only once it reads back as set
};
// Adds a preset to the stored list once (D356, P11-2), by a flag in config. The list is saved before the flag is set: a
// failed flag write leaves the next launch to find the name. The active index stays, and one out of range, which the readers
// take as 0, is stored as 0, so the added preset doesn't become the active one.
Addition addOnce(const Preset &preset, const AdditionIO &io);

// The stored list, for one launch.
class Store {
public:
    explicit Store(simplaylist_config::ConfigIO io) : m_io(std::move(io)) {}

    // The stored presets, or the default ones (ConfigDefaults.h).
    std::vector<Preset> load();
    // The same without setting a damaged document aside, so it never writes: for a page over a draft, where a look must
    // not count as a change. The save still sets it aside.
    std::vector<Preset> read() const;
    // The index belongs to the stored list's "active_index" field and nowhere else.
    std::int64_t loadActiveIndex() const;
    // A failed read or a failed copy of a damaged document stops the save, since that is then the only one there is. False
    // if nothing was written.
    bool save(const std::vector<Preset> &presets, std::int64_t activeIndex);
    // At on_init, before a panel or the preferences page reads the list. The console says when it appends.
    Addition addAlbumArtistPresetOnce();

private:
    bool copyAsideIfDamaged(const std::string &stored);

    const simplaylist_config::ConfigIO m_io;
    bool m_checked = false;  // a load looks for damage once a launch, a save each time
};

}  // namespace presets
JL_COMPONENT_END
