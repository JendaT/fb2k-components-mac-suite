#include "Bridge.h"
#include "Services.h"
#import <CoreText/CoreText.h>
#include <algorithm>
#include <cmath>
#include <mutex>
JL_BEGIN
namespace {
constexpr double kNoLimit = 1e6;
NSString* const kEllipsis = @"\u2026";

// The layout that text drawing uses inside, for what the drawing calls don't tell.
struct Layout {
    NSTextStorage* storage;
    NSLayoutManager* manager = [NSLayoutManager new];
    NSTextContainer* container;
    Layout(NSString* s, NSDictionary* attributes, double width, NSUInteger lines, NSLineBreakMode mode)
        : storage([[NSTextStorage alloc] initWithString:s attributes:attributes]), container([[NSTextContainer alloc] initWithSize:NSMakeSize(width, kNoLimit)]) {
        container.lineFragmentPadding = 0;
        container.maximumNumberOfLines = lines;
        container.lineBreakMode = mode;
        [manager addTextContainer:container];
        [storage addLayoutManager:manager];
        [manager ensureLayoutForTextContainer:container];
    }
};

double drawnHeight(NSString* s, NSDictionary* attributes, double width) {
    return [s boundingRectWithSize:NSMakeSize(width, kNoLimit) options:NSStringDrawingUsesLineFragmentOrigin attributes:attributes context:nil].size.height;
}

class MacTextMeasurer final : public TextMeasurer {
public:
    explicit MacTextMeasurer(TailCut cut) : cut_(cut) {}

    // lineHeight: what a layout manager gives a line of this font, also when the text itself has higher ones from other fonts.
    TextMetrics measure(std::string_view text, const Font& font) override {
        @autoreleasepool {
            const Face face = faceOf(font);
            TextMetrics m = face.metrics;
            const NSSize size = [ns(text) sizeWithAttributes:face.attributes];
            m.width = size.width;
            m.height = size.height;
            return m;
        }
    }
    TextSpan span(std::string_view text, const Font& font, std::size_t from, std::size_t to) override {
        @autoreleasepool {
            NSString* s = ns(text);
            if (s.length == 0) return {};
            const CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:s attributes:faceOf(font).attributes]);
            const auto at = [&](std::size_t offset) {
                offset = std::min(offset, text.size());
                while (offset < text.size() && offset > 0 && (static_cast<unsigned char>(text[offset]) & 0xC0) == 0x80) --offset;   // not inside a character
                return CTLineGetOffsetForStringIndex(line, static_cast<CFIndex>(text::utf16Length(text.substr(0, offset))), nullptr);
            };
            const double a = at(from), b = at(to);
            CFRelease(line);
            return {std::min(a, b), std::fabs(b - a)};             // from right to left the end is the smaller one
        }
    }
    std::string truncated(std::string_view text, const Font& font, double maxWidth) override {
        @autoreleasepool {
            NSString* s = ns(text);
            NSUInteger end = 0;
            [s getLineStart:nullptr end:nullptr contentsEnd:&end forRange:NSMakeRange(0, 0)];
            s = [s substringToIndex:end];                          // a box of one line shows no more
            const Face face = faceOf(font);
            if (s.length == 0 || [s sizeWithAttributes:face.attributes].width <= maxWidth) return str(s);
            if (!(maxWidth > 0)) return str(kEllipsis);
            NSUInteger cut = NSNotFound;
            if (cut_ == TailCut::Fitted) {
                cut = cutAt(Layout(s, face.attributes, maxWidth, 1, NSLineBreakByTruncatingTail));
            } else {
                NSMutableParagraphStyle* tail = [NSMutableParagraphStyle new];
                tail.lineBreakMode = NSLineBreakByTruncatingTail;
                NSMutableDictionary* attributes = [face.attributes mutableCopy];
                attributes[NSParagraphStyleAttributeName] = tail;
                cut = cutAt(Layout(s, attributes, maxWidth, 1, NSLineBreakByWordWrapping));
            }
            return cut == NSNotFound ? str(s) : str([[s substringToIndex:cut] stringByAppendingString:kEllipsis]);
        }
    }
    double wrappedHeight(std::string_view text, const Font& font, double width, int maxLines) override {
        @autoreleasepool {
            NSString* s = ns(text);
            NSDictionary* attributes = faceOf(font).attributes;
            width = std::max(width, 1.0);                          // for the system 0 means no limit
            if (maxLines <= 0 || s.length == 0) return drawnHeight(s, attributes, width);
            const Layout layout(s, attributes, width, static_cast<NSUInteger>(maxLines), NSLineBreakByWordWrapping);
            // Line by line: a cut text laid out again may break elsewhere.
            double sum = 0;
            int lines = 0;
            NSUInteger end = 0;
            for (NSUInteger glyph = 0; glyph < layout.manager.numberOfGlyphs && lines < maxLines; ++lines) {
                NSRange glyphs;
                [layout.manager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&glyphs];
                if (glyphs.length == 0) break;
                const NSRange line = [layout.manager characterRangeForGlyphRange:glyphs actualGlyphRange:nil];
                NSString* one = [[s substringWithRange:line] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
                sum += drawnHeight(one, attributes, kNoLimit);
                glyph = NSMaxRange(glyphs);
                end = NSMaxRange(line);
            }
            const bool lastIsEmpty = [NSCharacterSet.newlineCharacterSet characterIsMember:[s characterAtIndex:s.length - 1]];   // one more line
            const bool all = end >= s.length && (lines < maxLines || !lastIsEmpty);
            return all ? drawnHeight(s, attributes, width) : sum;
        }
    }

private:
    struct Face { Font font; NSDictionary* attributes; TextMetrics metrics; };

    static NSUInteger cutAt(const Layout& l) {
        if (l.manager.numberOfGlyphs == 0) return NSNotFound;
        const NSRange gone = [l.manager truncatedGlyphRangeInLineFragmentForGlyphAtIndex:0];
        return gone.location == NSNotFound ? NSNotFound : [l.manager characterIndexForGlyphAtIndex:gone.location];
    }
    Face faceOf(const Font& f) {
        std::lock_guard lock(mutex_);
        if (const auto it = std::ranges::find(faces_, f, &Face::font); it != faces_.end()) return *it;
        NSFont* made = jl::font(f);
        const TextMetrics m{.ascent = made.ascender, .descent = -made.descender, .lineHeight = [[NSLayoutManager new] defaultLineHeightForFont:made], .capHeight = made.capHeight};
        if (faces_.size() >= kMostFaces) faces_.clear();           // text that is fitted to its box asks for ever new sizes
        faces_.push_back({f, @{NSFontAttributeName: made}, m});
        return faces_.back();
    }

    static constexpr std::size_t kMostFaces = 32;
    const TailCut cut_;
    std::mutex mutex_;
    std::vector<Face> faces_;
};
}
std::shared_ptr<TextMeasurer> makeTextMeasurer(TailCut cut) { return std::make_shared<MacTextMeasurer>(cut); }
JL_END
