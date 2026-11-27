//
//  GroupPresetStore.h
//  foo_simplaylist_mac
//
//  The config-backed half of GroupPreset.
//
//  GroupPreset itself is a pure model + JSON codec with no dependency on the
//  foobar2000 SDK, which is what lets Tests/GroupPresetTests.mm compile and run
//  it standalone under clang. Everything that reads or writes the config store
//  lives here instead, so that dependency stays out of the pure file.
//
//  The separation has to be at file scope. simplaylist_config's accessors are
//  `inline` in ConfigHelper.h, so the SDK dependency is compile-time, not
//  link-time: a link-time stub cannot replace them, and a fake SDK header on
//  -I cannot shadow the real one either, because the include is a quoted
//  relative path resolved against the including file. Moving the callers out is
//  the only route.
//

#pragma once

#import "GroupPreset.h"

NS_ASSUME_NONNULL_BEGIN

@interface GroupPreset (Store)

// Preset list, from persisted config with a fallback chain: stored JSON, then
// the compiled-in default JSON, then a single hardcoded Album preset.
+ (NSArray<GroupPreset *> *)defaultPresets;

// Active preset index, read from the same persisted JSON as +defaultPresets.
//
// The index belongs to that JSON's "active_index" field and nowhere else. It
// used to be mirrored into a separate `active_preset_index` config key that
// only the preferences page wrote and read, while the playlist panel took the
// index from the JSON — so switching preset in preferences updated the mirror,
// left the JSON untouched, and the panel went on grouping by the old preset
// until some later edit happened to rewrite the JSON. Returns 0 when nothing
// is persisted or the stored value is unusable.
+ (NSInteger)defaultActivePresetIndex;

// Stores the list and which one is active. Fields of the stored document this build doesn't know
// stay. A stored document that can't be read in full goes to group_presets.corrupt first, and a
// failed read or a failed copy stops the save, since the document is then the only one there is.
// NO if nothing was written.
+ (BOOL)savePresets:(NSArray<GroupPreset *> *)presets activeIndex:(NSInteger)index;

// Adds the default presets' "Album artist - album / cover" (GroupPresetAlbumArtistName) to the stored list once, by the
// flag kAlbumArtistPresetAdded (addGroupPresetOnce in GroupPreset.h says when). At on_init, before a panel or the
// preferences page reads the list: opening the page still writes nothing (P9-D8). The console says when it appends.
+ (GroupPresetAddition)addAlbumArtistPresetOnce;

@end

NS_ASSUME_NONNULL_END
