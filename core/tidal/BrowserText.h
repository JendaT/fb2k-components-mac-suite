//
//  BrowserText.h
//
//  What the browser panel shows: its fixed texts and measures, the columns of
//  each list, cells, the context menu and the lines of its status bar
//

#pragma once

#include "common/Input.h"
#include "tidal/BrowserState.h"
#include "tidal/Models.h"
#include "tidal/Session.h"
#include <array>
#include <span>

JL_COMPONENT_BEGIN(tidal)

namespace browser {

inline constexpr char kSearchPlaceholder[] = "Search Tidal...";
inline constexpr std::array kPanelModes{"Search", "Library"};               // by PanelMode
inline constexpr std::array kSearchTypes{"Tracks", "Albums", "Artists"};    // by SearchType
inline constexpr std::array kSections{"Favorites", "Albums", "Playlists"};  // by LibrarySection
inline constexpr char kPull[] = "Pull", kPush[] = "Push";
inline constexpr char kPullTip[] = "Pull playlists from TIDAL to foobar2000";
inline constexpr char kPushTip[] = "Push playlists from foobar2000 to TIDAL";
inline constexpr char kBack[] = "Back";
inline constexpr char kBackTo[] = "Back to ";
inline constexpr char kTrailSeparator[] = "\xE2\x80\xBA";  // ›
inline constexpr char kNoPicture[] = "No artwork";
inline constexpr char kSignedOut[] = "Not signed in - configure in Preferences";

// MARK: Measures, in points or units of 1/96 inch. From the top: the panel
// modes; the search field and the kinds of search, or the library's sections
// with Pull and Push in the search field's place; the trail; the list; the
// status line. The trail keeps its place while it is hidden, and so do the
// kinds of search.

inline constexpr double kWidth = 400, kHeight = 300;  // to begin with
inline constexpr double kMargin = 8;
inline constexpr double kControlGap = 6;  // between the rows of controls
inline constexpr double kListGap = 4;     // above the trail, the list and the status line, and below that
inline constexpr double kControlHeight = 20;
inline constexpr double kSearchFieldHeight = 24;
inline constexpr double kSpinnerSize = 16;
inline constexpr double kSyncButtonGap = 4;
inline constexpr double kBackButtonSize = 18;
inline constexpr double kBackGap = 6, kTrailGap = 4;
inline constexpr double kStatusHeight = 16;
inline constexpr double kRowHeight = 44, kCellGapX = 4, kCellGapY = 2;
inline constexpr double kPictureSize = 36, kPictureRadius = 4;
inline constexpr int kPicturePixels = 80;  // asked of TIDAL
inline constexpr double kCellPadding = 4;

/// The column with the picture; browserCell has none for it.
inline constexpr char kPictureColumn[] = "art";

}

// MARK: Lists

enum class BrowserList { Tracks, AlbumTracks, Albums, Artists, Playlists };

enum class BrowserField { Picture, TrackNumber, Title, Artist, Quality, Duration, Year, TrackCount };

struct BrowserColumn {
    BrowserField field;
    const char *id;
    const char *title;
    double width, minWidth;
    double maxWidth = 0;  // 0: none
};
std::span<const BrowserColumn> browserColumns(BrowserList list);

struct BrowserCell {
    enum class Font { Row, Digits, Small };  // the list's own, with digits of one width, the status line's
    enum class Tone { Primary, Secondary, HiRes, Lossless };  // orange and green
    std::string words;
    Font font = Font::Row;
    Tone tone = Tone::Secondary;
};
/// Not for the picture, whose id is coverId or pictureId.
BrowserCell browserCell(const Track &track, BrowserField field);
BrowserCell browserCell(const Album &album, BrowserField field);
BrowserCell browserCell(const Artist &artist, BrowserField field);
BrowserCell browserCell(const Playlist &playlist, BrowserField field);

// MARK: Menu

enum class BrowserCommand : int {
    Play = 1,
    Add,
    AddHiResLossless,
    AddLossless,
    AddHigh,
    AddLow,
    Queue,
    ImportAsPlaylist,
    GoToAlbum,
    AddFavorite,
    RemoveFavorite,
    CopyUrl,
    CopyShareLink,
};
/// `list` is empty when there is no row to act on. The ids are BrowserCommand's.
std::vector<MenuItem> browserMenu(std::optional<BrowserList> list, bool canGoToAlbum);
/// Of the commands that add with a quality of their own.
std::optional<Quality> pinnedQuality(BrowserCommand command);

// MARK: Status line

/// "5 favorite tracks (scroll for more)".
std::string countText(std::size_t count, std::string_view noun, bool hasMore = false);
/// "5 tracks", "1 track".
std::string plural(std::size_t count, std::string_view noun);
/// Who is signed in, as `display` (a SignInDisplay) wants it.
std::string signedInText(int display, const Session *session);

JL_COMPONENT_END
