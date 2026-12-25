//
//  GroupPresetStore.mm
//  foo_simplaylist_mac
//

#import "GroupPresetStore.h"
#import "ConfigHelper.h"

presets::Store &presetStore() {
    static presets::Store &store = *new presets::Store(simplaylist_config::configIO());
    return store;
}

@implementation GroupPreset (Store)

+ (NSArray<GroupPreset *> *)defaultPresets {
    return groupPresets(presetStore().load());
}

+ (NSInteger)defaultActivePresetIndex {
    return (NSInteger)presetStore().loadActiveIndex();
}

+ (BOOL)savePresets:(NSArray<GroupPreset *> *)presets activeIndex:(NSInteger)index {
    const std::optional<std::vector<presets::Preset>> values = corePresets(presets);
    return values && presetStore().save(*values, index);
}

+ (presets::Addition)addAlbumArtistPresetOnce {
    return presetStore().addAlbumArtistPresetOnce();
}

@end
