#pragma once

//
// JLSuiteGuide.h - a component's page in the suite popover: what is new, then
// its guide from the repository's docs/ folder. Part of JLSuitePopover.mm,
// which includes it.
//
// Drawn as text, not as a web page: nothing in a guide can run, its pictures
// come from docs/images/ only, and links open in the browser on a click.
//

#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>

#include <algorithm>
#include <string>
#include <vector>

#import "JLComponentInstaller.h"
#include "jl_markdown_core.h"
#include "jl_suite_core.h"

namespace {

constexpr NSUInteger kGuideMaxText = 512 * 1024;
constexpr NSUInteger kGuideMaxImage = 8 * 1024 * 1024;     // the largest today: 3.8 MB
constexpr NSTimeInterval kGuideKept = 10 * 60;
const CGFloat kGuideFont = 12;

struct GuidePicture {
    std::string file;
    CGFloat width;                  // the room it has
    NSTextAttachment *attachment;
};

NSString *guideString(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

NSFont *guideFont(const jl_dep::MdRun &run, CGFloat size, bool strong) {
    const NSFontWeight weight = run.bold || strong ? NSFontWeightSemibold : NSFontWeightRegular;
    if (run.code) return [NSFont monospacedSystemFontOfSize:size - 1 weight:weight];
    NSFont *font = [NSFont systemFontOfSize:size weight:weight];
    return run.italic ? [[NSFontManager sharedFontManager] convertFont:font toHaveTrait:NSItalicFontMask] : font;
}

void guideAppend(NSMutableAttributedString *out, const jl_dep::MdText &text, CGFloat size, bool strong,
                 NSParagraphStyle *style, NSColor *color = nil) {
    for (const jl_dep::MdRun &run : text) {
        NSMutableDictionary *look = [@{ NSFontAttributeName: guideFont(run, size, strong),
                                        NSForegroundColorAttributeName: color ?: [NSColor labelColor],
                                        NSParagraphStyleAttributeName: style } mutableCopy];
        NSURL *url = run.link.empty() ? nil : [NSURL URLWithString:guideString(run.link)];
        if (url) look[NSLinkAttributeName] = url;
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:guideString(run.text) attributes:look]];
    }
}

void guideEnd(NSMutableAttributedString *out, NSParagraphStyle *style) {
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{
        NSParagraphStyleAttributeName: style, NSFontAttributeName: [NSFont systemFontOfSize:kGuideFont] }]];
}

// A placeholder until the picture is there; its description for VoiceOver
void guidePicture(NSMutableAttributedString *out, const std::string &file, const jl_dep::MdText &description, CGFloat width,
                  NSParagraphStyle *style, std::vector<GuidePicture> &pictures) {
    NSTextAttachment *attachment = [[NSTextAttachment alloc] init];
    attachment.image = [NSImage imageWithSize:NSMakeSize(1, 1) flipped:NO drawingHandler:^BOOL(NSRect) { return YES; }];
    attachment.image.accessibilityDescription = guideString(jl_dep::plainText(description));
    attachment.bounds = NSMakeRect(0, 0, width, 24);
    NSMutableAttributedString *text = [[NSAttributedString attributedStringWithAttachment:attachment] mutableCopy];
    [text addAttributes:@{ NSParagraphStyleAttributeName: style,
                           NSToolTipAttributeName: attachment.image.accessibilityDescription } range:NSMakeRange(0, text.length)];
    [out appendAttributedString:text];
    pictures.push_back({ file, width, attachment });
}

NSMutableParagraphStyle *guideStyle(CGFloat before, CGFloat after) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.paragraphSpacingBefore = before;
    style.paragraphSpacing = after;
    style.lineSpacing = 1.5;
    return style;
}

void guideTable(NSMutableAttributedString *out, const jl_dep::MdBlock &block, CGFloat width, std::vector<GuidePicture> &pictures) {
    const NSInteger columns = static_cast<NSInteger>(block.rows.front().size());
    // Columns by their longest text, none below its share of a third
    std::vector<double> room(columns, 1);
    for (const auto &row : block.rows) {
        for (NSInteger c = 0; c < columns; c++) {
            const double length = row[c].image.empty() ? static_cast<double>(jl_dep::plainText(row[c].text).size()) : 60;
            room[c] = std::max(room[c], std::min(length, 60.0));
        }
    }
    double sum = 0;
    for (double r : room) sum += r;
    NSTextTable *table = [[NSTextTable alloc] init];
    table.numberOfColumns = columns;
    table.collapsesBorders = YES;
    table.layoutAlgorithm = NSTextTableFixedLayoutAlgorithm;
    NSInteger r = 0;
    for (const auto &row : block.rows) {
        for (NSInteger c = 0; c < columns; c++) {
            const CGFloat share = 100 * (room[c] / sum * 2 / 3 + 1.0 / columns / 3);
            NSTextTableBlock *cell = [[NSTextTableBlock alloc] initWithTable:table startingRow:r rowSpan:1 startingColumn:c columnSpan:1];
            [cell setValue:share type:NSTextBlockPercentageValueType forDimension:NSTextBlockWidth];
            [cell setWidth:5 type:NSTextBlockAbsoluteValueType forLayer:NSTextBlockPadding];
            [cell setWidth:1 type:NSTextBlockAbsoluteValueType forLayer:NSTextBlockBorder];
            [cell setBorderColor:[NSColor separatorColor]];
            cell.verticalAlignment = NSTextBlockTopAlignment;
            NSMutableParagraphStyle *style = guideStyle(0, 0);
            style.textBlocks = @[ cell ];
            if (!row[c].image.empty()) guidePicture(out, row[c].image, row[c].text, width * share / 100 - 14, style, pictures);
            else guideAppend(out, row[c].text, kGuideFont - 1, r == 0, style);
            guideEnd(out, style);
        }
        r++;
    }
    // Ends the table
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{
        NSParagraphStyleAttributeName: guideStyle(0, 0), NSFontAttributeName: [NSFont systemFontOfSize:5] }]];
}

void guideDraw(NSMutableAttributedString *out, const std::vector<jl_dep::MdBlock> &blocks, CGFloat width,
               std::vector<GuidePicture> &pictures) {
    using jl_dep::MdKind;
    for (const jl_dep::MdBlock &b : blocks) {
        switch (b.kind) {
            case MdKind::Heading: {
                const CGFloat size = b.level <= 2 ? kGuideFont + 3 : b.level == 3 ? kGuideFont + 1 : kGuideFont;
                NSParagraphStyle *style = guideStyle(out.length ? (b.level <= 2 ? 12 : 8) : 0, 4);
                guideAppend(out, b.text, size, true, style);
                guideEnd(out, style);
                break;
            }
            case MdKind::Paragraph: {
                NSParagraphStyle *style = guideStyle(0, 7);
                guideAppend(out, b.text, kGuideFont, false, style);
                guideEnd(out, style);
                break;
            }
            case MdKind::Item: {
                NSMutableParagraphStyle *style = guideStyle(0, 4);
                const CGFloat indent = 14 + 14 * b.level + (b.marker.empty() ? 0 : 6);
                style.firstLineHeadIndent = 14 * b.level;
                style.headIndent = indent;
                style.tabStops = @[ [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:indent options:@{}] ];
                jl_dep::MdRun mark;
                mark.text = (b.marker.empty() ? std::string("\xE2\x80\xA2") : b.marker) + "\t";
                guideAppend(out, { mark }, kGuideFont, false, style, [NSColor secondaryLabelColor]);
                guideAppend(out, b.text, kGuideFont, false, style);
                guideEnd(out, style);
                break;
            }
            case MdKind::Code: {
                NSMutableParagraphStyle *style = guideStyle(0, 0);
                NSTextBlock *box = [[NSTextBlock alloc] init];
                box.backgroundColor = [NSColor quaternaryLabelColor];
                // Without a width of its own the box can be laid out one letter wide
                [box setContentWidth:width - 14 type:NSTextBlockAbsoluteValueType];
                [box setWidth:7 type:NSTextBlockAbsoluteValueType forLayer:NSTextBlockPadding];
                [box setWidth:8 type:NSTextBlockAbsoluteValueType forLayer:NSTextBlockMargin edge:NSRectEdgeMaxY];
                style.textBlocks = @[ box ];
                jl_dep::MdRun code;
                code.code = true;
                code.text = b.code;
                while (!code.text.empty() && code.text.back() == '\n') code.text.pop_back();
                guideAppend(out, { code }, kGuideFont, false, style);
                guideEnd(out, style);
                break;
            }
            case MdKind::Table:
                guideTable(out, b, width, pictures);
                break;
            case MdKind::Image: {
                NSParagraphStyle *style = guideStyle(2, 9);
                guidePicture(out, b.image, b.text, width, style, pictures);
                guideEnd(out, style);
                break;
            }
            case MdKind::Rule:
                break;              // the headings after one are enough here
        }
    }
}

void guideHeading(NSMutableAttributedString *out, const std::string &text) {
    jl_dep::MdBlock block;
    block.kind = jl_dep::MdKind::Heading;
    block.level = 2;
    jl_dep::MdRun run;
    run.text = text;
    block.text = { run };
    std::vector<GuidePicture> none;
    guideDraw(out, { block }, 0, none);
}

void guideNote(NSMutableAttributedString *out, NSString *text) {
    jl_dep::MdRun run;
    run.text = text.UTF8String ?: "";
    NSParagraphStyle *style = guideStyle(out.length ? 8 : 0, 6);
    guideAppend(out, { run }, kGuideFont, false, style, [NSColor secondaryLabelColor]);
    guideEnd(out, style);
}

// Decoded at the size it is drawn, and never a picture of absurd dimensions
NSImage *guideImage(NSData *data, CGFloat width) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    if (!source) return nil;
    NSDictionary *facts = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
    const double w = [facts[(__bridge NSString *)kCGImagePropertyPixelWidth] doubleValue];
    const double h = [facts[(__bridge NSString *)kCGImagePropertyPixelHeight] doubleValue];
    NSImage *image = nil;
    if (w >= 1 && h >= 1 && w <= 12000 && h <= 12000) {
        // The guides' pictures are taken on 2x displays
        const double shown = std::min<double>(width, w / 2);
        const double pixels = std::ceil(2 * shown * std::max(1.0, h / w));
        CGImageRef small = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge NSString *)kCGImageSourceShouldCacheImmediately: @YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(pixels) });
        if (small) {
            image = [[NSImage alloc] initWithCGImage:small size:NSMakeSize(shown, shown * h / w)];
            CGImageRelease(small);
        }
    }
    CFRelease(source);
    return image;
}

} // namespace

// ---------------------------------------------------------------------------

@interface JLSuiteGuide : NSObject <NSTextViewDelegate>
@property (nonatomic, readonly) NSScrollView *view;
@property (nonatomic, readonly) BOOL loading;
@property (nonatomic, readonly) NSTextView *text;
@property (nonatomic, copy) void (^changed)(void);
- (instancetype)initWithWidth:(CGFloat)width;
// `reader` is used for this page alone, and cancelled with it
- (void)show:(const jl_dep::SuiteItem &)item
       notes:(const std::vector<jl_dep::SuiteNotes> &)notes
      update:(BOOL)update
      reader:(JLComponentInstaller *)reader
  repository:(NSString *)repository;
- (void)stop;
@end

@implementation JLSuiteGuide {
    NSTextView *_text;
    CGFloat _width;                 // of the text
    JLComponentInstaller *_reader;
    NSUInteger _page;               // answers for an earlier page are dropped
    std::vector<GuidePicture> _pictures;
}

// Guides read in the last minutes: component -> { text, date }
+ (NSMutableDictionary<NSString *, NSArray *> *)kept {
    static NSMutableDictionary *kept;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ kept = [NSMutableDictionary dictionary]; });
    return kept;
}

+ (NSCache<NSString *, NSImage *> *)images {
    static NSCache *images;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        images = [[NSCache alloc] init];
        images.countLimit = 24;
    });
    return images;
}

- (instancetype)initWithWidth:(CGFloat)width {
    if ((self = [super init])) {
        _view = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, width, 100)];
        _view.drawsBackground = NO;
        _view.hasVerticalScroller = YES;
        _view.autohidesScrollers = YES;
        _view.scrollerStyle = NSScrollerStyleOverlay;
        // TextKit 1: tables need it
        _text = [NSTextView textViewUsingTextLayoutManager:NO];
        _text.frame = NSMakeRect(0, 0, width, 100);
        _text.minSize = NSMakeSize(width, 0);
        _text.maxSize = NSMakeSize(width, CGFLOAT_MAX);
        _text.verticallyResizable = YES;
        _text.horizontallyResizable = NO;
        _text.textContainerInset = NSMakeSize(9, 4);
        _text.editable = NO;
        _text.selectable = YES;
        _text.drawsBackground = NO;
        _text.delegate = self;
        _text.linkTextAttributes = @{ NSForegroundColorAttributeName: [NSColor linkColor],
                                      NSCursorAttributeName: [NSCursor pointingHandCursor] };
        _text.textContainer.widthTracksTextView = YES;
        _view.documentView = _text;
        _width = width - 2 * (9 + _text.textContainer.lineFragmentPadding);
    }
    return self;
}

- (void)dealloc {
    [_reader cancel];
}

- (void)stop {
    _page++;
    [_reader cancel];
    _reader = nil;
    _loading = NO;
}

- (void)show:(const jl_dep::SuiteItem &)item
       notes:(const std::vector<jl_dep::SuiteNotes> &)notes
      update:(BOOL)update
      reader:(JLComponentInstaller *)reader
  repository:(NSString *)repository {
    [self stop];
    _reader = reader;
    const std::string repo = repository.UTF8String;
    NSMutableAttributedString *news = [[NSMutableAttributedString alloc] init];
    std::vector<GuidePicture> none;
    for (const jl_dep::SuiteNotes &n : notes) {
        const auto blocks = jl_dep::notesBlocks(n.markdown, repo);
        if (blocks.empty()) continue;
        guideHeading(news, "New in " + jl_dep::toString(n.version));
        guideDraw(news, blocks, _width, none);
    }
    NSString *component = guideString(item.component);
    NSString *file = guideString(jl_dep::guideFile(item.component));
    NSArray *kept = [JLSuiteGuide kept][component];
    if (kept && -[kept[1] timeIntervalSinceNow] < kGuideKept) {
        [self fill:kept[0] news:news update:update problem:nil repository:repo];
        return;
    }
    [self fill:nil news:news update:update problem:@"Loading the guide\u2026" repository:repo];
    _loading = YES;
    const NSUInteger page = _page;
    __weak JLSuiteGuide *weakSelf = self;
    [reader readGuideFile:file limit:kGuideMaxText done:^(NSData *data, BOOL missing, NSString *error) {
        JLSuiteGuide *me = weakSelf;
        if (!me || page != me->_page) return;
        me->_loading = NO;
        NSString *guide = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        NSString *problem = nil;
        if (guide) [JLSuiteGuide kept][component] = @[ guide, [NSDate date] ];
        else if (missing) problem = @"There is no guide for this component yet.";
        else problem = [NSString stringWithFormat:@"The guide could not be loaded. %@", error ?: @""];
        [me fill:guide news:news update:update problem:problem repository:repo];
        if (me.changed) me.changed();
    }];
}

// What is new comes first when there is an update to decide on, else last
- (void)fill:(NSString *)guide news:(NSAttributedString *)news update:(BOOL)update problem:(NSString *)problem
  repository:(const std::string &)repo {
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    _pictures.clear();
    if (update) [out appendAttributedString:news];
    if (guide) {
        if (out.length) guideHeading(out, "Guide");
        guideDraw(out, jl_dep::guideBlocks(guide.UTF8String ?: "", repo), _width, _pictures);
    } else if (problem) {
        guideNote(out, problem);
    }
    if (!update && (guide || problem)) [out appendAttributedString:news];
    const NSPoint at = _view.contentView.bounds.origin;
    [_text.textStorage setAttributedString:out];
    // Text that arrives below what is being read leaves it in place
    [_view.contentView scrollToPoint:update ? at : NSZeroPoint];
    [_view reflectScrolledClipView:_view.contentView];
    [self loadPicture:0 page:_page];
}

// One after another, from the top
- (void)loadPicture:(size_t)index page:(NSUInteger)page {
    if (page != _page || index >= _pictures.size()) return;
    const GuidePicture picture = _pictures[index];
    NSString *key = [NSString stringWithFormat:@"%s@%.0f", picture.file.c_str(), picture.width];
    NSImage *had = [[JLSuiteGuide images] objectForKey:key];
    if (had) {
        [self place:had in:picture];
        [self loadPicture:index + 1 page:page];
        return;
    }
    __weak JLSuiteGuide *weakSelf = self;
    [_reader readGuideFile:[@"images/" stringByAppendingString:guideString(picture.file)] limit:kGuideMaxImage
                      done:^(NSData *data, BOOL, NSString *) {
        if (!weakSelf || page != weakSelf.page) return;
        const CGFloat width = picture.width;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSImage *image = data ? guideImage(data, width) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                JLSuiteGuide *me = weakSelf;
                if (!me || page != me->_page) return;
                if (image) {
                    [[JLSuiteGuide images] setObject:image forKey:key];
                    [me place:image in:picture];
                }
                [me loadPicture:index + 1 page:page];
            });
        });
    }];
}

- (NSUInteger)page {
    return _page;
}

- (void)place:(NSImage *)image in:(const GuidePicture &)picture {
    NSTextStorage *storage = _text.textStorage;
    NSTextAttachment *attachment = picture.attachment;
    __block NSRange range = NSMakeRange(NSNotFound, 0);
    [storage enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0, storage.length) options:0
                     usingBlock:^(id value, NSRange r, BOOL *stop) {
        if (value != attachment) return;
        range = r;
        *stop = YES;
    }];
    if (range.location == NSNotFound) return;
    // A picture that grows above what is being read must not move it
    NSLayoutManager *layout = _text.layoutManager;
    [layout ensureLayoutForTextContainer:_text.textContainer];
    const NSPoint at = _view.contentView.bounds.origin;
    const CGFloat before = _text.frame.size.height;
    const NSRange glyphs = [layout glyphRangeForCharacterRange:range actualCharacterRange:nullptr];
    const CGFloat top = [layout boundingRectForGlyphRange:glyphs inTextContainer:_text.textContainer].origin.y;
    image.accessibilityDescription = attachment.image.accessibilityDescription;
    attachment.image = image;
    attachment.bounds = NSMakeRect(0, 0, image.size.width, image.size.height);
    [storage edited:NSTextStorageEditedAttributes range:range changeInLength:0];
    [layout ensureLayoutForTextContainer:_text.textContainer];
    [_text sizeToFit];
    if (top < at.y) {
        [_view.contentView scrollToPoint:NSMakePoint(at.x, at.y + _text.frame.size.height - before)];
        [_view reflectScrolledClipView:_view.contentView];
    }
}

- (BOOL)textView:(NSTextView *)view clickedOnLink:(id)link atIndex:(NSUInteger)index {
    NSURL *url = [link isKindOfClass:[NSURL class]] ? link : nil;
    if ([url.scheme isEqualToString:@"https"]) [[NSWorkspace sharedWorkspace] openURL:url];
    return YES;
}

@end
