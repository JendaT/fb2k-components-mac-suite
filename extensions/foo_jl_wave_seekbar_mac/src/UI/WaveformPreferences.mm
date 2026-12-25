//
//  WaveformPreferences.mm
//  foo_wave_seekbar_mac
//
//  Preferences page for waveform seekbar configuration
//

#import "WaveformPreferences.h"
#include "../fb2k_sdk.h"
#include "../../../../shared/jl_beatgrid_api.h"
#import "../Integration/BpmDependency.h"
#include "../Core/WaveformConfig.h"
#include "../Core/ConfigHelper.h"
#include "DesignSettings.h"
#include "../Core/WaveformThemes.h"
#include "../Core/WaveformService.h"
#include "../Core/WaveformColorMap.h"
#include "../Core/GradientBandTable.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"
#include <algorithm>

// Flipped view for top-to-bottom layout (unique class name per extension)
@interface WaveformFlippedView : NSView
@end
@implementation WaveformFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {
// Columns of cards, Cache across the bottom. Two: Appearance, Scales and
// Zoom on the left, Overlays and Played part on the right. Three, when the
// panel is wide enough: Appearance | Overlays | Played part, Scales, Zoom.
const CGFloat kMargin = 20.0;
const CGFloat kColumnGap = 16.0;
const CGFloat kColumnWidth = 302.0;
CGFloat pageWidth(int columns) {
    return 2 * kMargin + columns * kColumnWidth + (columns - 1) * kColumnGap;
}
const CGFloat kCardGap = 16.0;
const CGFloat kCardPad = 14.0;
const CGFloat kRowGap = 12.0;
const CGFloat kHintIndent = 20.0;   // under a checkbox's title
}

@interface WaveformPreferences () {
    WaveformFlippedView *_page;
    int _columns;                               // as built: 2, or 3 in a wide panel

    // What draws the seekbar: Classic, or a category of GPU designs
    NSPopUpButton *_categoryPopup;
    NSPopUpButton *_designPopup;
    NSPopUpButton *_qualityPopup;
    NSMutableArray<NSSlider *> *_paramSliders;       // the design's, in its order (tag)
    NSMutableArray<NSTextField *> *_paramLabels;     // their values

    // Appearance
    NSPopUpButton *_stylePopup;
    NSTextField *_styleHint;
    NSPopUpButton *_bodyTintPopup;
    NSPopUpButton *_gradientBandsPopup;
    NSPopUpButton *_channelsPopup;
    NSPopUpButton *_themePopup;
    NSPopUpButton *_colorModePopup;
    NSColorWell *_waveColorLightWell;
    NSColorWell *_bgColorLightWell;
    NSColorWell *_waveColorDarkWell;
    NSColorWell *_bgColorDarkWell;
    // Played part
    NSButton *_shadePlayedCheckbox;
    NSSlider *_playedDimmingSlider;
    NSTextField *_playedDimmingLabel;
    NSPopUpButton *_cursorEffectPopup;
    NSButton *_bpmSyncCheckbox;
    NSButton *_glassBackgroundCheckbox;

    // Overlays
    NSPopUpButton *_textSizePopup;
    NSButton *_readoutCheckbox;
    NSPopUpButton *_readoutPositionPopup;
    NSButton *_cursorTimeCheckbox;
    NSPopUpButton *_summaryPopup;
    NSButton *_clipMarkersCheckbox;
    NSSlider *_clipMarkerOpacitySlider;
    NSTextField *_clipMarkerOpacityLabel;
    NSButton *_phraseMarkersCheckbox;
    NSPopUpButton *_phraseLengthPopup;
    NSButton *_phraseColoursCheckbox;
    NSButton *_phraseFollowCheckbox;
    NSPopUpButton *_controlsPopup;
    NSPopUpButton *_mixerBufferPopup;
    NSButton *_lockRelativeCheckbox;
    NSPopUpButton *_zoomFollowPopup;
    BOOL _haveBeatGrids;                        // BPM Analyzer installed

    // Scales
    NSButton *_timeRulerCheckbox;
    NSButton *_levelScaleCheckbox;

    // Zoom
    NSButton *_zoomCheckbox;
    NSButton *_zoomDetailCheckbox;

    // Cache
    NSTextField *_cacheSizeField;
    NSTextField *_retentionField;
    NSTextField *_cacheStatusLabel;
    NSButton *_clearCacheButton;
    NSButton *_clearMissingButton;
}

@end

// Clear Missing Files runs in the background and may outlive the page that
// started it (the page is rebuilt when the panel widens, and made anew when
// it is shown again): its result goes to the page showing then.
// Main thread only.
static bool s_clearingMissing = false;
static __weak WaveformPreferences *s_currentPage = nil;

// Bytes as the cache status shows them
static NSString *formatCacheBytes(size_t bytes) {
    if (bytes < 1024 * 1024) {
        return [NSString stringWithFormat:@"%.0f KB", bytes / 1024.0];
    }
    return [NSString stringWithFormat:@"%.1f MB", bytes / (1024.0 * 1024.0)];
}

@implementation WaveformPreferences

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    return self;
}

- (NSString *)preferencesTitle {
    return @"Waveform Seekbar";
}

- (void)loadView {
    // The page scrolls when the preferences window is shorter than it
    _page = [[WaveformFlippedView alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 600)];
    _page.autoresizingMask = 0;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 600)];
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = _page;
    self.view = scrollView;

    // Allow transparent colors (alpha slider in the color panel)
    [NSColor setIgnoresAlpha:NO];
    [NSColorPanel sharedColorPanel].showsAlpha = YES;

    s_currentPage = self;
    [self buildUIColumns:2];
    [self loadSettings];
}

// A third column when the panel is wide enough for it: the page is built
// again (controls keep no state of their own; settings load back in)
- (void)viewDidLayout {
    [super viewDidLayout];
    const int columns = self.view.bounds.size.width >= pageWidth(3) ? 3 : 2;
    if (columns == _columns) return;
    for (NSView *view in [_page.subviews copy]) [view removeFromSuperview];
    [self buildUIColumns:columns];
    [self loadSettings];
}

#pragma mark - Layout helpers

// A card's box goes in behind controls already laid out from `top` to `bottom`
- (CGFloat)closeCardAtX:(CGFloat)x top:(CGFloat)top bottom:(CGFloat)bottom width:(CGFloat)width {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(x, top, width, bottom + kCardPad - top)];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 8.0;
    box.borderWidth = 1.0;
    box.borderColor = [NSColor separatorColor];
    box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:0.035];
    [_page addSubview:box positioned:NSWindowBelow relativeTo:nil];
    return NSMaxY(box.frame);
}

- (CGFloat)addCardTitle:(NSString *)title x:(CGFloat)x y:(CGFloat)y {
    NSTextField *label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [label sizeToFit];
    label.frameOrigin = NSMakePoint(x, y);
    [_page addSubview:label];
    return y + label.frame.size.height + 10;
}

- (CGFloat)addHeading:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.frame = NSMakeRect(x, y, width, 17);
    [_page addSubview:label];
    return y + 21;
}

// One-line description, wrapped to the width; `lines` reserves height for
// text that changes
- (NSTextField *)addHint:(NSString *)text x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width lines:(int)lines {
    NSTextField *hint = [NSTextField wrappingLabelWithString:text];
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = [NSColor secondaryLabelColor];
    hint.preferredMaxLayoutWidth = width;
    CGFloat height = [hint.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height;
    height = std::max(height, (CGFloat)lines * 14.0);
    hint.frame = NSMakeRect(x, *y, width, height);
    [_page addSubview:hint];
    *y += height;
    return hint;
}

- (NSPopUpButton *)addPopup:(NSArray<NSString *> *)titles action:(SEL)action x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x - 2, *y, width + 4, 26) pullsDown:NO];
    [popup addItemsWithTitles:titles];
    popup.target = self;
    popup.action = action;
    [_page addSubview:popup];
    *y += 30;
    return popup;
}

- (NSButton *)addCheckbox:(NSString *)title hint:(NSString *)hint x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    NSButton *box = [NSButton checkboxWithTitle:title target:self action:@selector(checkboxChanged:)];
    box.font = [NSFont systemFontOfSize:13];
    box.frame = NSMakeRect(x, *y, width, 18);
    [_page addSubview:box];
    *y += 21;
    [self addHint:hint x:x + kHintIndent y:y width:width - kHintIndent lines:1];
    *y += kRowGap;
    return box;
}

- (NSTextField *)addSmallLabel:(NSString *)text frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:11];
    label.frame = frame;
    [_page addSubview:label];
    return label;
}

#pragma mark - Cards

- (void)buildUIColumns:(int)columns {
    _columns = columns;
    CGFloat y = 20;  // title as far from the top as foobar2000's own pages
    NSTextField *title = JLCreatePreferencesTitle(@"Waveform Seekbar");
    title.frame = NSMakeRect(kMargin, y, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));
    y += 32;

    // The played part and the zoom are Classic's: a design draws its own
    const bool classic = waveseek::gpu::storedCategory() == 0;
    // The columns come out about equally tall either way
    const CGFloat step = kColumnWidth + kColumnGap;
    if (columns >= 3) {
        const CGFloat first = [self buildAppearanceAtX:kMargin y:y];
        const CGFloat second = [self buildOverlaysAtX:kMargin + step y:y];
        CGFloat third = y;
        if (classic) third = [self buildPlayedAtX:kMargin + 2 * step y:third] + kCardGap;
        third = [self buildScalesAtX:kMargin + 2 * step y:third];
        if (classic) third = [self buildZoomAtX:kMargin + 2 * step y:third + kCardGap];
        y = std::max({ first, second, third }) + kCardGap;
    } else {
        CGFloat left = [self buildAppearanceAtX:kMargin y:y];
        left = [self buildScalesAtX:kMargin y:left + kCardGap];
        if (classic) left = [self buildZoomAtX:kMargin y:left + kCardGap];
        CGFloat right = [self buildOverlaysAtX:kMargin + step y:y];
        if (classic) right = [self buildPlayedAtX:kMargin + step y:right + kCardGap];
        y = std::max(left, right) + kCardGap;
    }
    y = [self buildCacheAtX:kMargin y:y width:pageWidth(columns) - 2 * kMargin];

    _page.frame = NSMakeRect(0, 0, pageWidth(columns), y + kMargin);
    [self updateCacheStatus];
}

// Classic's style, tint, bands and channels
- (CGFloat)addClassicStyleX:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    y = [self addHeading:@"Style" x:x y:y width:w];
    // Tags are the stored values: the classic styles keep their original 0-2
    _stylePopup = [self addPopup:@[] action:@selector(styleChanged:) x:x y:&y width:w];
    {
        using namespace waveform_config;
        const std::pair<NSString *, int> styles[] = {
            { @"Layered — peak + loudness (dBFS)", StyleLayered }, { @"Simple — Two-tone", StyleTwoTone },
            { @"Simple — Glow", StyleGlow }, { @"Simple — Heat", StyleHeat },
            { @"Classic — Solid", StyleSolid }, { @"Classic — Heat map", StyleHeatMap },
            { @"Classic — Rainbow", StyleRainbow },
        };
        for (const auto& st : styles) {
            [_stylePopup addItemWithTitle:st.first];
            _stylePopup.lastItem.tag = st.second;
        }
    }
    _styleHint = [self addHint:@"" x:x y:&y width:w lines:2];
    y += kRowGap;

    y = [self addHeading:@"Body tint" x:x y:y width:w];
    _bodyTintPopup = [self addPopup:@[ @"Off", @"Subtle", @"Strong" ]
                             action:@selector(bodyTintChanged:) x:x y:&y width:w];
    [self addHint:@"Layered: the body darker where bass dominates, lighter where highs do."
                x:x y:&y width:w lines:1];
    y += kRowGap;

    y = [self addHeading:@"Gradient bands" x:x y:y width:w];
    _gradientBandsPopup = [self addPopup:@[] action:@selector(gradientBandsChanged:) x:x y:&y width:w];
    for (int bands : waveseek::kGradientBandValues) {
        [_gradientBandsPopup addItemWithTitle:bands == 0 ? @"None (flat)" : [NSString stringWithFormat:@"%d", bands]];
        _gradientBandsPopup.lastItem.tag = bands;
    }
    [self addHint:@"Classic Solid: steps from the centre out; more steps fade more smoothly."
                x:x y:&y width:w lines:1];
    y += kRowGap;

    y = [self addHeading:@"Channels" x:x y:y width:w];
    // In ChannelMode order
    _channelsPopup = [self addPopup:@[ @"Stereo (L / R)", @"Mono (mixed)", @"Split (L up, R down)" ]
                             action:@selector(channelsChanged:) x:x y:&y width:w];
    [self addHint:@"Left and right apart, both mixed into one waveform, or left above and right below one "
                   "centre line, each at twice the height."
                x:x y:&y width:w lines:1];
    y += kRowGap;
    return y;
}

// A design's name, idea, the quality of them all, and a slider for each of its params
- (CGFloat)addDesign:(const waveseek::gpu::Design &)design category:(int)category x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    y = [self addHeading:@"Design" x:x y:y width:w];
    _designPopup = [self addPopup:@[] action:@selector(designChanged:) x:x y:&y width:w];
    for (const waveseek::gpu::Design *d : waveseek::gpu::designsIn(category)) {
        [_designPopup addItemWithTitle:[NSString stringWithUTF8String:d->title.c_str()]];
        _designPopup.lastItem.tag = d->number;
    }
    [_designPopup selectItemWithTag:design.number];
    [self addHint:[NSString stringWithUTF8String:design.tagline.c_str()] x:x y:&y width:w lines:2];
    y += kRowGap;

    y = [self addHeading:@"Quality" x:x y:y width:w];
    _qualityPopup = [self addPopup:@[ @"High", @"Normal" ] action:@selector(qualityChanged:) x:x y:&y width:w];
    [_qualityPopup selectItemAtIndex:waveseek::gpu::storedReducedQuality() ? 1 : 0];
    [self addHint:@"Normal draws fewer frames at a slightly lower resolution, to save energy."
                x:x y:&y width:w lines:1];
    y += kRowGap;

    _paramSliders = [NSMutableArray array];
    _paramLabels = [NSMutableArray array];
    const std::vector<float> values = waveseek::gpu::storedParams(design);
    for (size_t i = 0; i < design.params.size(); ++i) {
        const waveseek::gpu::DesignParam &param = design.params[i];
        NSTextField *name = [self addSmallLabel:[NSString stringWithUTF8String:param.label.c_str()]
                                          frame:NSMakeRect(x, y, w - 52, 15)];
        name.lineBreakMode = NSLineBreakByTruncatingTail;
        name.toolTip = name.stringValue;
        NSTextField *value = [self addSmallLabel:@"" frame:NSMakeRect(x + w - 50, y, 50, 15)];
        value.alignment = NSTextAlignmentRight;
        value.textColor = [NSColor secondaryLabelColor];
        y += 16;
        NSSlider *slider = [NSSlider sliderWithValue:values[i] minValue:param.minValue maxValue:param.maxValue
                                              target:self action:@selector(paramChanged:)];
        slider.continuous = YES;
        slider.controlSize = NSControlSizeSmall;
        slider.tag = (NSInteger)i;
        slider.frame = NSMakeRect(x, y, w, 20);
        slider.accessibilityLabel = name.stringValue;
        [_page addSubview:slider];
        [_paramSliders addObject:slider];
        [_paramLabels addObject:value];
        y += 25;
    }
    [self updateParamLabels];
    NSButton *reset = [NSButton buttonWithTitle:@"Reset to Defaults" target:self action:@selector(resetDesignClicked:)];
    reset.controlSize = NSControlSizeSmall;
    reset.font = [NSFont systemFontOfSize:11];
    [reset sizeToFit];
    reset.frameOrigin = NSMakePoint(x, y);
    [_page addSubview:reset];
    return y + reset.frame.size.height + kRowGap + 4;
}

- (CGFloat)buildAppearanceAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:@"Appearance" x:x y:top + kCardPad];

    y = [self addHeading:@"Category" x:x y:y width:w];
    _categoryPopup = [self addPopup:@[] action:@selector(categoryChanged:) x:x y:&y width:w];
    for (int c = 0; c < waveseek::gpu::kCategoryCount; ++c) {
        [_categoryPopup addItemWithTitle:[NSString stringWithUTF8String:waveseek::gpu::kCategories[c]]];
        _categoryPopup.lastItem.tag = c;
    }
    const int category = waveseek::gpu::storedCategory();
    [_categoryPopup selectItemWithTag:category];
    [self addHint:category == 0 ? @"The seekbar's own styles. The other categories are animated designs drawn by the GPU."
                                : @"Animated designs drawn by the GPU. They show the whole track; zoom is Classic's."
                x:x y:&y width:w lines:2];
    y += kRowGap;

    if (const waveseek::gpu::Design *design = waveseek::gpu::storedDesign(category)) {
        y = [self addDesign:*design category:category x:x y:y width:w];
    } else {
        y = [self addClassicStyleX:x y:y width:w];
    }

    // Theme presets, and the four colours they set
    y = [self addHeading:@"Colours" x:x y:y width:w];
    _themePopup = [self addPopup:@[] action:@selector(themeChanged:) x:x y:&y width:w];
    for (int index : waveform_config::kThemeMenuOrder) {
        [_themePopup addItemWithTitle:[NSString stringWithUTF8String:waveform_config::kThemes[index].name]];
        _themePopup.lastItem.tag = index;
    }
    NSColorWell *__strong *wells[2][2] = { { &_waveColorLightWell, &_bgColorLightWell },
                                            { &_waveColorDarkWell, &_bgColorDarkWell } };
    NSString *modes[2] = { @"Light mode", @"Dark mode" };
    for (int m = 0; m < 2; ++m) {
        [self addSmallLabel:modes[m] frame:NSMakeRect(x, y + 4, 70, 15)];
        CGFloat wx = x + 72;
        NSString *captions[2] = { @"Wave", @"Background" };
        for (int c = 0; c < 2; ++c) {
            *wells[m][c] = [self createColorWellAt:NSMakePoint(wx, y)];
            [_page addSubview:*wells[m][c]];
            [self addSmallLabel:captions[c] frame:NSMakeRect(wx + 40, y + 4, 70, 15)];
            wx += c == 0 ? 82 : 0;
        }
        y += 28;
    }
    if (const waveseek::gpu::Design *design = waveseek::gpu::storedDesign(category)) {
        const bool wave = waveseek::gpu::readsWaveColour(*design), background = waveseek::gpu::readsBackground(*design);
        [self addHint:wave && background ? @"This design uses both colours, with some of its own."
                      : wave             ? @"This design uses the wave colour and its own background."
                      : background       ? @"This design has its own colours over the background colour."
                                         : @"This design has its own colours; a light or dark background picks which."
                    x:x y:&y width:w lines:1];
        y += 6;
    }
    // Which pair is drawn: in ColorMode order
    [self addSmallLabel:@"Use" frame:NSMakeRect(x, y + 5, 70, 15)];
    _colorModePopup = [self addPopup:@[ @"System", @"Light mode", @"Dark mode" ]
                              action:@selector(colorModeChanged:) x:x + 72 y:&y width:w - 72];
    [self addHint:@"Editing a colour switches Colours to Custom. System follows foobar2000's light or "
                   "dark appearance." x:x y:&y width:w lines:1];
    y += kRowGap;

    if (category == 0) {
        _glassBackgroundCheckbox = [self addCheckbox:@"Glass background"
                                                hint:@"Translucent blur behind the waveform instead of the background colour."
                                                   x:x y:&y width:w];
    }
    _lockRelativeCheckbox = [self addCheckbox:@"Locked size follows the screen"
                                         hint:@"With Lock Width or Lock Height (right-click the seekbar), the size "
                                               "stays the same share of the screen on another display or resolution."
                                            x:x y:&y width:w];
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

- (CGFloat)buildOverlaysAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:@"Overlays" x:x y:top + kCardPad];

    y = [self addHeading:@"Text size" x:x y:y width:w];
    _textSizePopup = [self addPopup:@[] action:@selector(textSizeChanged:) x:x y:&y width:w];
    NSString *sizeNames[] = { @"Small", @"Medium", @"Large", @"Extra large" };
    for (size_t i = 0; i < std::size(waveform_config::kTextSizes); ++i) {
        [_textSizePopup addItemWithTitle:[NSString stringWithFormat:@"%@ (%d pt)", sizeNames[i],
                                                   waveform_config::kTextSizes[i]]];
        _textSizePopup.lastItem.tag = waveform_config::kTextSizes[i];
    }
    [self addHint:@"Readout, summary, cursor time and the scales' labels." x:x y:&y width:w lines:1];
    y += kRowGap;

    // Also the cog's first choice at the bottom right
    y = [self addHeading:@"Controls on hover" x:x y:y width:w];
    _controlsPopup = [self addPopup:@[] action:@selector(controlsModeChanged:) x:x y:&y width:w];
    {
        using namespace waveform_config;
        const std::pair<NSString *, int> modes[] = {
            { @"No controls", ControlsNone }, { @"Mixer: beat jumps and loops", ControlsMixer },
            { @"Analytics: loudness and readout", ControlsAnalytics },
        };
        for (const auto &m : modes) {
            [_controlsPopup addItemWithTitle:m.first];
            _controlsPopup.lastItem.tag = m.second;
        }
    }
    [self addHint:@"Also on the cog at the bottom right. The mixer needs BPM Analyzer; analytics shows the readout "
                   "and summary below." x:x y:&y width:w lines:2];
    y += kRowGap - 4;
    [self addSmallLabel:@"Output buffer with the mixer" frame:NSMakeRect(x + kHintIndent, y + 4, 170, 15)];
    _mixerBufferPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x + kHintIndent + 170, y, w - kHintIndent - 170, 24)
                                                   pullsDown:NO];
    _mixerBufferPopup.controlSize = NSControlSizeSmall;
    _mixerBufferPopup.font = [NSFont systemFontOfSize:11];
    for (int ms : waveform_config::kMixerOutputBufferChoices) {
        [_mixerBufferPopup addItemWithTitle:ms ? [NSString stringWithFormat:@"%d ms", ms] : @"Unchanged"];
        _mixerBufferPopup.lastItem.tag = ms;
    }
    _mixerBufferPopup.target = self;
    _mixerBufferPopup.action = @selector(mixerBufferChanged:);
    [_page addSubview:_mixerBufferPopup];
    y += 28;
    [self addHint:@"foobar2000's output buffer delays every loop and jump change. While the mixer is on it is set to "
                   "this; yours comes back after (playback restarts once)." x:x + kHintIndent y:&y
            width:w - kHintIndent lines:2];
    y += kRowGap;

    _readoutCheckbox = [self addCheckbox:@"Readout on hover"
                                    hint:@"Time, LUFS-S, peak, crest, correlation, band split; with the "
                                          "analytics controls."
                                       x:x y:&y width:w];
    y -= kRowGap - 4;
    _readoutPositionPopup = [self addPopup:@[ @"Follows the mouse", @"Top right", @"Bottom right, above the summary" ]
                                    action:@selector(readoutPositionChanged:) x:x + kHintIndent y:&y
                                     width:w - kHintIndent];
    y += kRowGap - 4;
    _cursorTimeCheckbox = [self addCheckbox:@"Elapsed time on the cursor"
                                       hint:@"m:ss chip beside the playback cursor."
                                          x:x y:&y width:w];

    y = [self addHeading:@"Loudness summary" x:x y:y width:w];
    _summaryPopup = [self addPopup:@[ @"Off", @"On hover", @"Always" ]
                            action:@selector(summaryChanged:) x:x y:&y width:w];
    [self addHint:@"Integrated, LRA, true peak, PLR, clip count; with the analytics controls." x:x y:&y width:w
            lines:1];
    y += kRowGap;

    _clipMarkersCheckbox = [self addCheckbox:@"Clip markers"
                                        hint:@"Red ticks on the top edge where the audio hits full scale "
                                              "(0 dBFS) for 3+ samples in a row: clipping in the master."
                                           x:x y:&y width:w];

    // Their brightness, value at the right of its label
    y -= kRowGap - 4;
    [self addSmallLabel:@"Brightness" frame:NSMakeRect(x + kHintIndent, y + 3, 70, 15)];
    _clipMarkerOpacityLabel = [NSTextField labelWithString:@""];
    _clipMarkerOpacityLabel.font = [NSFont systemFontOfSize:11];
    _clipMarkerOpacityLabel.textColor = [NSColor secondaryLabelColor];
    _clipMarkerOpacityLabel.alignment = NSTextAlignmentRight;
    _clipMarkerOpacityLabel.frame = NSMakeRect(x + w - 40, y + 3, 40, 15);
    [_page addSubview:_clipMarkerOpacityLabel];
    _clipMarkerOpacitySlider = [NSSlider sliderWithValue:waveform_config::kDefaultClipMarkerOpacity
                                                minValue:waveform_config::kMinClipMarkerOpacity
                                                maxValue:waveform_config::kMaxClipMarkerOpacity
                                                  target:self action:@selector(clipMarkerOpacityChanged:)];
    _clipMarkerOpacitySlider.continuous = YES;
    _clipMarkerOpacitySlider.controlSize = NSControlSizeSmall;
    _clipMarkerOpacitySlider.frame = NSMakeRect(x + kHintIndent + 72, y, w - kHintIndent - 72 - 46, 20);
    [_page addSubview:_clipMarkerOpacitySlider];
    y += 24 + kRowGap;

    // Phrase markers, from BPM Analyzer's beat grids
    jl_beatgrid::ptr grids;
    _haveBeatGrids = fb2k::std_api_try_get(grids);
    _phraseMarkersCheckbox = [self addCheckbox:@"Phrase markers"
                                          hint:@"A line every 16 or 32 beats, coloured by how well the music "
                                                "stays on one beat grid: amber drifting, red broken, dashed "
                                                "without a beat. Grids come from BPM Analyzer."
                                             x:x y:&y width:w];
    y -= kRowGap - 4;
    _phraseLengthPopup = [self addPopup:@[] action:@selector(phraseLengthChanged:) x:x + kHintIndent y:&y
                                  width:w - kHintIndent];
    [_phraseLengthPopup addItemWithTitle:@"Every 32 beats"];
    _phraseLengthPopup.lastItem.tag = 32;
    [_phraseLengthPopup addItemWithTitle:@"Every 16 beats"];
    _phraseLengthPopup.lastItem.tag = 16;
    _phraseColoursCheckbox = [self addCheckbox:@"Colour grid breaks"
                                          hint:@"Off draws every marker in the guide colour."
                                             x:x + kHintIndent y:&y width:w - kHintIndent];
    _phraseFollowCheckbox = [self addCheckbox:@"Follow tempo changes"
                                         hint:@"Where a new grid begins (a tempo change, an edit), the "
                                               "markers move to it and count phrases from there. Off "
                                               "keeps them on the track's main grid."
                                            x:x + kHintIndent y:&y width:w - kHintIndent];
    // Missing, too old or just installed: the gate says so and installs it
    JLDependencyManager *bpm = waveseekBpmDependency();
    if ([bpm needsGate]) {
        y -= kRowGap - 2;
        JLDependencyGate *gate = [[JLDependencyGate alloc]
            initWithFrame:NSMakeRect(x + kHintIndent, y, w - kHintIndent, 62) manager:bpm];
        const CGFloat height = gate.preferredHeight;
        [gate setFrameSize:NSMakeSize(w - kHintIndent, height)];
        [_page addSubview:gate];
        y += height + kRowGap;
    }
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

- (CGFloat)buildScalesAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:@"Scales" x:x y:top + kCardPad];

    _timeRulerCheckbox = [self addCheckbox:@"Time ruler below the waveform"
                                      hint:@"Ticks and m:ss labels; off gives the waveform full height."
                                         x:x y:&y width:w];
    if (waveseek::gpu::storedCategory() == 0) {
        _levelScaleCheckbox = [self addCheckbox:@"Level scale on the right"
                                           hint:@"dB labels in a gutter; off gives the waveform full width."
                                              x:x y:&y width:w];
    }
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

- (CGFloat)buildZoomAtX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:@"Zoom" x:x y:top + kCardPad];

    _zoomCheckbox = [self addCheckbox:@"Zoom with pinch and scroll"
                                 hint:@"Over the waveform: pinch or scroll vertically to zoom, "
                                       "horizontally to pan."
                                    x:x y:&y width:w];
    _zoomDetailCheckbox = [self addCheckbox:@"Fine detail for deep zoom"
                                       hint:@"Keeps 7-8x finer detail per track (more for long mixes), so zoom "
                                             "goes that much deeper. About 1 MB of cache per track, up to 5 MB "
                                             "for long mixes; tracks analysed before are analysed again when "
                                             "played (streams download once more)."
                                          x:x + kHintIndent y:&y width:w - kHintIndent];
    // Also on the cog at the bottom right
    _zoomFollowPopup = [self addPopup:@[] action:@selector(zoomFollowChanged:) x:x + kHintIndent y:&y
                                width:w - kHintIndent];
    {
        using namespace waveform_config;
        const std::pair<NSString *, int> modes[] = {
            { @"Don't follow the cursor", FollowNone }, { @"Follow the cursor", FollowCursor },
            { @"Keep the cursor centred", FollowCentre },
        };
        for (const auto &m : modes) {
            [_zoomFollowPopup addItemWithTitle:m.first];
            _zoomFollowPopup.lastItem.tag = m.second;
        }
    }
    [self addHint:@"Zoomed in. Follow: once the cursor is in view the waveform moves under it, and panning sets "
                   "where it stays. Centred: the cursor stays in the middle, with space beyond the track's ends."
                x:x + kHintIndent y:&y width:w - kHintIndent lines:3];
    y += kRowGap;
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

// Dimming of the part already played and the effect at its edge, as before
// the redesign
- (CGFloat)buildPlayedAtX:(CGFloat)cardX y:(CGFloat)top {
    using namespace waveform_config;
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:@"Played part" x:x y:top + kCardPad];

    _shadePlayedCheckbox = [self addCheckbox:@"Shade played portion"
                                        hint:@"Dim the part already played with the background colour."
                                           x:x y:&y width:w];

    [self addHeading:@"Dimming" x:x y:y width:w];
    _playedDimmingLabel = [NSTextField labelWithString:@""];
    _playedDimmingLabel.font = [NSFont systemFontOfSize:13];
    _playedDimmingLabel.textColor = [NSColor secondaryLabelColor];
    _playedDimmingLabel.alignment = NSTextAlignmentRight;
    _playedDimmingLabel.frame = NSMakeRect(x + w - 60, y, 60, 17);
    [_page addSubview:_playedDimmingLabel];
    y += 21;
    _playedDimmingSlider = [NSSlider sliderWithValue:kDefaultPlayedDimming minValue:0 maxValue:100
                                              target:self action:@selector(dimmingChanged:)];
    _playedDimmingSlider.continuous = YES;
    _playedDimmingSlider.frame = NSMakeRect(x, y, w, 22);
    [_page addSubview:_playedDimmingSlider];
    y += 26 + kRowGap;

    y = [self addHeading:@"Cursor effect" x:x y:y width:w];
    // Each item's tag is the stored value; Trail (5) is retired and not offered
    _cursorEffectPopup = [self addPopup:@[ @"None", @"Gradient", @"Glow", @"Scanline", @"Pulse", @"Shimmer",
                                           @"Particles (experimental)", @"Firewall (experimental)",
                                           @"Earthcrusher (experimental)" ]
                                 action:@selector(cursorEffectChanged:) x:x y:&y width:w];
    const int effectTags[] = { CursorEffectNone, CursorEffectGradient, CursorEffectGlow, CursorEffectScanline,
                               CursorEffectPulse, CursorEffectShimmer, CursorEffectParticles, CursorEffectFirewall,
                               CursorEffectEarthcrusher };
    for (NSInteger i = 0; i < _cursorEffectPopup.numberOfItems && i < (NSInteger)std::size(effectTags); ++i) {
        [_cursorEffectPopup itemAtIndex:i].tag = effectTags[i];
    }
    [self addHint:@"How the dimming meets the cursor; all but None and Gradient animate."
                x:x y:&y width:w lines:1];
    y += kRowGap;

    _bpmSyncCheckbox = [self addCheckbox:@"Sync animations to track BPM"
                                    hint:@"Animated effects pulse on the beat with a beat grid from BPM "
                                          "Analyzer, else at the tempo of the track's BPM tag."
                                       x:x y:&y width:w];
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

- (CGFloat)buildCacheAtX:(CGFloat)cardX y:(CGFloat)top width:(CGFloat)width {
    const CGFloat x = cardX + kCardPad, w = width - 2 * kCardPad;
    CGFloat y = [self addCardTitle:@"Cache" x:x y:top + kCardPad];

    auto numberField = [&](CGFloat fx, CGFloat fw, int maximum) {
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(fx, y, fw, 22)];
        NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
        formatter.minimum = @1;
        formatter.maximum = @(maximum);
        field.formatter = formatter;
        field.target = self;
        field.action = @selector(cacheSettingChanged:);
        [_page addSubview:field];
        return field;
    };
    [self addSmallLabel:@"Max size" frame:NSMakeRect(x, y + 4, 52, 15)];
    _cacheSizeField = numberField(x + 54, 64, 10000);
    [self addSmallLabel:@"MB" frame:NSMakeRect(x + 122, y + 4, 24, 15)];
    [self addSmallLabel:@"Keep for" frame:NSMakeRect(x + 160, y + 4, 52, 15)];
    _retentionField = numberField(x + 214, 54, 3650);
    [self addSmallLabel:@"days" frame:NSMakeRect(x + 272, y + 4, 34, 15)];

    // Right-aligned beside the fields: they end at x + 306, the two buttons
    // take about 245 of the narrowest (two-column) card's 592
    _clearCacheButton = [NSButton buttonWithTitle:@"Clear Cache" target:self action:@selector(clearCacheClicked:)];
    [_clearCacheButton sizeToFit];
    _clearCacheButton.frameOrigin = NSMakePoint(x + w - _clearCacheButton.frame.size.width, y - 3);
    [_page addSubview:_clearCacheButton];
    _clearMissingButton = [NSButton buttonWithTitle:@"Clear Missing Files" target:self
                                             action:@selector(clearMissingClicked:)];
    [_clearMissingButton sizeToFit];
    _clearMissingButton.frameOrigin = NSMakePoint(NSMinX(_clearCacheButton.frame) - 8
                                                  - _clearMissingButton.frame.size.width, y - 3);
    _clearMissingButton.enabled = !s_clearingMissing;
    [_page addSubview:_clearMissingButton];
    y += 28;

    _cacheStatusLabel = [self addHint:@"Cache: Loading..." x:x y:&y width:w lines:1];
    [self addHint:@"Analysis results per track; cleared tracks are analysed again when played. Clear Missing "
                   "Files removes only tracks whose files were deleted or moved."
                x:x y:&y width:w lines:1];
    return [self closeCardAtX:cardX top:top bottom:y width:width];
}

- (NSColorWell *)createColorWellAt:(NSPoint)point {
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(point.x, point.y, 36, 22)];
    [well setTarget:self];
    [well setAction:@selector(colorChanged:)];

    // Use popover-style color picker on macOS 13+ (Ventura) for better positioning
    if (@available(macOS 13.0, *)) {
        well.colorWellStyle = NSColorWellStyleMinimal;
    }

    return well;
}

- (void)loadSettings {
    using namespace waveform_config;

    // Checkboxes
    _glassBackgroundCheckbox.state = getConfigBool(kKeyGlassBackground, kDefaultGlassBackground) ? NSControlStateValueOn : NSControlStateValueOff;
    _lockRelativeCheckbox.state = getConfigBool(kKeyLockRelative, kDefaultLockRelative) ? NSControlStateValueOn : NSControlStateValueOff;

    [self loadColors];
    [_colorModePopup selectItemAtIndex:std::clamp<int64_t>(getConfigInt(kKeyColorMode, kDefaultColorMode),
                                                           ColorModeSystem, ColorModeDark)];

    // Style
    const int64_t style = getConfigInt(kKeyWaveformStyle, kDefaultStyle);
    [_stylePopup selectItemWithTag:(style >= 0 && style < StyleCount) ? style : kDefaultStyle];
    [self updateStyleHint];
    [_gradientBandsPopup selectItemWithTag:getConfigInt(kKeyGradientBands, kDefaultGradientBands)];
    if (_gradientBandsPopup.indexOfSelectedItem < 0) [_gradientBandsPopup selectItemWithTag:kDefaultGradientBands];
    [_bodyTintPopup selectItemAtIndex:std::clamp<int64_t>(getConfigInt(kKeyBodyTint, kDefaultBodyTint),
                                                          BodyTintOff, BodyTintStrong)];
    const int64_t channels = getConfigInt(kKeyDisplayMode, kDefaultChannelMode);
    [_channelsPopup selectItemAtIndex:channels >= 0 && channels < ChannelModeCount ? channels : kDefaultChannelMode];

    // Played part opacity and cursor time
    // Played part
    _shadePlayedCheckbox.state = getConfigBool(kKeyShadePlayedPortion, kDefaultShadePlayedPortion) ? NSControlStateValueOn : NSControlStateValueOff;
    const int64_t dimming = std::clamp<int64_t>(getConfigInt(kKeyPlayedDimming, kDefaultPlayedDimming), 0, 100);
    _playedDimmingSlider.integerValue = dimming;
    _playedDimmingLabel.stringValue = [NSString stringWithFormat:@"%lld%%", dimming];
    [_cursorEffectPopup selectItemWithTag:cursorEffectFromStored(getConfigInt(kKeyCursorEffect, kDefaultCursorEffect))];
    _bpmSyncCheckbox.state = getConfigBool(kKeyBpmSync, kDefaultBpmSync) ? NSControlStateValueOn : NSControlStateValueOff;
    [self updatePlayedControls];
    _cursorTimeCheckbox.state = getConfigBool(kKeyCursorTime, kDefaultCursorTime) ? NSControlStateValueOn : NSControlStateValueOff;

    // Overlays
    [_textSizePopup selectItemWithTag:getConfigInt(kKeyTextSize, kDefaultTextSize)];
    if (_textSizePopup.indexOfSelectedItem < 0) [_textSizePopup selectItemWithTag:kDefaultTextSize];
    _readoutCheckbox.state = getConfigBool(kKeyHoverReadout, kDefaultHoverReadout) ? NSControlStateValueOn : NSControlStateValueOff;
    [_readoutPositionPopup selectItemAtIndex:std::clamp<int64_t>(getConfigInt(kKeyReadoutPosition, kDefaultReadoutPosition),
                                                                 ReadoutFollowsMouse, ReadoutBottomRight)];
    _readoutPositionPopup.enabled = _readoutCheckbox.state == NSControlStateValueOn;
    [_summaryPopup selectItemAtIndex:std::clamp<int64_t>(getConfigInt(kKeySummaryMode, kDefaultSummaryMode), SummaryOff, SummaryAlways)];
    _clipMarkersCheckbox.state = getConfigBool(kKeyClipMarkers, kDefaultClipMarkers) ? NSControlStateValueOn : NSControlStateValueOff;
    const int64_t clipOpacity = std::clamp<int64_t>(getConfigInt(kKeyClipMarkerOpacity, kDefaultClipMarkerOpacity),
                                                    kMinClipMarkerOpacity, kMaxClipMarkerOpacity);
    _clipMarkerOpacitySlider.integerValue = clipOpacity;
    _clipMarkerOpacityLabel.stringValue = [NSString stringWithFormat:@"%lld%%", clipOpacity];
    _clipMarkerOpacitySlider.enabled = _clipMarkersCheckbox.state == NSControlStateValueOn;

    // Scales
    _timeRulerCheckbox.state = getConfigBool(kKeyTimeRuler, kDefaultTimeRuler) ? NSControlStateValueOn : NSControlStateValueOff;
    _levelScaleCheckbox.state = getConfigBool(kKeyLevelScale, kDefaultLevelScale) ? NSControlStateValueOn : NSControlStateValueOff;
    _zoomCheckbox.state = getConfigBool(kKeyZoomEnabled, kDefaultZoomEnabled) ? NSControlStateValueOn : NSControlStateValueOff;
    _phraseMarkersCheckbox.state = getConfigBool(kKeyPhraseMarkers, kDefaultPhraseMarkers) ? NSControlStateValueOn : NSControlStateValueOff;
    [_phraseLengthPopup selectItemWithTag:getConfigInt(kKeyPhraseLength, kDefaultPhraseLength) == 16 ? 16 : 32];
    _phraseColoursCheckbox.state = getConfigBool(kKeyPhraseBreakColours, kDefaultPhraseBreakColours) ? NSControlStateValueOn : NSControlStateValueOff;
    _phraseFollowCheckbox.state = getConfigBool(kKeyPhraseFollowGrid, kDefaultPhraseFollowGrid) ? NSControlStateValueOn : NSControlStateValueOff;
    [self updatePhraseControls];
    _zoomDetailCheckbox.state = getConfigBool(kKeyZoomDetail, kDefaultZoomDetail) ? NSControlStateValueOn : NSControlStateValueOff;
    _zoomDetailCheckbox.enabled = _zoomCheckbox.state == NSControlStateValueOn;
    [_zoomFollowPopup selectItemWithTag:std::clamp<int64_t>(getConfigInt(kKeyZoomFollow, kDefaultZoomFollow), FollowNone,
                                                            FollowCentre)];
    _zoomFollowPopup.enabled = _zoomCheckbox.state == NSControlStateValueOn;
    [_controlsPopup selectItemWithTag:std::clamp<int64_t>(getConfigInt(kKeyControlsMode, kDefaultControlsMode),
                                                          ControlsNone, ControlsAnalytics)];
    if (![_mixerBufferPopup selectItemWithTag:getConfigInt(kKeyMixerOutputBufferMs, kDefaultMixerOutputBufferMs)]) {
        [_mixerBufferPopup selectItemWithTag:kDefaultMixerOutputBufferMs];
    }

    // Cache settings
    _cacheSizeField.integerValue = getConfigInt(kKeyCacheSizeMB, kDefaultCacheSizeMB);
    _retentionField.integerValue = getConfigInt(kKeyCacheRetentionDays, kDefaultCacheRetentionDays);
}

// Color wells and the theme popup, which shows the preset matching them
- (void)loadColors {
    using namespace waveform_config;

    // Light mode colors
    _waveColorLightWell.color = [self colorFromARGB:static_cast<uint32_t>(getConfigInt(kKeyWaveColorLight, kDefaultWaveColorLight))];
    _bgColorLightWell.color = [self colorFromARGB:static_cast<uint32_t>(getConfigInt(kKeyBgColorLight, kDefaultBgColorLight))];

    // Dark mode colors
    _waveColorDarkWell.color = [self colorFromARGB:static_cast<uint32_t>(getConfigInt(kKeyWaveColorDark, kDefaultWaveColorDark))];
    _bgColorDarkWell.color = [self colorFromARGB:static_cast<uint32_t>(getConfigInt(kKeyBgColorDark, kDefaultBgColorDark))];

    [_themePopup selectItemWithTag:themeMatchingConfig()];
}

// Stored colours are Display P3, matching how the seekbar draws them.
- (NSColor *)colorFromARGB:(uint32_t)argb {
    return JLColorFromARGB(argb);
}

- (uint32_t)argbFromColor:(NSColor *)color {
    return JLARGBFromColor(color);
}

- (void)updateCacheStatus {
    auto stats = getWaveformService().getCacheStats();

    NSString *sizeStr = formatCacheBytes(stats.totalSizeBytes);

    NSString *detail = stats.detailCount > 0
        ? [NSString stringWithFormat:@" (%lu with fine detail)", (unsigned long)stats.detailCount] : @"";
    _cacheStatusLabel.stringValue = [NSString stringWithFormat:@"Cache: %@, %lu tracks%@",
                                     sizeStr, (unsigned long)stats.entryCount, detail];
}

#pragma mark - Actions

- (void)notifySettingsChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WaveformSeekbarSettingsChanged"
                                                        object:nil];
}

// Only the design shows a param: the seekbars needn't read all their settings again
- (void)notifyDesignParamsChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WaveformSeekbarDesignParamsChanged"
                                                        object:nil];
}

- (void)updateStyleHint {
    using namespace waveform_config;
    NSString *hint = @"";
    switch (_stylePopup.selectedTag) {
        case StyleLayered: hint = @"Peak envelope around a loudness body tinted by the music's spectral balance, on a dBFS axis."; break;
        case StyleTwoTone: hint = @"Split L/R lanes, linear peak at 50 % with an RMS core."; break;
        case StyleGlow:    hint = @"Split L/R lanes, peaks fade to the tips, hot RMS core."; break;
        case StyleHeat:    hint = @"Split L/R lanes, colour by amplitude: deep → accent → hot."; break;
        case StyleSolid:   hint = @"The original style: the theme colour fading from the centre out in steps."; break;
        case StyleHeatMap: hint = @"The original style: each column coloured by its peak, blue → green → yellow → red."; break;
        case StyleRainbow: hint = @"The original style: colour runs through the rainbow across the track."; break;
    }
    _styleHint.stringValue = hint;
    _bodyTintPopup.enabled = _stylePopup.selectedTag == StyleLayered;
    _gradientBandsPopup.enabled = _stylePopup.selectedTag == StyleSolid;
}

// The page has other controls for each category and design: built again once
// the popup that asked for it is done
- (void)rebuildPage {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.view.window makeFirstResponder:nil];
        for (NSView *view in [strongSelf->_page.subviews copy]) [view removeFromSuperview];
        [strongSelf buildUIColumns:strongSelf->_columns];
        [strongSelf loadSettings];
    });
}

- (void)categoryChanged:(id)sender {
    waveseek::gpu::storeCategory((int)_categoryPopup.selectedTag);
    [self notifySettingsChanged];
    [self rebuildPage];
}

- (void)designChanged:(id)sender {
    const int category = waveseek::gpu::storedCategory();
    for (const waveseek::gpu::Design *d : waveseek::gpu::designsIn(category)) {
        if (d->number == _designPopup.selectedTag) waveseek::gpu::storeDesign(category, *d);
    }
    [self notifySettingsChanged];
    [self rebuildPage];
}

- (void)qualityChanged:(id)sender {
    waveseek::gpu::storeReducedQuality(_qualityPopup.indexOfSelectedItem == 1);
    [self notifySettingsChanged];
}

- (void)updateParamLabels {
    for (NSUInteger i = 0; i < _paramSliders.count; ++i) {
        const double span = _paramSliders[i].maxValue - _paramSliders[i].minValue;
        _paramLabels[i].stringValue = [NSString stringWithFormat:@"%.*f", span >= 50 ? 0 : span >= 5 ? 1 : span >= 0.2 ? 2 : 4,
                                                                 _paramSliders[i].doubleValue];
    }
}

- (void)paramChanged:(NSSlider *)sender {
    const waveseek::gpu::Design *design = waveseek::gpu::storedDesign(waveseek::gpu::storedCategory());
    if (!design) return;
    waveseek::gpu::storeParam(*design, (size_t)sender.tag, sender.floatValue);
    [self updateParamLabels];
    [self notifyDesignParamsChanged];
}

- (void)resetDesignClicked:(id)sender {
    const waveseek::gpu::Design *design = waveseek::gpu::storedDesign(waveseek::gpu::storedCategory());
    if (!design) return;
    waveseek::gpu::resetParams(*design);
    for (NSSlider *slider in _paramSliders) slider.floatValue = design->params[(size_t)slider.tag].defaultValue;
    [self updateParamLabels];
    [self notifyDesignParamsChanged];
}

- (void)styleChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyWaveformStyle, _stylePopup.selectedTag);
    [self updateStyleHint];
    [self notifySettingsChanged];
}

- (void)colorModeChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyColorMode, _colorModePopup.indexOfSelectedItem);
    [self notifySettingsChanged];
}

- (void)gradientBandsChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyGradientBands, _gradientBandsPopup.selectedTag);
    [self notifySettingsChanged];
}

- (void)bodyTintChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyBodyTint, _bodyTintPopup.indexOfSelectedItem);
    [self notifySettingsChanged];
}

- (void)channelsChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyDisplayMode, _channelsPopup.indexOfSelectedItem);
    [self notifySettingsChanged];
}

- (void)textSizeChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyTextSize, _textSizePopup.selectedTag);
    [self notifySettingsChanged];
}

- (void)readoutPositionChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyReadoutPosition, _readoutPositionPopup.indexOfSelectedItem);
    [self notifySettingsChanged];
}

- (void)clipMarkerOpacityChanged:(id)sender {
    using namespace waveform_config;
    const NSInteger value = _clipMarkerOpacitySlider.integerValue;
    setConfigInt(kKeyClipMarkerOpacity, value);
    _clipMarkerOpacityLabel.stringValue = [NSString stringWithFormat:@"%ld%%", (long)value];
    [self notifySettingsChanged];
}

- (void)controlsModeChanged:(id)sender {
    waveform_config::setConfigInt(waveform_config::kKeyControlsMode, _controlsPopup.selectedTag);
    [self notifySettingsChanged];
}

- (void)mixerBufferChanged:(id)sender {
    waveform_config::setConfigInt(waveform_config::kKeyMixerOutputBufferMs, _mixerBufferPopup.selectedTag);
    [self notifySettingsChanged];
}

- (void)zoomFollowChanged:(id)sender {
    waveform_config::setConfigInt(waveform_config::kKeyZoomFollow, _zoomFollowPopup.selectedTag);
    [self notifySettingsChanged];
}

- (void)summaryChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeySummaryMode, _summaryPopup.indexOfSelectedItem);
    [self notifySettingsChanged];
}

- (void)checkboxChanged:(id)sender {
    using namespace waveform_config;
    if (sender == _lockRelativeCheckbox) {
        setConfigBool(kKeyLockRelative, _lockRelativeCheckbox.state == NSControlStateValueOn);
    } else if (sender == _glassBackgroundCheckbox) {
        setConfigBool(kKeyGlassBackground, _glassBackgroundCheckbox.state == NSControlStateValueOn);
    } else if (sender == _cursorTimeCheckbox) {
        setConfigBool(kKeyCursorTime, _cursorTimeCheckbox.state == NSControlStateValueOn);
    } else if (sender == _shadePlayedCheckbox) {
        setConfigBool(kKeyShadePlayedPortion, _shadePlayedCheckbox.state == NSControlStateValueOn);
        [self updatePlayedControls];
    } else if (sender == _bpmSyncCheckbox) {
        setConfigBool(kKeyBpmSync, _bpmSyncCheckbox.state == NSControlStateValueOn);
    } else if (sender == _readoutCheckbox) {
        setConfigBool(kKeyHoverReadout, _readoutCheckbox.state == NSControlStateValueOn);
        _readoutPositionPopup.enabled = _readoutCheckbox.state == NSControlStateValueOn;
    } else if (sender == _clipMarkersCheckbox) {
        setConfigBool(kKeyClipMarkers, _clipMarkersCheckbox.state == NSControlStateValueOn);
        _clipMarkerOpacitySlider.enabled = _clipMarkersCheckbox.state == NSControlStateValueOn;
    } else if (sender == _timeRulerCheckbox) {
        setConfigBool(kKeyTimeRuler, _timeRulerCheckbox.state == NSControlStateValueOn);
    } else if (sender == _levelScaleCheckbox) {
        setConfigBool(kKeyLevelScale, _levelScaleCheckbox.state == NSControlStateValueOn);
    } else if (sender == _zoomCheckbox) {
        setConfigBool(kKeyZoomEnabled, _zoomCheckbox.state == NSControlStateValueOn);
        _zoomDetailCheckbox.enabled = _zoomCheckbox.state == NSControlStateValueOn;
        _zoomFollowPopup.enabled = _zoomCheckbox.state == NSControlStateValueOn;
    } else if (sender == _zoomDetailCheckbox) {
        setConfigBool(kKeyZoomDetail, _zoomDetailCheckbox.state == NSControlStateValueOn);
    } else if (sender == _phraseMarkersCheckbox) {
        setConfigBool(kKeyPhraseMarkers, _phraseMarkersCheckbox.state == NSControlStateValueOn);
        [self updatePhraseControls];
    } else if (sender == _phraseColoursCheckbox) {
        setConfigBool(kKeyPhraseBreakColours, _phraseColoursCheckbox.state == NSControlStateValueOn);
    } else if (sender == _phraseFollowCheckbox) {
        setConfigBool(kKeyPhraseFollowGrid, _phraseFollowCheckbox.state == NSControlStateValueOn);
    }
    [self notifySettingsChanged];
}

- (void)themeChanged:(id)sender {
    waveform_config::applyThemeToConfig((int)_themePopup.selectedTag);   // no-op for Custom
    [self loadColors];
    [self notifySettingsChanged];
}

- (void)colorChanged:(id)sender {
    using namespace waveform_config;
    if (sender == _waveColorLightWell) {
        setConfigInt(kKeyWaveColorLight, [self argbFromColor:_waveColorLightWell.color]);
    } else if (sender == _bgColorLightWell) {
        setConfigInt(kKeyBgColorLight, [self argbFromColor:_bgColorLightWell.color]);
    } else if (sender == _waveColorDarkWell) {
        setConfigInt(kKeyWaveColorDark, [self argbFromColor:_waveColorDarkWell.color]);
    } else if (sender == _bgColorDarkWell) {
        setConfigInt(kKeyBgColorDark, [self argbFromColor:_bgColorDarkWell.color]);
    }
    [_themePopup selectItemWithTag:themeMatchingConfig()];
    [self notifySettingsChanged];
}

- (void)dimmingChanged:(id)sender {
    using namespace waveform_config;
    const NSInteger value = _playedDimmingSlider.integerValue;
    setConfigInt(kKeyPlayedDimming, value);
    _playedDimmingLabel.stringValue = [NSString stringWithFormat:@"%ld%%", (long)value];
    [self notifySettingsChanged];
}

- (void)cursorEffectChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyCursorEffect, _cursorEffectPopup.selectedTag);
    [self updatePlayedControls];
    [self notifySettingsChanged];
}

// Dimming and the effect apply while shading is on; BPM sync to the effects
// that pulse
- (void)updatePlayedControls {
    using namespace waveform_config;
    const bool shade = _shadePlayedCheckbox.state == NSControlStateValueOn;
    _playedDimmingSlider.enabled = shade;
    _cursorEffectPopup.enabled = shade;
    _bpmSyncCheckbox.enabled = shade && cursorEffectSyncsToBeat((int)_cursorEffectPopup.selectedTag);
}

// Without BPM Analyzer the group is greyed out; the length and colours
// follow the markers' switch. Following a new grid also applies to the
// mixer's beats and beat-synced effects, so it stays available.
- (void)updatePhraseControls {
    _phraseMarkersCheckbox.enabled = _haveBeatGrids;
    const BOOL on = _haveBeatGrids && _phraseMarkersCheckbox.state == NSControlStateValueOn;
    _phraseLengthPopup.enabled = on;
    _phraseColoursCheckbox.enabled = on;
    _phraseFollowCheckbox.enabled = _haveBeatGrids;
}

- (void)phraseLengthChanged:(id)sender {
    waveform_config::setConfigInt(waveform_config::kKeyPhraseLength, _phraseLengthPopup.selectedTag == 16 ? 16 : 32);
    [self notifySettingsChanged];
}

- (void)cacheSettingChanged:(id)sender {
    using namespace waveform_config;
    if (sender == _cacheSizeField) {
        setConfigInt(kKeyCacheSizeMB, _cacheSizeField.integerValue);
    } else if (sender == _retentionField) {
        setConfigInt(kKeyCacheRetentionDays, _retentionField.integerValue);
    }
}

- (void)clearCacheClicked:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Clear Waveform Cache";
    alert.informativeText = @"Are you sure you want to clear all cached waveforms? They will be regenerated as needed.";
    [alert addButtonWithTitle:@"Clear"];
    [alert addButtonWithTitle:@"Cancel"];

    if ([alert runModal] == NSAlertFirstButtonReturn) {
        getWaveformService().clearCache();
        [self updateCacheStatus];
    }
}

// No confirmation: only the entries of files that are gone go
- (void)clearMissingClicked:(id)sender {
    if (s_clearingMissing) return;
    s_clearingMissing = true;
    _clearMissingButton.enabled = NO;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        const auto result = getWaveformService().removeMissingFiles();
        dispatch_async(dispatch_get_main_queue(), ^{
            s_clearingMissing = false;
            [s_currentPage clearMissingFinishedRemoving:result.entriesRemoved bytes:result.bytesRemoved];
        });
    });
}

- (void)clearMissingFinishedRemoving:(size_t)entries bytes:(size_t)bytes {
    _clearMissingButton.enabled = YES;

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Clear Missing Files";
    alert.informativeText = entries == 0
        ? @"No missing files found."
        : [NSString stringWithFormat:@"Removed %lu %@ whose files are gone, freeing %@.", (unsigned long)entries,
                                     entries == 1 ? @"track" : @"tracks", formatCacheBytes(bytes)];
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
    [self updateCacheStatus];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

// Preferences page registration
namespace {
    class waveform_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[WaveformPreferences alloc] init]);
        }

        const char* get_name() override {
            return "Waveform Seekbar";
        }

        GUID get_guid() override {
            return waveform_config::guid_preferences_page;
        }

        GUID get_parent_guid() override {
            return preferences_page::guid_display;
        }
    };

    FB2K_SERVICE_FACTORY(waveform_preferences_page);
}
