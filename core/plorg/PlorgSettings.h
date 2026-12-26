//
//  PlorgSettings.h
//  foo_plorg
//
//  The names and defaults of what is stored in foobar2000's settings.
//

#pragma once

#include "common/Log.h"
#include "common/Settings.h"

#include <memory>
#include <string>

JL_COMPONENT_BEGIN(plorg)

namespace settings {

inline constexpr const char *kExpandedFolders = "foo_plorg.expanded_folders";      // JSON array of paths
inline constexpr const char *kNodeFormat = "foo_plorg.node_format";                // Title format pattern
inline constexpr const char *kSingleClickActivate = "foo_plorg.single_click_activate";
inline constexpr const char *kDoubleClickPlay = "foo_plorg.double_click_play";
inline constexpr const char *kAutoRevealPlaying = "foo_plorg.auto_reveal_playing";
inline constexpr const char *kShowIcons = "foo_plorg.show_icons";
inline constexpr const char *kShowTreeLines = "foo_plorg.show_tree_lines";         // Show tree connection lines
inline constexpr const char *kTransparentBackground = "foo_plorg.transparent_background"; // Glass effect background
inline constexpr const char *kPathEncodedNames = "foo_plorg.path_encoded_names";   // Encode folder path in foobar2000 playlist names
inline constexpr const char *kCheckCorruptedOnStartup = "foo_plorg.check_corrupted_on_startup"; // Check for corrupted playlists on startup
inline constexpr const char *kAutoVolumeSync = "foo_plorg.auto_volume_sync";       // Auto-repair volume UUIDs on startup (network drives)
inline constexpr const char *kAutoRestartAfterVolumeSync = "foo_plorg.auto_restart_after_volume_sync"; // Prompt for restart after a UUID repair (opt-in)
inline constexpr const char *kVolumeSelfHeal = "foo_plorg.volume_self_heal";       // Self-register mounted volumes that have no working bookmark

// Mirror SSD (%plorg_mirror_status%). Setup, not taste: "Reset to Defaults"
// leaves these alone. The strings default to "" (feature off).
inline constexpr const char *kMirrorEnabled = "foo_plorg.mirror_enabled";          // int: 1 on, 0 off; absent: see mirrorEnabled()
inline constexpr const char *kMirrorVolumeUUID = "foo_plorg.mirror_volume_uuid";   // DiskArbitration volume UUID, uppercase
inline constexpr const char *kMirrorVolumeName = "foo_plorg.mirror_volume_name";   // last seen volume name, for display
inline constexpr const char *kMirrorSubfolder = "foo_plorg.mirror_subfolder";      // folder on the SSD, relative; "" = disk root
inline constexpr const char *kMirrorShareFolder = "foo_plorg.mirror_share_folder"; // folder foobar2000's share paths start with

// Playlist links with Traktor. Setup, not taste, like Mirror SSD.
inline constexpr const char *kTraktorEnabled = "foo_plorg.traktor_enabled";        // off: nothing runs, nothing is read
inline constexpr const char *kTraktorCollection = "foo_plorg.traktor_collection";  // path of collection.nml; "" = found automatically
inline constexpr const char *kTraktorWrite = "foo_plorg.traktor_write";            // plorg may change the collection
inline constexpr const char *kTraktorSuggest = "foo_plorg.traktor_suggest";        // open the review when Traktor was closed
inline constexpr const char *kTraktorRules = "foo_plorg.traktor_rules";            // JSON, see rulesToJSON(); "" = suggested ones

// SimPlaylist's Browser and Now Playing (PlaylistRoles): GUIDs, space-separated, of the playlists plorg has put
// at the top of the tree once. A playlist on the list stays where the user puts it.
inline constexpr const char *kRolesPlaced = "foo_plorg.roles_placed";

inline constexpr const char *kNamesRepaired = "foo_plorg.repair_corrupted_names_v1_done"; // the one-time repair of playlist names has run
inline constexpr const char *kOldTree = "foo_plorg.tree_structure";                // the tree as versions before foo_plorg.yaml stored it

// Default values.
//
// The Network Volumes group defaults to OFF: automatic volume-UUID repair
// rewrites playlist files and migrates foobar2000's metadata cache, which is
// the right trade for someone whose library lives on an SMB share that
// remounts, and unnecessary machinery for everyone else. Opt in from
// Preferences > Playlist Organizer > Network Volumes.
inline constexpr const char *kDefaultNodeFormat = "%node_name%";
inline constexpr bool kDefaultSingleClickActivate = false;
inline constexpr bool kDefaultDoubleClickPlay = true;
inline constexpr bool kDefaultAutoRevealPlaying = true;
inline constexpr bool kDefaultShowIcons = false;
inline constexpr bool kDefaultShowTreeLines = false;
inline constexpr bool kDefaultTransparentBackground = true;
inline constexpr bool kDefaultPathEncodedNames = true;
inline constexpr bool kDefaultCheckCorruptedOnStartup = false;
inline constexpr bool kDefaultAutoVolumeSync = false;
inline constexpr bool kDefaultAutoRestartAfterVolumeSync = false;
inline constexpr bool kDefaultVolumeSelfHeal = false;
inline constexpr bool kDefaultTraktorEnabled = false;
inline constexpr bool kDefaultTraktorWrite = false;
inline constexpr bool kDefaultTraktorSuggest = true;

} // namespace settings

// An empty text, and one that is not UTF-8, counts as not stored.
std::string textSetting(SettingsStore &store, const std::string &key, const std::string &fallback = "");

// The Mirror SSD checkbox. Unset (a setup from before the checkbox) counts
// as on when an SSD is saved; the service's start writes that value once,
// so later picking "None" in the SSD popup does not untick it.
bool mirrorEnabled(SettingsStore &store);

// In the console, when the marks of linked playlists (common/PlaylistKinds.h)
// can't be read or written.
inline constexpr const char *kMarksNotWritten = "Can't write the linked playlist marks";
// For the store, before anything else has it: says so when a write is lost.
void logLostMarks(SettingsStore &store, std::shared_ptr<Log> log);

JL_COMPONENT_END
