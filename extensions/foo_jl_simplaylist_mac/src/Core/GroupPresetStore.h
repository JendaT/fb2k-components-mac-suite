//
//  GroupPresetStore.h
//  foo_simplaylist_mac
//
//  The config-backed half of GroupPreset, over core's presets::Store (core/simplaylist/GroupPresets.h). Apart from it, so
//  that Tests/GroupPresetTests.mm links GroupPreset.mm with no foobar2000 SDK.
//

#pragma once

#import "GroupPreset.h"

// The one store of this launch, never destroyed.
JL_HIDDEN presets::Store &presetStore();

NS_ASSUME_NONNULL_BEGIN

@interface GroupPreset (Store)

// Preset list, from persisted config, or the compiled-in default JSON.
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
// flag kAlbumArtistPresetAdded (presets::addOnce says when, and what each outcome is). At on_init, before a panel or the
// preferences page reads the list: opening the page still writes nothing (P9-D8). The console says when it appends.
+ (presets::Addition)addAlbumArtistPresetOnce;

@end

NS_ASSUME_NONNULL_END
