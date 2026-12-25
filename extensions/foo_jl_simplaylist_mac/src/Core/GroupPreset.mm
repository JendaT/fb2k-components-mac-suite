//
//  GroupPreset.mm
//  foo_simplaylist_mac
//

// No foobar2000 SDK here, so that the unit tests can link it alone. What reads and writes the config is in
// GroupPresetStore.mm.
#import "GroupPreset.h"

#include "Bridge.h"

using namespace presets;

NSString *const GroupPresetDefaultGroupingPattern = @(kDefaultGroupingPattern);
NSString *const GroupPresetAlbumArtistName = @(kAlbumArtistName);
NSString *const GroupPresetAlbumFolderGroupingPattern = @(kAlbumFolderGroupingPattern);

static_assert(GroupDisplayTypeText == (NSInteger)Display::Text && GroupDisplayTypeFront == (NSInteger)Display::Front &&
              GroupDisplayTypeBack == (NSInteger)Display::Back && GroupDisplayTypeDisc == (NSInteger)Display::Disc &&
              GroupDisplayTypeArtist == (NSInteger)Display::Artist);

@interface SubgroupDefinition ()
@property (nonatomic) jl::Json stored;
@end

@interface GroupPreset ()
@property (nonatomic) jl::Json stored;
@end

static SubgroupDefinition *subgroupDefinition(const Subgroup &subgroup) {
    SubgroupDefinition *out = [SubgroupDefinition subgroupWithPattern:jl::ns(subgroup.pattern)
                                                          displayType:(GroupDisplayType)subgroup.display];
    out.stored = subgroup.stored;
    return out;
}

static GroupPreset *groupPreset(const Preset &preset) {
    GroupPreset *out = [[GroupPreset alloc] init];
    out.name = jl::ns(preset.name);
    out.sortingPattern = jl::ns(preset.sortingPattern);
    out.headerPattern = jl::ns(preset.headerPattern);
    out.headerDisplayType = (GroupDisplayType)preset.headerDisplay;
    out.groupingPattern = jl::ns(preset.groupingPattern);
    out.groupingPatternEnabled = preset.groupingPatternEnabled;
    out.groupColumnPattern = jl::ns(preset.columnPattern);
    out.groupColumnDisplayType = (GroupDisplayType)preset.columnDisplay;
    NSMutableArray<SubgroupDefinition *> *subgroups = [NSMutableArray array];
    for (const Subgroup &subgroup : preset.subgroups) [subgroups addObject:subgroupDefinition(subgroup)];
    out.subgroups = subgroups;
    out.stored = preset.stored;
    return out;
}

static Preset corePreset(GroupPreset *preset) {
    Preset out;
    out.name = jl::str(preset.name);
    out.sortingPattern = jl::str(preset.sortingPattern);
    out.headerPattern = jl::str(preset.headerPattern);
    out.headerDisplay = (Display)preset.headerDisplayType;
    out.groupingPattern = jl::str(preset.groupingPattern);
    out.groupingPatternEnabled = preset.groupingPatternEnabled;
    out.columnPattern = jl::str(preset.groupColumnPattern);
    out.columnDisplay = (Display)preset.groupColumnDisplayType;
    for (SubgroupDefinition *each in preset.subgroups) {
        out.subgroups.push_back({jl::str(each.pattern), (Display)each.displayType, each.stored});
    }
    out.stored = preset.stored;
    return out;
}

NSArray<GroupPreset *> *groupPresets(const std::vector<Preset> &presets) {
    NSMutableArray<GroupPreset *> *out = [NSMutableArray arrayWithCapacity:presets.size()];
    for (const Preset &preset : presets) [out addObject:groupPreset(preset)];
    return out;
}

std::optional<std::vector<Preset>> corePresets(NSArray<GroupPreset *> *presets) {
    std::vector<Preset> out;
    for (GroupPreset *preset in presets) {
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        for (NSString *text : {preset.name, preset.sortingPattern, preset.headerPattern, preset.groupingPattern, preset.groupColumnPattern}) {
            if (text) [texts addObject:text];
        }
        for (SubgroupDefinition *each in preset.subgroups) {
            if (each.pattern) [texts addObject:each.pattern];
        }
        for (NSString *text in texts) {
            if (![text canBeConvertedToEncoding:NSUTF8StringEncoding]) return std::nullopt;
        }
        out.push_back(corePreset(preset));
    }
    return out;
}

@implementation SubgroupDefinition

+ (instancetype)subgroupWithPattern:(NSString *)pattern displayType:(GroupDisplayType)type {
    SubgroupDefinition *def = [[SubgroupDefinition alloc] init];
    def.pattern = pattern;
    def.displayType = type;
    return def;
}

@end

@implementation GroupPreset

+ (instancetype)presetWithName:(NSString *)name {
    GroupPreset *preset = groupPreset(Preset());
    preset.name = name;
    return preset;
}

+ (GroupDisplayType)displayTypeFromString:(NSString *)str {
    return (GroupDisplayType)displayFromText(jl::str(str));
}

+ (NSString *)stringFromDisplayType:(GroupDisplayType)type {
    return @(displayText((Display)type));
}

+ (NSInteger)activeIndexFromJSON:(NSString *)jsonString {
    return (NSInteger)activeIndex(jl::str(jsonString));
}

+ (NSArray<GroupPreset *> *)presetsFromJSON:(NSString *)jsonString {
    return groupPresets(parse(jl::str(jsonString)));
}

+ (nullable NSString *)presetsToJSON:(NSArray<GroupPreset *> *)presets activeIndex:(NSInteger)index {
    return [self presetsToJSON:presets activeIndex:index overJSON:nil];
}

+ (nullable NSString *)presetsToJSON:(NSArray<GroupPreset *> *)presets
                         activeIndex:(NSInteger)index
                            overJSON:(nullable NSString *)storedJSON {
    const std::optional<std::vector<Preset>> values = corePresets(presets);
    return values ? jl::ns(write(*values, index, jl::str(storedJSON))) : nil;
}

+ (BOOL)isWholePresetsJSON:(nullable NSString *)jsonString {
    return isWhole(jl::str(jsonString));
}

+ (nullable NSString *)presetsToJSON:(NSArray<GroupPreset *> *)presets {
    return [self presetsToJSON:presets activeIndex:0];
}

- (NSString *)effectiveGroupingPattern {
    return jl::ns(corePreset(self).effectiveGroupingPattern());
}

- (void)setGroupingPatternTicked:(BOOL)ticked {
    Preset preset = corePreset(self);
    preset.tickGroupingPattern(ticked);
    self.groupingPattern = jl::ns(preset.groupingPattern);
    self.groupingPatternEnabled = preset.groupingPatternEnabled;
}

- (NSString *)subgroupPattern {
    return self.subgroups.firstObject.pattern ?: @"";
}

- (void)setSubgroupPattern:(NSString *)pattern {
    Preset preset = corePreset(self);
    preset.setSubgroupPattern(jl::str(pattern));
    if (self.subgroups.count > 0) {
        self.subgroups[0].pattern = jl::ns(preset.subgroups[0].pattern);
    } else if (!preset.subgroups.empty()) {
        self.subgroups = @[subgroupDefinition(preset.subgroups[0])];
    }
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<GroupPreset: %@ header='%@'>",
            self.name, self.headerPattern];
}

@end
