//
//  GroupPreset.h
//  foo_simplaylist_mac
//
//  Group configuration preset model, for the Mac's pages and settings. The rules and the JSON are core's
//  (core/simplaylist/GroupPresets.h, which also says what the constants are for).
//

#pragma once

#import <Foundation/Foundation.h>

#ifdef __cplusplus
#include "simplaylist/GroupPresets.h"
#include "CoreNames.h"
#endif

NS_ASSUME_NONNULL_BEGIN

extern NSString *const GroupPresetDefaultGroupingPattern;
extern NSString *const GroupPresetAlbumArtistName;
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

#ifdef __cplusplus
// A preset keeps what its stored entry had, so fields this build doesn't know survive a save.
JL_HIDDEN NSArray<GroupPreset *> *groupPresets(const std::vector<presets::Preset> &presets);
// None if a text in them isn't Unicode, which can't be stored.
JL_HIDDEN std::optional<std::vector<presets::Preset>> corePresets(NSArray<GroupPreset *> *presets);
#endif

NS_ASSUME_NONNULL_END
