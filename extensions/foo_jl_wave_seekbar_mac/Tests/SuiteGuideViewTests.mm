//
//  SuiteGuideViewTests.mm
//  foo_wave_seekbar_mac
//
//  A component's page in the suite popover as it is laid out
//  (shared/jl_dependency/JLSuiteGuide.h): every guide in docs/ at the
//  popover's width. With a folder as argument, also a picture of each code
//  example, to look at.
//

// TEST_LIBS: -framework Cocoa -framework ImageIO
#include "TestSupport.h"
#define JL_DEPENDENCY_PREFIX WaveSeekGuideTest
#include "../../../shared/jl_dependency/JLComponentInstaller.mm"
#include "../../../shared/jl_dependency/JLSuiteGuide.h"

#include <filesystem>
#include <fstream>
#include <sstream>

using namespace jl_dep;

namespace {

const char *const kRepo = "JendaT/fb2k-components-mac-suite";
const CGFloat kWidth = 474;

std::string read(const std::filesystem::path &path) {
    std::ifstream in(path);
    std::stringstream all;
    all << in.rdbuf();
    return all.str();
}

struct Laid {
    NSTextView *view;
    NSInteger code = 0, broken = 0;     // lines of examples, and those that had room but were wrapped
};

// Laid out as in JLSuiteGuide
Laid layOut(const std::vector<MdBlock> &blocks) {
    Laid laid;
    NSTextView *view = [NSTextView textViewUsingTextLayoutManager:NO];
    view.frame = NSMakeRect(0, 0, kWidth + 28, 100);
    view.textContainerInset = NSMakeSize(9, 4);
    view.textContainer.widthTracksTextView = YES;
    std::vector<GuidePicture> pictures;
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    guideDraw(out, blocks, kWidth, pictures);
    [view.textStorage setAttributedString:out];
    NSLayoutManager *layout = view.layoutManager;
    [layout ensureLayoutForTextContainer:view.textContainer];
    [view sizeToFit];
    laid.view = view;

    NSUInteger at = 0;
    while (at < out.length) {
        const NSRange line = [out.string lineRangeForRange:NSMakeRange(at, 0)];
        at = NSMaxRange(line);
        NSParagraphStyle *style = [out attribute:NSParagraphStyleAttributeName atIndex:line.location effectiveRange:nil];
        if (!style.textBlocks.count || [style.textBlocks[0] isKindOfClass:[NSTextTableBlock class]]) continue;
        laid.code++;
        const CGFloat natural = [out attributedSubstringFromRange:line].size.width;
        __block NSInteger rows = 0;
        [layout enumerateLineFragmentsForGlyphRange:[layout glyphRangeForCharacterRange:line actualCharacterRange:nullptr]
                                         usingBlock:^(NSRect, NSRect, NSTextContainer *, NSRange, BOOL *) { rows++; }];
        if (rows > std::ceil(natural / (kWidth - 20)) + 1 || (natural < kWidth - 20 && rows > 1)) laid.broken++;
    }
    return laid;
}

void picture(const Laid &laid, NSString *path) {
    NSTextView *v = laid.view;
    v.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    v.backgroundColor = [NSColor windowBackgroundColor];
    NSBitmapImageRep *rep = [v bitmapImageRepForCachingDisplayInRect:v.bounds];
    [v cacheDisplayInRect:v.bounds toBitmapImageRep:rep];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

}  // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        const Laid small = layOut(parseMarkdown("Text\n\n```\nalbumart_ext type=front\nsplitter horizontal\n\n  simplaylist\n```\n\nMore\n", kRepo));
        CHECK(small.code == 4, "the example's four lines");
        CHECK(small.broken == 0, "a short line of an example stays whole");
        NSInteger examples = 0;
        for (const auto &file : std::filesystem::directory_iterator(std::filesystem::path(__FILE__).parent_path() / "../../../docs")) {
            if (file.path().extension() != ".md") continue;
            const Laid laid = layOut(guideBlocks(read(file.path()), kRepo));
            examples += laid.code;
            CHECK(laid.broken == 0, file.path().filename().c_str());
            if (argc > 1) picture(laid, [NSString stringWithFormat:@"%s/%s.png", argv[1], file.path().stem().c_str()]);
        }
        CHECK(examples > 50, "the guides have examples");
    }
    return testsupport::summarize("SuiteGuideViewTests");
}
