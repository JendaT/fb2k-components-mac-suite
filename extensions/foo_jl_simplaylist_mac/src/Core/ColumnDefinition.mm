//
//  ColumnDefinition.mm
//  foo_simplaylist_mac
//

#import "ColumnDefinition.h"

#include "Bridge.h"

using columns::Alignment;
using columns::ColumnPtr;
using columns::Columns;
using columns::Kind;
using columns::Presentation;

NSString *const ColumnIdPrefixBuiltin = @(columns::kBuiltinPrefix);
NSString *const ColumnIdPrefixSDK = @(columns::kSdkPrefix);
NSString *const ColumnIdPrefixCustom = @(columns::kCustomPrefix);
NSString *const ColumnIdPrefixLegacy = @(columns::kLegacyPrefix);

static_assert(ColumnAlignmentLeft == (NSInteger)Alignment::Left && ColumnAlignmentCenter == (NSInteger)Alignment::Center &&
              ColumnAlignmentRight == (NSInteger)Alignment::Right);
static_assert(ColumnKindTitleFormat == (NSInteger)Kind::TitleFormat && ColumnKindQueuePosition == (NSInteger)Kind::QueuePosition);
static_assert(ColumnSetList == (NSInteger)columns::Set::List && ColumnSetRows == (NSInteger)columns::Set::Rows);
static_assert(ColumnPresentationDefault == (NSInteger)Presentation::Default && ColumnPresentationTitle == (NSInteger)Presentation::Title &&
              ColumnPresentationCredit == (NSInteger)Presentation::Credit && ColumnPresentationDuration == (NSInteger)Presentation::Duration &&
              ColumnPresentationNumber == (NSInteger)Presentation::Number && ColumnPresentationMetadata == (NSInteger)Presentation::Metadata &&
              ColumnPresentationSampleRate == (NSInteger)Presentation::SampleRate &&
              ColumnPresentationMusicalKey == (NSInteger)Presentation::MusicalKey);

static NSUInteger indexOrNotFound(std::optional<std::size_t> index) { return index ? (NSUInteger)*index : NSNotFound; }

// Cells and headers read the texts per frame, so they are kept as strings beside the core object.
@implementation ColumnDefinition {
@public
    ColumnPtr _core;
}

- (instancetype)init {
    return [self initWithCore:std::make_shared<columns::Column>()];
}

- (instancetype)initWithCore:(ColumnPtr)core {
    self = [super init];
    if (self) {
        _core = std::move(core);
        _identifier = _core->id().empty() ? nil : jl::ns(_core->id());
        _shortHeading = _core->shortHeading() ? @(_core->shortHeading()) : nil;
        _name = jl::ns(_core->name);
        _pattern = jl::ns(_core->pattern());
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    ColumnDefinition *copy = [[ColumnDefinition allocWithZone:zone] initWithCore:columns::copied(_core)];
    copy->_name = _name;
    copy->_pattern = _pattern;
    return copy;
}

- (void)setIdentifier:(NSString *)identifier {
    _identifier = [identifier copy];
    _core->setId(jl::str(identifier));
    _shortHeading = _core->shortHeading() ? @(_core->shortHeading()) : nil;
}

- (void)setName:(NSString *)name {
    _name = [name copy];
    _core->name = jl::str(name);
}

- (void)setPattern:(NSString *)pattern {
    _pattern = [pattern copy];
    _core->setPattern(jl::str(pattern));
}

- (ColumnPresentation)presentation { return (ColumnPresentation)_core->presentation(); }
- (ColumnKind)kind { return (ColumnKind)_core->kind(); }
- (CGFloat)width { return _core->width; }
- (void)setWidth:(CGFloat)width { _core->width = width; }
- (ColumnAlignment)alignment { return (ColumnAlignment)_core->alignment; }
- (void)setAlignment:(ColumnAlignment)alignment { _core->alignment = (Alignment)alignment; }
- (BOOL)autoResize { return _core->stretch; }
- (void)setAutoResize:(BOOL)autoResize { _core->stretch = autoResize; }
- (BOOL)hidden { return _core->hidden; }
- (void)setHidden:(BOOL)hidden { _core->hidden = hidden; }

- (NSString *)displayValue:(NSString *)value {
    const std::optional<std::string> shown = _core->displayValue(jl::str(value));
    return shown ? jl::ns(*shown) : value;
}

- (NSString *)rowsDisplayValue:(NSString *)value {
    const std::optional<std::string> shown = _core->rowsDisplayValue(jl::str(value));
    return shown ? jl::ns(*shown) : value;
}

+ (instancetype)columnWithName:(NSString *)name
                       pattern:(NSString *)pattern
                         width:(CGFloat)width
                     alignment:(ColumnAlignment)alignment {
    return [self columnWithName:name pattern:pattern width:width alignment:alignment autoResize:NO];
}

+ (instancetype)columnWithName:(NSString *)name
                       pattern:(NSString *)pattern
                         width:(CGFloat)width
                     alignment:(ColumnAlignment)alignment
                    autoResize:(BOOL)autoResize {
    ColumnDefinition *col = [[ColumnDefinition alloc] init];
    col.name = name;
    col.pattern = pattern;
    col.width = width;
    col.alignment = alignment;
    col.autoResize = autoResize;
    return col;
}

+ (NSArray<ColumnDefinition *> *)availableColumnTemplates {
    return columnDefinitions(columns::templates());
}

+ (NSArray<ColumnDefinition *> *)defaultRowsColumns {
    return columnDefinitions(columns::defaultRowsColumns());
}

+ (BOOL)showsQueuePosition:(nullable NSArray<ColumnDefinition *> *)columns {
    return columns::showsQueuePosition(coreColumns(columns));
}

+ (BOOL)rowsSizesToText:(NSArray<ColumnDefinition *> *)columns {
    return columns::rowsSizesToText(coreColumns(columns));
}

+ (NSArray<ColumnDefinition *> *)rowsAlwaysShownColumns {
    return columnDefinitions(columns::rowsAlwaysShownColumns());
}

#pragma mark - Pure transforms

+ (NSArray<ColumnDefinition *> *)shownColumns:(NSArray<ColumnDefinition *> *)layout {
    return columnDefinitions(columns::shown(coreColumns(layout)), layout);
}

+ (NSArray<ColumnDefinition *> *)columns:(NSArray<ColumnDefinition *> *)layout
                            movingColumn:(ColumnDefinition *)moved
                                  before:(nullable ColumnDefinition *)before {
    const std::optional<Columns> changed = columns::moving(coreColumns(layout), coreColumn(moved), before ? coreColumn(before) : nullptr);
    return changed ? columnDefinitions(*changed, layout) : layout;
}

+ (NSUInteger)indexOfColumnForChooserItem:(ColumnDefinition *)item
                                inColumns:(NSArray<ColumnDefinition *> *)columns
                                 allItems:(NSArray<ColumnDefinition *> *)items {
    return indexOrNotFound(columns::indexForChooserItem(coreColumn(item), coreColumns(columns), coreColumns(items)));
}

+ (NSArray<ColumnDefinition *> *)chooserItemsOfSet:(ColumnSet)set
                                        components:(NSArray<ColumnDefinition *> *)components
                                            custom:(NSArray<ColumnDefinition *> *)custom {
    return columnDefinitions(columns::chooserItems((columns::Set)set, coreColumns(components), coreColumns(custom)),
                             [components arrayByAddingObjectsFromArray:custom]);
}

+ (nullable NSArray<ColumnDefinition *> *)layout:(NSArray<ColumnDefinition *> *)layout
                                    togglingItem:(ColumnDefinition *)item
                                        allItems:(NSArray<ColumnDefinition *> *)items
                                           ofSet:(ColumnSet)set {
    const std::optional<Columns> changed =
        columns::toggling(coreColumns(layout), coreColumn(item), coreColumns(items), (columns::Set)set);
    return changed ? columnDefinitions(*changed, layout) : nil;
}

+ (NSUInteger)indexOfColumn:(ColumnDefinition *)column inColumns:(NSArray<ColumnDefinition *> *)columns {
    return indexOrNotFound(columns::indexOf(*coreColumn(column), coreColumns(columns)));
}

+ (BOOL)canToggleChooserItem:(ColumnDefinition *)item
                   inColumns:(NSArray<ColumnDefinition *> *)columns
                    allItems:(NSArray<ColumnDefinition *> *)items {
    return columns::canToggle(coreColumn(item), coreColumns(columns), coreColumns(items));
}

+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString {
    return [self parseColumnsJSON:jsonString skippedEntries:NULL];
}

+ (nullable NSArray<ColumnDefinition *> *)parseColumnsJSON:(nullable NSString *)jsonString
                                            skippedEntries:(nullable NSUInteger *)outSkipped {
    const columns::Parsed parsed = columns::parse(jl::str(jsonString));
    if (outSkipped) *outSkipped = parsed.skipped;
    return parsed.columns ? columnDefinitions(*parsed.columns) : nil;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<Column: %@ id=%@ pattern='%@' width=%.0f>",
            self.name, self.identifier, self.pattern, self.width];
}

@end

const ColumnPtr &coreColumn(ColumnDefinition *column) { return column->_core; }

Columns coreColumns(NSArray<ColumnDefinition *> *columns) {
    Columns out;
    out.reserve(columns.count);
    for (ColumnDefinition *column in columns) out.push_back(column->_core);
    return out;
}

NSArray<ColumnDefinition *> *columnDefinitions(const Columns &columns, NSArray<ColumnDefinition *> *known) {
    NSMutableArray<ColumnDefinition *> *out = [NSMutableArray arrayWithCapacity:columns.size()];
    for (const ColumnPtr &column : columns) {
        ColumnDefinition *shows = nil;
        for (ColumnDefinition *each in known) {
            if (each->_core != column) continue;
            shows = each;
            break;
        }
        [out addObject:shows ?: [[ColumnDefinition alloc] initWithCore:column]];
    }
    return out;
}

bool canBeStored(NSArray<ColumnDefinition *> *columns) {
    for (ColumnDefinition *column in columns) {
        for (NSString *text : {column.identifier, column.name, column.pattern}) {
            if (text && ![text canBeConvertedToEncoding:NSUTF8StringEncoding]) return false;
        }
    }
    return true;
}
