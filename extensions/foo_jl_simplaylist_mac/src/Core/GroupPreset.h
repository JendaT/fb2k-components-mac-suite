//
//  GroupPreset.h
//  foo_simplaylist_mac
//
//  Group configuration preset model
//

#pragma once

#import <Foundation/Foundation.h>

#ifdef __cplusplus
#include "simplaylist/ConfigRead.h"
#include "CoreNames.h"

#include <functional>
#include <string>
#endif

NS_ASSUME_NONNULL_BEGIN

// PR #26's group pattern (after PR #26 by Scannou): what ticking "Use different pattern for the group" fills in for a
// preset that has none (P9-6). The field's placeholder, core/simplaylist/PrefsText.h's kGroupPatternPlaceholder, is the same text.
extern NSString *const GroupPresetDefaultGroupingPattern;

// The built-in preset that shows the album artist and keeps an album whose tracks credit different artists in one group
// (D356, P11-2), defined in ConfigHelper.h's default presets: header [%album artist% - ][%album%], which falls back to
// each track's artist, and the group pattern GroupPresetAlbumFolderGroupingPattern, so where groups start goes by the
// album and its album artist tag or folder rather than by the header's text. Group column and disc subgroup as
// "Artist - album / cover". New installs have it in the default presets; a stored list gets it once
// (GroupPresetStore.h).
extern NSString *const GroupPresetAlbumArtistName;  // "Album artist - album / cover"
// "[%album%]|$if2($meta(album artist),$directory_path(%path%))" (D359, D368): the album and its album artist tag, or
// the folder a track sits in when it has none. $meta(album artist) reads the ALBUM ARTIST field with no fallback to the
// artist (the probe's p9t-gp run found it empty with no such tag and set from a cue sheet's disc PERFORMER), the field
// the header's %album artist% reads first, so key and header agree on it. With the tag, an album stays one group across
// folders of its own (CD1, CD2). Without it, the tracks of one album in one folder give one text whatever their artist
// credits, so they form one group; two albums of one title in two folders give two. A track with no album tag gives
// "|" and its tag or folder. Trade-offs: an album without the tag whose discs sit in folders of their own shows a group
// per folder; two albums of one title with one album artist, side by side, merge. Unverified: whether foobar2000 on the
// Mac reads a file's ALBUMARTIST tag as ALBUM ARTIST; a field it kept under the name ALBUMARTIST isn't read here, so
// such an album groups by folder. Holds no field core/simplaylist/PatternWarnings.h notes, so Preferences shows no note under it.
extern NSString *const GroupPresetAlbumFolderGroupingPattern;

// Display type for group components
typedef NS_ENUM(NSInteger, GroupDisplayType) {
    GroupDisplayTypeText,    // Plain text
    GroupDisplayTypeFront,   // Album art (front cover)
    GroupDisplayTypeBack,    // Album art (back cover)
    GroupDisplayTypeDisc,    // Album art (disc)
    GroupDisplayTypeArtist   // Artist image
};

// Subgroup definition
@interface SubgroupDefinition : NSObject

@property (nonatomic, copy) NSString *pattern;
@property (nonatomic, assign) GroupDisplayType displayType;
// What the stored entry had, so fields this build doesn't know survive a save.
@property (nonatomic, copy, nullable) NSDictionary *storedFields;

+ (instancetype)subgroupWithPattern:(NSString *)pattern displayType:(GroupDisplayType)type;

@end

// Group preset configuration
@interface GroupPreset : NSObject

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *sortingPattern;

// Header configuration
@property (nonatomic, copy) NSString *headerPattern;
@property (nonatomic, assign) GroupDisplayType headerDisplayType;

// The group pattern (P9-D9, after PR #26 by Scannou): with it in effect, where its text changes from
// one track to the next decides where a group starts, and the header pattern only names the group.
// Stored under "grouping_pattern" and "grouping_pattern_enabled", both only while the pattern isn't
// empty. A stored pattern with no flag reads as on, as PR #26's builds wrote it. Unticking keeps the
// pattern; clearing it removes both keys at the next save.
@property (nonatomic, copy) NSString *groupingPattern;
@property (nonatomic, assign) BOOL groupingPatternEnabled;

// Group column (album art area) configuration
@property (nonatomic, copy) NSString *groupColumnPattern;
@property (nonatomic, assign) GroupDisplayType groupColumnDisplayType;

// Subgroups (e.g., disc separators)
@property (nonatomic, strong) NSArray<SubgroupDefinition *> *subgroups;

// What the stored entry had, so fields this build doesn't know survive a save.
@property (nonatomic, copy, nullable) NSDictionary *storedFields;

// Factory methods
+ (instancetype)presetWithName:(NSString *)name;

// Parse presets from JSON string
+ (NSArray<GroupPreset *> *)presetsFromJSON:(NSString *)jsonString;
+ (nullable NSString *)presetsToJSON:(NSArray<GroupPreset *> *)presets activeIndex:(NSInteger)index;
+ (nullable NSString *)presetsToJSON:(NSArray<GroupPreset *> *)presets;  // Uses index 0

// The same, over what's stored: the root's fields this build doesn't know stay, and so does a
// schema number higher than its own. A document that isn't an object has nothing to keep.
+ (nullable NSString *)presetsToJSON:(NSArray<GroupPreset *> *)presets
                         activeIndex:(NSInteger)index
                            overJSON:(nullable NSString *)storedJSON;

// Whether every preset in it can be read, so re-encoding it would lose nothing. Not so for
// malformed JSON, or for an entry +presetsFromJSON: would skip.
+ (BOOL)isWholePresetsJSON:(nullable NSString *)jsonString;

// The group pattern detection uses (P9-D10): the pattern while it's enabled, isn't empty, the
// header pattern isn't empty and the two differ. Otherwise @"", and the header decides as before.
- (NSString *)effectiveGroupingPattern;

// Ticking or unticking "Use different pattern for the group" (P9-6): ticking a preset with no pattern fills in
// GroupPresetDefaultGroupingPattern; unticking keeps the pattern, stored with the flag false (P9-D9).
- (void)setGroupingPatternTicked:(BOOL)ticked;

// Get subgroup pattern (first subgroup or empty)
- (NSString *)subgroupPattern;
- (void)setSubgroupPattern:(NSString *)pattern;

// Get currently active preset index from JSON
+ (NSInteger)activeIndexFromJSON:(NSString *)jsonString;

// Config-backed accessors (+defaultPresets, +defaultActivePresetIndex) live in
// GroupPresetStore.h so this file stays free of the foobar2000 SDK.

// Convert display type from/to string
+ (GroupDisplayType)displayTypeFromString:(NSString *)str;
+ (NSString *)stringFromDisplayType:(GroupDisplayType)type;

@end

// What addGroupPresetOnce (below) did. Every outcome but Stopped leaves the flag set, so the preset is never added
// again, even after the user removes it from the list.
typedef NS_ENUM(NSInteger, GroupPresetAddition) {
    GroupPresetAdditionAlreadyAdded,  // the flag was set: nothing else read, nothing written
    GroupPresetAdditionInDefaults,    // no stored list: the default presets the readers fall back to hold it; flag set
    GroupPresetAdditionNameTaken,     // a stored preset has its name: the list left as it is; flag set
    GroupPresetAdditionAppended,      // appended to the stored list, the active preset as it was; flag set
    GroupPresetAdditionStopped,       // a read failed, the stored list can't be read in full, or a write failed. What
                                      // was written stays; the next launch goes again (and finds the name if it was
                                      // saved)
};

#ifdef __cplusplus
// What adding a built-in preset once reads and writes, so each failure has a row in Tests/AlbumArtistPresetTests.mm.
struct GroupPresetAdditionIO {
    std::function<bool()> added;  // the flag reads as set
    // The stored list (kGroupPresets): Value fills json; a store that can't answer says Unreadable, never Missing.
    std::function<simplaylist_config::ConfigRead(std::string &json)> readStored;
    // Stores the list and its active index (+savePresets:activeIndex:); false if nothing was written.
    std::function<bool(NSArray<GroupPreset *> *presets, NSInteger activeIndex)> save;
    std::function<bool()> markAdded;  // sets the flag; true only once it reads back as set
};

// Adds preset to the stored preset list once (D356, P11-2), by a flag in config: with the flag set, nothing. With no
// stored list, the default presets hold it, so only the flag is set. A stored list that can't be read in full
// (+isWholePresetsJSON:) is left alone and nothing decided. A list with a preset of that name stays as it is. Otherwise
// the preset goes at the end and the active index stays, so the active preset doesn't change (an index out of range,
// which the readers take as 0, is stored as 0, so the added preset doesn't become the active one). The list is saved
// before the flag is set: a failed flag write leaves the next launch to find the name.
GroupPresetAddition addGroupPresetOnce(GroupPreset *preset, const GroupPresetAdditionIO &io);
#endif

NS_ASSUME_NONNULL_END
