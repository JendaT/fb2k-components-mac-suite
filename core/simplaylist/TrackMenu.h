#pragma once
#include "common/Input.h"
#include "simplaylist/BrowserLinks.h"
#include "simplaylist/PanelCommands.h"
JL_COMPONENT_BEGIN(simplaylist)

// The track context menu: SimPlaylist's own items and their order, around the host's commands. The Sort submenu runs
// through the panel's own commands, as the host reports its Sort commands disabled outside its own playlist view.

// An item of the Go to submenu (S48): a year, a BPM or one genre.
struct GoToTag { std::string title; BrowserLinks::LinkKind kind = BrowserLinks::LinkKind::None; std::string value; };   // value: the genre as the tag has it, "" for the others
// An item that goes to the clicked track's own source (S50).
struct SourceMenuItem { std::string title, provider; SourceRelations::Relation relation = SourceRelations::Relation::Radio; bool enabled = true; };   // provider: its GUID text

struct TrackMenuFacts {
    std::size_t tracks = 0;                                        // how many the menu is for
    std::optional<std::string> album, artist;                      // the titles of Go to Album and Go to Artist (K6), none leaves the item out
    std::vector<SourceMenuItem> sources;
    std::vector<GoToTag> tags;                                     // the year and the BPM, then the genres
    bool showInBrowser = false;                                    // W16: Browsing is on and this panel isn't the Browser
    bool remove = true;                                            // not in the Browser, which gives up no track (S43, K1)
    std::vector<std::string> reloads;                              // a row each (ReloadRows)
    SortMenuState sort = SortMenuState::Enabled;
    std::optional<std::vector<MenuItem>> styles;                   // the Display Style submenu's
    std::optional<std::vector<MenuItem>> notes;                    // the Add Note submenu's (NoteMenu.h)
};

enum class TrackCommand : int {
    None, GoToAlbum, GoToArtist, GoToMenu, ShowInBrowser, ReloadInfo, Remove, SortMenu, StyleMenu,
    HostCommands,                                                  // not an item: where the host's commands and the decorators' actions go
    FocusPlayingNow,                                               // whether it's enabled is asked once the host's commands are in
    NoteMenu, NoteAboveTrack, NoteAboveAlbum, NoteAtEnd, NoteOverTrack,
};
// The ids of the other items. The Display Style submenu's own (StyleMenu.h) start above them, and a host's commands have
// to start at kTrackMenuIdEnd.
inline constexpr int kSortEntryId = 0x40, kSelectionSortEntryId = 0x60;   // and the entry's index
inline constexpr int kDecoratorActionId = 0x800;                          // and the index in what the decorators offer, up to the next
inline constexpr int kSourceItemId = 0x1000, kGoToTagId = 0x2000;         // and the index in the facts
inline constexpr int kTrackMenuIdEnd = 0x7000;                            // items beyond it are left out

std::vector<MenuItem> trackMenu(const TrackMenuFacts& facts);

// ---- Sort

enum class SortAction : int { Prompt = 1, Randomize, Reverse, Pattern };
struct SortEntry { const char* title; SortAction action; const char* pattern; };   // pattern: null but for Pattern
std::span<const SortEntry> sortEntries();
// What an item sorts, by its id: nothing for the others. selectionOnly is what the menu said when it was built.
struct SortChoice { const SortEntry* entry; bool selectionOnly; };
std::optional<SortChoice> sortChoice(int id);

// "Sort by..." asks for a title formatting pattern and shows the last one.
inline constexpr const char* kSortPromptTitle = "Sort by";
inline constexpr const char* kSortPromptText = "Title formatting pattern, for example %album artist% - %date% - %album%";
inline constexpr const char* kSortPromptButton = "Sort";
inline constexpr const char* kSortPromptCancel = "Cancel";
inline constexpr const char* kSortPromptFirst = "%artist%";        // with no last one

// ---- Reload Info

// The reloads under way, a row each in the menu until the next one built after their end. Main thread only.
class ReloadRows {
public:
    std::uint64_t begin(std::size_t tracks);
    void end(std::uint64_t id);
    std::vector<std::string> titles();                             // drops those that have ended
private:
    struct Row { std::uint64_t id; std::size_t tracks; bool ended; };
    std::vector<Row> rows_;
    std::uint64_t next_ = 1;
};
JL_COMPONENT_END
