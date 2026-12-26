//
//  PrefsText.h
//  foo_simplaylist_mac
//
//  The words of the Preferences pages in cards (p9-design P9-3, as written for P9-4 and P9-6 in its section 3, with
//  correction N12 to the Pattern syntax text): card titles, subsections, headings, checkbox titles, placeholders, hints,
//  pop-up items, button titles, the (?) topics and texts, and the group pattern's warning. "Today's" texts (the Keep
//  playing popover and note, the library sort note, the drag-to-Finder warning, the cover cache and album spacing
//  tooltips) are the pre-P9 page's, character for character. The Layout Lines note is the fixed one: the panel always
//  shows the chosen playlist, whichever is active (before P9 it read the other way round).
//
//  Card titles are written as words; UI/SimPlaylistPrefsCards.mm shows them in capitals. Header display's items are
//  Core/DisplayStyleOptions.h's List titles, and the Display Style card's items that file's prefs* titles, so they
//  aren't here. The Try JL Shell card's texts (P9-10, N8, N17) are here too; the ones that hold a value carry a
//  placeholder in braces, {version}, {date}, {reason}, {saved}, {layout} or {state}, which Core/ShellTrialCard.h fills in.
//  The profile folder's path is filled in at run time and shown only in the app, never written here (N8).
//
//  kPrefsTexts lists every text once, for the tests; kPrefsItemLists every pop-up's items.
//
//  The (?) texts are written in Core/HelpMarkup.h's markup (P11-1): headings, `code`, steps, a link. Keep playback's and
//  Try JL Shell's hold none, so the first is still the pre-P9 text character for character.
//
//  Pure C++: no SDK, no Foundation. Tested by tests/PrefsTextsTests.cpp. UTF-8: "…", "›", "⌥" and "•" are typographic
//  characters, not emoji, and so is "·". The one emoji is the warning sign (U+26A0 U+FE0F, then a space) that opens the
//  "right fix" paragraph of the group pattern's (?) text, at the user's request (D339). It is written as escapes, so this
//  source holds no emoji glyph.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <iterator>

JL_COMPONENT_BEGIN(simplaylist)
namespace prefs_text {

// The page titles (JLCreatePreferencesTitle)
inline constexpr const char *kPageTitle = "SimPlaylist";
inline constexpr const char *kBehaviorPageTitle = "Behavior";  // the first of its siblings by name, as below
inline constexpr const char *kCustomColumnsPageTitle = "Custom Columns";
inline constexpr const char *kColumnsPageTitle = "Columns";  // right before it: foobar2000 sorts sibling pages by name

// Card titles
inline constexpr const char *kGroupingCard = "Grouping";
inline constexpr const char *kAlbumArtCard = "Album Art";
inline constexpr const char *kDisplayStyleCard = "Display Style";
inline constexpr const char *kTrackLinesCard = "Track Lines";
inline constexpr const char *kBehaviorCard = "Behavior";
inline constexpr const char *kLayoutLinesCard = "Layout Lines";
inline constexpr const char *kCustomColumnsCard = "Custom Columns";
inline constexpr const char *kListColumnsCard = "List Columns";
inline constexpr const char *kRowsColumnsCard = "Rows Columns";
inline constexpr const char *kTryShellCard = "Try JL Shell";
inline constexpr const char *kTryShellBadge = "· Experimental";  // shown after the title, in capitals as the title is

// Subsections
inline constexpr const char *kGroupHeadersSubsection = "Group headers";
inline constexpr const char *kColumnHeaderSubsection = "Column header";
inline constexpr const char *kPanelSubsection = "Panel";  // Display Style's last: Glass background, Album colors, Welcome Sheet...
inline constexpr const char *kPlaybackSubsection = "Playback";
inline constexpr const char *kClicksSubsection = "Clicks";  // S47
inline constexpr const char *kLibrarySubsection = "Library";
inline constexpr const char *kFinderSubsection = "Finder";
inline constexpr const char *kTroubleshootingSubsection = "Troubleshooting";

// Headings, each above its control
inline constexpr const char *kPresetHeading = "Preset";
inline constexpr const char *kHeaderPatternHeading = "Group header pattern";
inline constexpr const char *kSubgroupPatternHeading = "Subgroup pattern";
inline constexpr const char *kHeaderDisplayHeading = "Header display";
inline constexpr const char *kGroupHeaderSpacingHeading = "Group header spacing";
inline constexpr const char *kAlbumSpacingHeading = "Album spacing";
inline constexpr const char *kColumnHeaderSizeHeading = "Size";
inline constexpr const char *kAccentHeading = "Accent";
inline constexpr const char *kAlbumArtSizeHeading = "Size";
inline constexpr const char *kStyleHeading = "Style";
// The kinds' own styles under it (display-profiles design A.5): Core/KindStyle.h's kindTitle words, the same in the
// Display Style menu's first line. Their items are KindStyle.h's kindPopupItemTitle.
inline constexpr const char *kLinkedStyleHeading = "Linked playlists";
inline constexpr const char *kSearchStyleHeading = "Search view";
inline constexpr const char *kRadioStyleHeading = "Radios";
inline constexpr const char *kRowsHeading = "Rows";
inline constexpr const char *kGridHeading = "Grid";
inline constexpr const char *kRowSizeHeading = "Row size";
inline constexpr const char *kQueueColumnHeading = "Queue column";
inline constexpr const char *kLinkClickHeading = "Click on a linked tag";
inline constexpr const char *kOpenFromFinderHeading = "Open from Finder";

// Checkbox titles
inline constexpr const char *kShowFirstSubgroupCheckbox = "Show first subgroup header (e.g., Disc 1)";
inline constexpr const char *kHideSingleSubgroupCheckbox = "Hide subgroups if only one in album";
inline constexpr const char *kGroupPatternCheckbox = "Use different pattern for the group";
inline constexpr const char *kShowGroupDurationCheckbox = "Show album duration in group header";
inline constexpr const char *kGlassBackgroundCheckbox = "Glass background";
inline constexpr const char *kAlbumColorsCheckbox = "Album colors (experimental)";
inline constexpr const char *kNowPlayingShadingCheckbox = "Highlight now playing row";
inline constexpr const char *kDimParenthesesCheckbox = "Dim text in parentheses () and []";
inline constexpr const char *kPreserveQueueCheckbox = "Double-click preserves playback queue";
inline constexpr const char *kKeepPlayingCheckbox = "Keep playback in its playlist";
inline constexpr const char *kSortLibraryCheckbox = "Sort library selection by:";
inline constexpr const char *kDragToFinderMoveCheckbox = "Drag to Finder moves files (hold ⌥ to copy)";
inline constexpr const char *kDebugRenderingCheckbox = "Show debug rendering diagnostics";

// Placeholders. The group pattern's is also what ticking its box fills in when it has none (PR #26's pattern, P9-6).
inline constexpr const char *kHeaderPatternPlaceholder = "[%album artist% - ][%album%]";
inline constexpr const char *kSubgroupPatternPlaceholder = "[Disc %discnumber%]";
inline constexpr const char *kGroupPatternPlaceholder = "['['%date%']' ][%album%]";

// Hints, notes and tooltips
inline constexpr const char *kPreviewPrefix = "Preview: ";
inline constexpr const char *kHeaderDisplayHint = "How List shows a group's header. Rows and Grid draw their own.";
inline constexpr const char *kAlbumSpacingTooltip =
    "Inset keeps album colors continuous with 6 pt above and below each album. Close removes that space.";
// The value right of Album Art's Size heading (a long long), and the cover cache's size in MB (an unsigned long long).
inline constexpr const char *kAlbumArtSizeFormat = "%lld px";
inline constexpr const char *kCoverCacheFormat = "Cover cache: %llu MB";
inline constexpr const char *kCoverCacheHint =
    "Covers kept on this disk, so they show without reaching the music volume. They come back as they're "
    "shown. If you clear this while the volume is away, covers stay on placeholders until it's back.";
inline constexpr const char *kDisplayStyleHint =
    "Settings the chosen style doesn't use are dimmed. A panel whose layout line sets jl_style keeps its own style.";
inline constexpr const char *kKindStyleHint = "Linked playlists are the ones Playlist Organizer links to Traktor or TIDAL. "
    "Radios are a TIDAL track's, in the Browser or saved.";
inline constexpr const char *kGlassBackgroundHint = "Adds translucency and soft highlights to the column header, selections and covers.";
inline constexpr const char *kAlbumColorsHint =
    "Tints each album with a color from its cover. Needs album art shown. Turning it on reloads the covers once.";
inline constexpr const char *kKeepPlayingNote =
    "Prevents library browsing (ReFacets) from changing which playlist continues playing when the current track ends";
inline constexpr const char *kLinkClickHint =
    "⌥-click does the other. Editing needs the track to be the only one selected. Links work with Browsing on and a "
    "Search panel in the layout.";
inline constexpr const char *kLibrarySortNote =
    "Re-sorts the ReFacets selection each time it changes, so the order survives switching artists";
inline constexpr const char *kDragToFinderMoveWarning =
    "Warning: moves files from their original location when dragging out of foobar2000";
inline constexpr const char *kLayoutLinesNote =
    "A panel with this line always shows the playlist chosen here, whichever playlist is active.";
inline constexpr const char *kCustomColumnsHint =
    "Columns added here appear in the column header's right-click menu, under Custom.";
// The Columns page (K3)
inline constexpr const char *kColumnsPageCustomHint =
    "Columns added here appear in both lists below, and under Custom in the column header's right-click menu.";
inline constexpr const char *kListColumnsHint = "Drag to reorder. Widths are set in the column header of a panel.";
inline constexpr const char *kRowsColumnsHint =
    "Drag to reorder. A narrow panel shows fewer, keeping the last ones of this list.";
inline constexpr const char *kColumnsUnavailable =
    "These columns can't be read or saved now, so they can't be changed here. The console says why.";
inline constexpr const char *kAlwaysShown = "Always shown";
inline constexpr const char *kAutoWidth = "Auto";
inline constexpr const char *kRowsWidthTooltip = "20 to 400 points. Duration alone is as wide as its text.";
inline constexpr const char *kWidthSpoken = " width";  // after the column's name, for a screen reader
inline constexpr const char *kNewColumnName = "New Column";
inline constexpr const char *kNewColumnPattern = "%field%";

// Button titles
inline constexpr const char *kClearButton = "Clear";
inline constexpr const char *kCopyLineButton = "Copy Line";

// Try JL Shell (P9-10): the card's intro and the hint under the install gate (P14: the gate installs JL Shell with Album
// Art and Playback Controls).
inline constexpr const char *kTryShellIntro =
    "JL Shell is a new full-window layout for foobar2000 with SimPlaylist at its centre. It's an early test version and "
    "may change or break.";
inline constexpr const char *kTryShellGateHint =
    "Install downloads the latest JL Shell, Album Art and Playback Controls releases from this project's GitHub page, "
    "skipping any already installed and new enough, checks them and asks once to restart foobar2000; that restart can "
    "also switch to JL Shell. Nothing is downloaded until you click. If it fails, download the files from the releases "
    "page and add them in Preferences › Components.";

// The card's drawing of JL Shell's default layout (P16, Core/ShellPreviewLayout.h): its tooltip and accessibility label,
// the line under the enlarged drawing (the second sentence only while some panel is dashed), and the names drawn in its
// panels. The page titles are JL Shell's own (its UI/JLShellPages.mm).
inline constexpr const char *kShellPreviewTooltip = "JL Shell's default layout. Click to enlarge.";
inline constexpr const char *kShellPreviewCaption = "JL Shell's default layout.";
inline constexpr const char *kShellPreviewDashedNote =
    "Dashed panels belong to components that aren't installed; the shell leaves them out.";
inline constexpr const char *kShellPreviewSidebar = "Playlist Organizer";
inline constexpr const char *kShellPreviewPlaylist = "SimPlaylist";
inline constexpr const char *kShellPreviewNowPlaying = "Album Art on the Now Playing page";
inline constexpr const char *kShellPreviewInspector = "Biography";
inline constexpr const char *kShellPreviewControls = "Playback Controls";
inline constexpr const char *kShellPreviewSeekbar = "Waveform Seekbar";
inline constexpr const char *kShellPreviewPlaylistTab = "Playlist";
inline constexpr const char *kShellPreviewNowPlayingTab = "Now Playing";
inline constexpr const char *kShellPreviewNotInstalled = "(not installed)";

// The switch row, by the trial's mode (Core/ShellTrialCard.h picks them).
inline constexpr const char *kShellReadyVersion =
    "JL Shell {version} is installed. Switching saves your current layout first.";
inline constexpr const char *kShellReady = "JL Shell is installed. Switching saves your current layout first.";
inline constexpr const char *kShellAlready =
    "This window already uses JL Shell. Change it in View › Layout › Edit Layout…";
inline constexpr const char *kShellInShellSince = "Using JL Shell since {date}. Your previous layout is saved.";
inline constexpr const char *kShellInShell = "Using JL Shell. Your previous layout is saved.";
inline constexpr const char *kShellNotLoaded = "JL Shell isn't loaded, so this window may be empty.";
inline constexpr const char *kShellEdited =
    "The JL Shell layout was edited since the switch. Going back keeps that version as UI-Layout.shell-edited.txt.";
// InShellEdited with no UI-Layout.txt where the switch saved one (N7): Back has nothing to keep and writes no edited copy.
inline constexpr const char *kShellLayoutMissing =
    "UI-Layout.txt has been removed since the switch, so foobar2000 starts with its default layout. Going back puts your "
    "saved layout back; there's nothing to keep.";
inline constexpr const char *kShellLayoutChanged = "Your layout changed since the last trial.";
inline constexpr const char *kShellLayoutChangedNote =
    "Switching saves it first and keeps the older saved layout as UI-Layout.saved.previous.txt. Going back puts the "
    "older saved layout back and keeps this one as UI-Layout.shell-edited.txt.";
inline constexpr const char *kShellBackupDamaged =
    "The saved layout doesn't match its checksum, so it isn't restored automatically. It's in the simplaylist_shell "
    "folder of your foobar2000 profile.";
inline constexpr const char *kShellError = "Couldn't read the current layout: {reason}.";
// N8 and N17: the way back by hand, with the profile folder's real paths, or, when the profile isn't a local folder,
// named inside it.
inline constexpr const char *kShellManualRestore =
    "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, copy {saved} over {layout}, then "
    "delete {state}.";
inline constexpr const char *kShellManualRestoreInProfile =
    "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, then in the foobar2000 profile folder "
    "copy {saved} over {layout} and delete {state}.";
// The same when there was no UI-Layout.txt before the switch (the record's existed=0): the automatic Back removes the
// layout file then, so by hand it is deleted too, not overwritten with the empty saved copy.
inline constexpr const char *kShellManualRestoreNoFile =
    "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, delete {layout} (there was none before "
    "the switch), then delete {state}.";
inline constexpr const char *kShellManualRestoreNoFileInProfile =
    "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, then in the foobar2000 profile folder "
    "delete {layout} (there was none before the switch) and {state}.";
// After this page's own switch or restore, until the page closes.
inline constexpr const char *kShellSwitchedRestartFailed = "Layout switched. Quit and reopen foobar2000 to finish.";
inline constexpr const char *kShellRestoredRestartFailed = "Layout restored. Quit and reopen foobar2000 to finish.";
inline constexpr const char *kShellRecordNotRemoved =
    "Your layout is restored, but the trial record (simplaylist_shell/state.txt) couldn't be removed: {reason}. Restart "
    "foobar2000 to use your layout.";

// The card's buttons
inline constexpr const char *kSwitchToShellButton = "Switch to JL Shell…";
inline constexpr const char *kBackToLayoutButton = "Back to My Layout…";
inline constexpr const char *kShowSavedLayoutButton = "Show Saved Layout in Finder";
inline constexpr const char *kShowInFinderButton = "Show in Finder";
inline constexpr const char *kRestartButton = "Restart foobar2000";

// The confirmations and refusals, as sheets on the Preferences window.
inline constexpr const char *kSwitchConfirmTitle = "Switch to JL Shell?";
inline constexpr const char *kSwitchConfirmText =
    "Your current layout is saved first. foobar2000 then restarts with JL Shell, and playback stops. To come back, open "
    "Preferences › Display › SimPlaylist and click Back to My Layout.";
inline constexpr const char *kSwitchConfirmButton = "Switch and Restart";
inline constexpr const char *kBackConfirmTitle = "Go back to your layout?";
inline constexpr const char *kBackConfirmText = "foobar2000 restores the layout saved on {date} and restarts. Playback stops.";
inline constexpr const char *kBackConfirmTextNoDate = "foobar2000 restores your saved layout and restarts. Playback stops.";
inline constexpr const char *kBackConfirmTextNoFile =
    "foobar2000 removes the JL Shell layout, so it starts with its default layout as it did before the switch, and "
    "restarts. Playback stops.";
inline constexpr const char *kBackConfirmEdited =
    "The JL Shell layout was edited since the switch; that version is kept as UI-Layout.shell-edited.txt.";
inline constexpr const char *kBackConfirmChanged = "Your current layout is kept as UI-Layout.shell-edited.txt.";
inline constexpr const char *kBackConfirmMissing =
    "UI-Layout.txt has been removed since the switch; there's nothing to keep.";
inline constexpr const char *kBackConfirmButton = "Restore and Restart";
inline constexpr const char *kCancelButton = "Cancel";
inline constexpr const char *kSwitchFailedTitle = "Couldn't switch to JL Shell";
inline constexpr const char *kBackFailedTitle = "Couldn't go back to your layout";
// The install's restart question (P17). When the card's Switch would be offered: the title names what was installed
// (Core/ShellDependencyRules.h's shellSetRestartTitle), the text is this question then the way back by hand
// (Core/ShellTrialCard.h's shellSetSwitchRestartText), and the buttons are kSwitchConfirmButton, kRestartOnlyButton and
// kLaterButton. Otherwise the text is shellSetRestartQuestion's, with kRestartNowButton and kLaterButton.
inline constexpr const char *kShellSetSwitchQuestion =
    "Switch to JL Shell with this restart? Your current layout is saved first, and playback stops. To come back, open "
    "Preferences › Display › SimPlaylist and click Back to My Layout.";
inline constexpr const char *kRestartOnlyButton = "Restart Only";
inline constexpr const char *kRestartNowButton = "Restart Now";
inline constexpr const char *kLaterButton = "Later";
inline constexpr const char *kSwitchRefused = "Your layout file can't be saved safely ({reason}). Nothing was changed.";
inline constexpr const char *kSwitchUnconfirmed =
    "The JL Shell layout was written, but it couldn't be checked ({reason}). Nothing restarts; this page shows where the "
    "trial stands.";
inline constexpr const char *kBackRefused = "Your layout can't be restored safely ({reason}). Nothing was changed.";
inline constexpr const char *kBackUnconfirmed =
    "Your layout was written back, but it couldn't be checked ({reason}). Nothing restarts; this page shows where the "
    "trial stands.";

// The (?) buttons: each one's topic (its accessibility label is "Help: <topic>") and text. The texts are written in
// Core/HelpMarkup.h's markup (P11-1): "# " a heading, `code`, "1. " a step, [text](address) a link, an empty line a gap.
inline constexpr const char *kPatternSyntaxTopic = "Pattern syntax";
// Ends with a link to the Title Formatting Reference on the foobar2000 wiki (D353; hydrogenaudio's bot guard answers
// curl with 403, so the address is unverified from a script).
inline constexpr const char *kPatternSyntaxHelp =
    "Patterns use foobar2000's title formatting.\n"
    "\n"
    "# Fields\n"
    "Field names keep their spaces: `%artist%`, `%album artist%`, `%album%`, `%title%`, `%tracknumber%`, "
    "`%discnumber%`, `%date%`, `%length%`. `%album artist%` falls back to `%artist%` when a track has no album artist "
    "tag.\n"
    "\n"
    "# Optional parts\n"
    "`[ … ]` shows its contents only when a field inside has a value: `[Disc %discnumber%]` shows \"Disc 2\" when the "
    "track has a disc number, and nothing when it hasn't.\n"
    "\n"
    "# Fallbacks\n"
    "`$if2(%a%,%b%)` uses `%a%`, or `%b%` when `%a%` is empty, for example `$if2(%album artist%,%artist%)`.\n"
    "\n"
    "# Where groups start\n"
    "A new group starts wherever the header pattern gives a different text from the track before, or the group "
    "pattern does when that option is on.\n"
    "\n"
    "# Previews\n"
    "Each preview formats the focused track of the active playlist.\n"
    "\n"
    "[Title Formatting Reference (foobar2000 wiki)]"
    "(https://wiki.hydrogenaudio.org/index.php?title=Foobar2000:Title_Formatting_Reference)";

inline constexpr const char *kGroupPatternTopic = "Group pattern";
inline constexpr const char *kGroupPatternHelp =
    "Normally the group header pattern does two jobs: its text names the group, and a new group starts wherever that "
    "text changes from one track to the next.\n"
    "\n"
    "With this option on, the header pattern still names the group, from its first track, and this pattern decides "
    "which neighbouring tracks form one group, even when their header text differs.\n"
    "\n"
    "Example: header `[%album artist% - ][%album%]` and group pattern `['['%date%']' ][%album%]` show a compilation "
    "whose tracks carry different album artists as one group.\n"
    "\n"
    // The warning sign, U+26A0 U+FE0F (D339), then a space.
    "\xE2\x9A\xA0\xEF\xB8\x8F "
    "The right fix is correct tags. Give every track of a release the same Album Artist (for example \"Various "
    "Artists\") and it shows as one album here, in the library and in other components. A group pattern without the "
    "artist also joins neighbouring albums that share a title and year.\n"
    "\n"
    "Clearing this field turns the option off.";

inline constexpr const char *kTryALineTopic = "Try a line";
inline constexpr const char *kTryALineHelp =
    "A layout line puts a SimPlaylist panel in your layout that always shows the playlist you choose here, whichever "
    "playlist is active.\n"
    "\n"
    "To try one:\n"
    "1. Choose a playlist and click Copy Line.\n"
    "2. Open View › Layout › Edit Layout…\n"
    "3. Replace an existing `simplaylist` line with the copied one, or paste it on a new line where another panel "
    "should go, indented like its neighbours (one space per level).\n"
    "4. Click Apply.\n"
    "\n"
    "To undo it, change the line back to `simplaylist` (or delete it) and click Apply. Before a bigger change, copy "
    "your layout text somewhere safe.";

inline constexpr const char *kKeepPlayingTopic = "Keep playback in its playlist";
inline constexpr const char *kKeepPlayingHelp =
    "foobar2000 tracks two playlists independently: the one displayed in the UI "
    "(active playlist) and the one playback continues in when the current track "
    "ends (playing playlist).\n\n"
    "On the Mac, browsing the media library with ReFacets silently redirects the "
    "playing playlist to a hidden playlist mirroring your selection. Your track "
    "keeps playing, but the moment it ends, playback jumps to the first browsed "
    "track and abandons your playlist. No native setting prevents this.\n\n"
    "With this option on, SimPlaylist detects the redirect and points playback "
    "continuation back at the playlist the current track is playing from, so "
    "browsing the library never changes what plays next.\n\n"
    "Double-clicking a track in ReFacets still starts playback from the selection "
    "as usual, and the playback queue always takes priority either way. Each "
    "restore is logged to the foobar2000 console.";

// Try JL Shell's (?): this text, then the way back by hand (kShellManualRestore, with the profile folder's paths filled in
// at run time, N8), as Core/ShellTrialCard.h's shellTrialHelpText puts them together.
inline constexpr const char *kTryShellTopic = "Try JL Shell";
inline constexpr const char *kTryShellHelp =
    "JL Shell is a window layout from this suite, still experimental: a sidebar, pages with SimPlaylist at the centre, "
    "an inspector and a transport bar.\n"
    "\n"
    "Install downloads the latest releases of JL Shell and of Album Art and Playback Controls, which its default layout "
    "uses, from the suite's GitHub releases, skipping any already installed and new enough. It checks and installs each "
    "in turn and asks once to restart foobar2000; that restart can also switch to JL Shell. Only GitHub is contacted, "
    "and only after you click Install.\n"
    "\n"
    "Switch to JL Shell saves your layout file (UI-Layout.txt) in the simplaylist_shell folder of your foobar2000 "
    "profile, replaces it with a one-line layout that holds JL Shell alone, and restarts. JL Shell's own page, "
    "Preferences › Display › JL Shell, sets its layout and panels.\n"
    "\n"
    "Back to My Layout puts the saved file back exactly as it was and restarts.";

// Pop-up items, by stored value
inline constexpr const char *kSizeItems[] = {"Compact", "Normal", "Large"};  // Row size, and the column header's Size
inline constexpr const char *kGroupHeaderSpacingItems[] = {"Compact", "Normal", "Larger"};
inline constexpr const char *kAlbumSpacingItems[] = {"Close", "One row", "Two rows", "Inset"};
inline constexpr const char *kAccentItems[] = {"None", "Tinted"};
inline constexpr const char *kQueueColumnItems[] = {"Brackets [1]", "Accent color"};
inline constexpr const char *kLinkClickItems[] = {"Opens it in the Browser", "Edits the tag"};
inline constexpr const char *kFinderOpenItems[] = {"Replace active playlist", "Append to active playlist",
                                                   "Send to named playlist"};
inline constexpr const char *kColumnAlignmentItems[] = {"Left", "Center", "Right"};  // by columns::Alignment

// Every text above once, for the tests. help marks a (?) text.
struct PrefsTextEntry {
    const char *name;
    const char *text;
    bool help;
};

inline constexpr PrefsTextEntry kPrefsTexts[] = {
    {"kPageTitle", kPageTitle, false},
    {"kBehaviorPageTitle", kBehaviorPageTitle, false},
    {"kCustomColumnsPageTitle", kCustomColumnsPageTitle, false},
    {"kColumnsPageTitle", kColumnsPageTitle, false},
    {"kGroupingCard", kGroupingCard, false},
    {"kAlbumArtCard", kAlbumArtCard, false},
    {"kDisplayStyleCard", kDisplayStyleCard, false},
    {"kTrackLinesCard", kTrackLinesCard, false},
    {"kBehaviorCard", kBehaviorCard, false},
    {"kLayoutLinesCard", kLayoutLinesCard, false},
    {"kCustomColumnsCard", kCustomColumnsCard, false},
    {"kListColumnsCard", kListColumnsCard, false},
    {"kRowsColumnsCard", kRowsColumnsCard, false},
    {"kGroupHeadersSubsection", kGroupHeadersSubsection, false},
    {"kColumnHeaderSubsection", kColumnHeaderSubsection, false},
    {"kPanelSubsection", kPanelSubsection, false},
    {"kPlaybackSubsection", kPlaybackSubsection, false},
    {"kClicksSubsection", kClicksSubsection, false},
    {"kLibrarySubsection", kLibrarySubsection, false},
    {"kFinderSubsection", kFinderSubsection, false},
    {"kTroubleshootingSubsection", kTroubleshootingSubsection, false},
    {"kPresetHeading", kPresetHeading, false},
    {"kHeaderPatternHeading", kHeaderPatternHeading, false},
    {"kSubgroupPatternHeading", kSubgroupPatternHeading, false},
    {"kHeaderDisplayHeading", kHeaderDisplayHeading, false},
    {"kGroupHeaderSpacingHeading", kGroupHeaderSpacingHeading, false},
    {"kAlbumSpacingHeading", kAlbumSpacingHeading, false},
    {"kColumnHeaderSizeHeading", kColumnHeaderSizeHeading, false},
    {"kAccentHeading", kAccentHeading, false},
    {"kAlbumArtSizeHeading", kAlbumArtSizeHeading, false},
    {"kStyleHeading", kStyleHeading, false},
    {"kLinkedStyleHeading", kLinkedStyleHeading, false},
    {"kSearchStyleHeading", kSearchStyleHeading, false},
    {"kRadioStyleHeading", kRadioStyleHeading, false},
    {"kRowsHeading", kRowsHeading, false},
    {"kGridHeading", kGridHeading, false},
    {"kRowSizeHeading", kRowSizeHeading, false},
    {"kQueueColumnHeading", kQueueColumnHeading, false},
    {"kLinkClickHeading", kLinkClickHeading, false},
    {"kOpenFromFinderHeading", kOpenFromFinderHeading, false},
    {"kShowFirstSubgroupCheckbox", kShowFirstSubgroupCheckbox, false},
    {"kHideSingleSubgroupCheckbox", kHideSingleSubgroupCheckbox, false},
    {"kGroupPatternCheckbox", kGroupPatternCheckbox, false},
    {"kShowGroupDurationCheckbox", kShowGroupDurationCheckbox, false},
    {"kGlassBackgroundCheckbox", kGlassBackgroundCheckbox, false},
    {"kAlbumColorsCheckbox", kAlbumColorsCheckbox, false},
    {"kNowPlayingShadingCheckbox", kNowPlayingShadingCheckbox, false},
    {"kDimParenthesesCheckbox", kDimParenthesesCheckbox, false},
    {"kPreserveQueueCheckbox", kPreserveQueueCheckbox, false},
    {"kKeepPlayingCheckbox", kKeepPlayingCheckbox, false},
    {"kSortLibraryCheckbox", kSortLibraryCheckbox, false},
    {"kDragToFinderMoveCheckbox", kDragToFinderMoveCheckbox, false},
    {"kDebugRenderingCheckbox", kDebugRenderingCheckbox, false},
    {"kHeaderPatternPlaceholder", kHeaderPatternPlaceholder, false},
    {"kSubgroupPatternPlaceholder", kSubgroupPatternPlaceholder, false},
    {"kGroupPatternPlaceholder", kGroupPatternPlaceholder, false},
    {"kPreviewPrefix", kPreviewPrefix, false},
    {"kHeaderDisplayHint", kHeaderDisplayHint, false},
    {"kAlbumSpacingTooltip", kAlbumSpacingTooltip, false},
    {"kAlbumArtSizeFormat", kAlbumArtSizeFormat, false},
    {"kCoverCacheFormat", kCoverCacheFormat, false},
    {"kCoverCacheHint", kCoverCacheHint, false},
    {"kDisplayStyleHint", kDisplayStyleHint, false},
    {"kKindStyleHint", kKindStyleHint, false},
    {"kGlassBackgroundHint", kGlassBackgroundHint, false},
    {"kAlbumColorsHint", kAlbumColorsHint, false},
    {"kKeepPlayingNote", kKeepPlayingNote, false},
    {"kLinkClickHint", kLinkClickHint, false},
    {"kLibrarySortNote", kLibrarySortNote, false},
    {"kDragToFinderMoveWarning", kDragToFinderMoveWarning, false},
    {"kLayoutLinesNote", kLayoutLinesNote, false},
    {"kCustomColumnsHint", kCustomColumnsHint, false},
    {"kColumnsPageCustomHint", kColumnsPageCustomHint, false},
    {"kListColumnsHint", kListColumnsHint, false},
    {"kRowsColumnsHint", kRowsColumnsHint, false},
    {"kColumnsUnavailable", kColumnsUnavailable, false},
    {"kAlwaysShown", kAlwaysShown, false},
    {"kAutoWidth", kAutoWidth, false},
    {"kRowsWidthTooltip", kRowsWidthTooltip, false},
    {"kWidthSpoken", kWidthSpoken, false},
    {"kNewColumnName", kNewColumnName, false},
    {"kNewColumnPattern", kNewColumnPattern, false},
    {"kClearButton", kClearButton, false},
    {"kCopyLineButton", kCopyLineButton, false},
    {"kPatternSyntaxTopic", kPatternSyntaxTopic, false},
    {"kPatternSyntaxHelp", kPatternSyntaxHelp, true},
    {"kGroupPatternTopic", kGroupPatternTopic, false},
    {"kGroupPatternHelp", kGroupPatternHelp, true},
    {"kTryALineTopic", kTryALineTopic, false},
    {"kTryALineHelp", kTryALineHelp, true},
    {"kKeepPlayingTopic", kKeepPlayingTopic, false},
    {"kKeepPlayingHelp", kKeepPlayingHelp, true},
    {"kTryShellCard", kTryShellCard, false},
    {"kTryShellBadge", kTryShellBadge, false},
    {"kTryShellIntro", kTryShellIntro, false},
    {"kTryShellGateHint", kTryShellGateHint, false},
    {"kShellPreviewTooltip", kShellPreviewTooltip, false},
    {"kShellPreviewCaption", kShellPreviewCaption, false},
    {"kShellPreviewDashedNote", kShellPreviewDashedNote, false},
    {"kShellPreviewSidebar", kShellPreviewSidebar, false},
    {"kShellPreviewPlaylist", kShellPreviewPlaylist, false},
    {"kShellPreviewNowPlaying", kShellPreviewNowPlaying, false},
    {"kShellPreviewInspector", kShellPreviewInspector, false},
    {"kShellPreviewControls", kShellPreviewControls, false},
    {"kShellPreviewSeekbar", kShellPreviewSeekbar, false},
    {"kShellPreviewPlaylistTab", kShellPreviewPlaylistTab, false},
    {"kShellPreviewNowPlayingTab", kShellPreviewNowPlayingTab, false},
    {"kShellPreviewNotInstalled", kShellPreviewNotInstalled, false},
    {"kShellReadyVersion", kShellReadyVersion, false},
    {"kShellReady", kShellReady, false},
    {"kShellAlready", kShellAlready, false},
    {"kShellInShellSince", kShellInShellSince, false},
    {"kShellInShell", kShellInShell, false},
    {"kShellNotLoaded", kShellNotLoaded, false},
    {"kShellEdited", kShellEdited, false},
    {"kShellLayoutMissing", kShellLayoutMissing, false},
    {"kShellLayoutChanged", kShellLayoutChanged, false},
    {"kShellLayoutChangedNote", kShellLayoutChangedNote, false},
    {"kShellBackupDamaged", kShellBackupDamaged, false},
    {"kShellError", kShellError, false},
    {"kShellManualRestore", kShellManualRestore, false},
    {"kShellManualRestoreInProfile", kShellManualRestoreInProfile, false},
    {"kShellManualRestoreNoFile", kShellManualRestoreNoFile, false},
    {"kShellManualRestoreNoFileInProfile", kShellManualRestoreNoFileInProfile, false},
    {"kShellSwitchedRestartFailed", kShellSwitchedRestartFailed, false},
    {"kShellRestoredRestartFailed", kShellRestoredRestartFailed, false},
    {"kShellRecordNotRemoved", kShellRecordNotRemoved, false},
    {"kSwitchToShellButton", kSwitchToShellButton, false},
    {"kBackToLayoutButton", kBackToLayoutButton, false},
    {"kShowSavedLayoutButton", kShowSavedLayoutButton, false},
    {"kShowInFinderButton", kShowInFinderButton, false},
    {"kRestartButton", kRestartButton, false},
    {"kSwitchConfirmTitle", kSwitchConfirmTitle, false},
    {"kSwitchConfirmText", kSwitchConfirmText, false},
    {"kSwitchConfirmButton", kSwitchConfirmButton, false},
    {"kBackConfirmTitle", kBackConfirmTitle, false},
    {"kBackConfirmText", kBackConfirmText, false},
    {"kBackConfirmTextNoDate", kBackConfirmTextNoDate, false},
    {"kBackConfirmTextNoFile", kBackConfirmTextNoFile, false},
    {"kBackConfirmEdited", kBackConfirmEdited, false},
    {"kBackConfirmChanged", kBackConfirmChanged, false},
    {"kBackConfirmMissing", kBackConfirmMissing, false},
    {"kBackConfirmButton", kBackConfirmButton, false},
    {"kCancelButton", kCancelButton, false},
    {"kSwitchFailedTitle", kSwitchFailedTitle, false},
    {"kBackFailedTitle", kBackFailedTitle, false},
    {"kShellSetSwitchQuestion", kShellSetSwitchQuestion, false},
    {"kRestartOnlyButton", kRestartOnlyButton, false},
    {"kRestartNowButton", kRestartNowButton, false},
    {"kLaterButton", kLaterButton, false},
    {"kSwitchRefused", kSwitchRefused, false},
    {"kSwitchUnconfirmed", kSwitchUnconfirmed, false},
    {"kBackRefused", kBackRefused, false},
    {"kBackUnconfirmed", kBackUnconfirmed, false},
    {"kTryShellTopic", kTryShellTopic, false},
    {"kTryShellHelp", kTryShellHelp, true},
};

struct PrefsItemList {
    const char *name;
    const char *const *items;
    std::size_t count;
};

inline constexpr PrefsItemList kPrefsItemLists[] = {
    {"kSizeItems", kSizeItems, std::size(kSizeItems)},
    {"kGroupHeaderSpacingItems", kGroupHeaderSpacingItems, std::size(kGroupHeaderSpacingItems)},
    {"kAlbumSpacingItems", kAlbumSpacingItems, std::size(kAlbumSpacingItems)},
    {"kAccentItems", kAccentItems, std::size(kAccentItems)},
    {"kQueueColumnItems", kQueueColumnItems, std::size(kQueueColumnItems)},
    {"kLinkClickItems", kLinkClickItems, std::size(kLinkClickItems)},
    {"kFinderOpenItems", kFinderOpenItems, std::size(kFinderOpenItems)},
    {"kColumnAlignmentItems", kColumnAlignmentItems, std::size(kColumnAlignmentItems)},
};

}  // namespace prefs_text
JL_COMPONENT_END
