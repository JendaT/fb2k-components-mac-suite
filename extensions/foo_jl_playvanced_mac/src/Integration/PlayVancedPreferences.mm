//
//  PlayVancedPreferences.mm
//  foo_jl_playvanced_mac
//

#import "PlayVancedPreferences.h"
#include "../fb2k_sdk.h"
#import "PVSpectrumFeed.h"
#import "../../../../shared/PreferencesCommon.h"

@interface PVPrefsFlippedView : NSView
@end
@implementation PVPrefsFlippedView
- (BOOL)isFlipped { return YES; }
@end

@implementation PlayVancedPreferences {
    NSButton *_spectrumCheck;
    NSTextField *_opacityLabel;
    NSSlider *_opacitySlider;
    NSTextField *_opacityValue;
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (NSString *)preferencesTitle { return @"PlayVanced"; }

- (void)loadView {
    self.view = [[PVPrefsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 450, 160)];
    CGFloat y = 10, x = JLPrefsLeftMargin;

    NSTextField *title = JLCreatePreferencesTitle(@"PlayVanced");
    title.frame = NSMakeRect(x, y, 400, 20);
    [self.view addSubview:title];
    y += 28;

    _spectrumCheck = [NSButton checkboxWithTitle:@"Show spectrum behind the bar" target:self action:@selector(toggleSpectrum:)];
    _spectrumCheck.frame = NSMakeRect(x, y, 380, 18);
    [self.view addSubview:_spectrumCheck];
    y += 22;

    NSTextField *help = JLCreateHelperText(@"Animated frequency bars while a track plays, coloured from the album art.");
    help.frame = NSMakeRect(x + JLPrefsIndent, y, 400, 16);
    [self.view addSubview:help];
    y += 28;

    _opacityLabel = JLCreateLabel(@"Opacity:");
    _opacityLabel.frame = NSMakeRect(x + JLPrefsIndent, y + 2, 60, 16);
    [self.view addSubview:_opacityLabel];

    _opacitySlider = [NSSlider sliderWithValue:[PVSpectrumFeed spectrumOpacity] minValue:10 maxValue:100
                                        target:self action:@selector(opacityChanged:)];
    _opacitySlider.continuous = YES;
    _opacitySlider.frame = NSMakeRect(x + JLPrefsIndent + 64, y, 220, 20);
    [self.view addSubview:_opacitySlider];

    _opacityValue = JLCreateLabel(@"");
    _opacityValue.alignment = NSTextAlignmentRight;
    _opacityValue.frame = NSMakeRect(x + JLPrefsIndent + 64 + 224, y + 2, 44, 16);
    [self.view addSubview:_opacityValue];

    [self syncCheckbox];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(syncCheckbox)
                                                 name:PVSpectrumEnabledDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(syncOpacity)
                                                 name:PVSpectrumOpacityDidChangeNotification object:nil];
}

- (void)syncCheckbox {
    BOOL on = [PVSpectrumFeed spectrumEnabled];
    _spectrumCheck.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    _opacitySlider.enabled = on;
    _opacityLabel.alphaValue = on ? 1.0 : 0.4;
    _opacityValue.alphaValue = on ? 1.0 : 0.4;
    [self syncOpacity];
}

- (void)syncOpacity {
    NSInteger pct = [PVSpectrumFeed spectrumOpacity];
    if ((NSInteger)llround(_opacitySlider.doubleValue) != pct) _opacitySlider.doubleValue = (double)pct;
    _opacityValue.stringValue = [NSString stringWithFormat:@"%ld%%", (long)pct];
}

- (void)opacityChanged:(id)sender {
    [PVSpectrumFeed setSpectrumOpacity:(NSInteger)llround(_opacitySlider.doubleValue)];
}

- (void)toggleSpectrum:(id)sender {
    [PVSpectrumFeed setSpectrumEnabled:_spectrumCheck.state == NSControlStateValueOn];
}

@end

namespace {
    // uuidgen: 5B4086C4-4CEF-4352-9B78-5673446B332B
    static const GUID guid_playvanced_preferences = {
        0x5b4086c4, 0x4cef, 0x4352,
        {0x9b, 0x78, 0x56, 0x73, 0x44, 0x6b, 0x33, 0x2b}
    };

    class playvanced_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[PlayVancedPreferences alloc] init]);
        }
        const char* get_name() override { return "PlayVanced"; }
        GUID get_guid() override { return guid_playvanced_preferences; }
        GUID get_parent_guid() override { return preferences_page::guid_display; }
    };

    FB2K_SERVICE_FACTORY(playvanced_preferences_page);
}
