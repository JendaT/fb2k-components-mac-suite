//
//  RemotePreferences.mm
//  foo_jl_remote_mac
//

#import "RemotePreferences.h"
#include "../fb2k_sdk.h"
#include "../Integration/ComponentInfo.h"
#include "Bridge.h"
#include "remote/RemotePage.h"
#include "remote/fb2k/RemoteService.h"
#import "../../../../shared/PreferencesCommon.h"

#import <CoreImage/CoreImage.h>

#include <algorithm>

namespace {

jl::remote::RemotePage page() {
    return {jl::remote::remoteSettings(), jl::remote::remoteServer()};
}

} // namespace

// Uniquely-named flipped view (avoids ObjC runtime clashes across components)
@interface RemoteFlippedView : NSView
@end
@implementation RemoteFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface RemotePreferences () <NSTextFieldDelegate> {
    NSButton    *_enabledCheckbox;
    NSTextField *_portField;
    NSTextField *_statusLabel;
    NSTextField *_urlsLabel;
    NSImageView *_qrView;
    NSButton    *_newCodeButton;
    jl::ObserverList<>::Token _statusObserver;
}
@end

@implementation RemotePreferences

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)preferencesTitle { return @"LAN Remote"; }

- (void)loadView {
    RemoteFlippedView *view = [[RemoteFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 460, 516)];
    self.view = view;
    [self buildUI];

    __weak RemotePreferences *weakSelf = self;
    _statusObserver = jl::remote::remoteServer().statusChanged().add([weakSelf] { [weakSelf refresh]; });
    [self refresh];
}

// Addresses change with the network: list them again whenever the page shows.
- (void)viewWillAppear {
    [super viewWillAppear];
    [self refresh];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

- (void)buildUI {
    const std::vector<jl::SettingRow> rows = jl::remote::remotePageRows("this Mac");
    const auto row = [&rows](std::string_view id) -> const jl::SettingRow& {
        return *std::find_if(rows.begin(), rows.end(), [id](const jl::SettingRow& r) { return r.id == id; });
    };
    CGFloat y = 20;  // title as far from the top as foobar2000's own pages
    const CGFloat labelX = JLPrefsLeftMargin;
    const CGFloat controlX = 150;

    NSTextField *title = JLCreatePreferencesTitle(@(jl::remote::kPreferencesPageName));
    title.frame = NSMakeRect(labelX, y, 400, 20);
    [self.view addSubview:title];
    JLAddPreferencesInfoButton(self.view, title, self, @selector(showComponentInfo:));
    y += 30;

    // --- Server ---
    NSTextField *serverHeader = JLCreateSectionHeader(jl::ns(row(jl::remote::kServerHeading).label));
    serverHeader.frame = NSMakeRect(labelX, y, 200, 17);
    [self.view addSubview:serverHeader];
    y += 22;

    _enabledCheckbox = [NSButton checkboxWithTitle:jl::ns(row(jl::remote::kEnabledRow).label) target:self action:@selector(enabledChanged:)];
    _enabledCheckbox.frame = NSMakeRect(labelX + 10, y, 300, 20);
    [self.view addSubview:_enabledCheckbox];
    y += 28;

    const jl::SettingRow& port = row(jl::remote::kPortRow);
    NSTextField *portLabel = JLCreateLabel(jl::ns(port.label));
    portLabel.frame = NSMakeRect(labelX + 10, y + 3, 120, 17);
    [self.view addSubview:portLabel];
    _portField = [[NSTextField alloc] initWithFrame:NSMakeRect(controlX, y, 70, 22)];
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.allowsFloats = NO;
    formatter.usesGroupingSeparator = NO;
    formatter.minimum = @((int)port.low);
    formatter.maximum = @((int)port.high);
    _portField.formatter = formatter;
    _portField.delegate = self;
    _portField.target = self;
    _portField.action = @selector(portChanged:);
    _portField.toolTip = jl::ns(port.help);
    [self.view addSubview:_portField];
    y += 30;

    NSTextField *statusCaption = JLCreateLabel(jl::ns(row(jl::remote::kStatusRow).label));
    statusCaption.frame = NSMakeRect(labelX + 10, y, 120, 17);
    [self.view addSubview:statusCaption];
    _statusLabel = JLCreateLabel(@"");
    _statusLabel.textColor = [NSColor secondaryLabelColor];
    _statusLabel.frame = NSMakeRect(controlX, y, 290, 17);
    [self.view addSubview:_statusLabel];
    y += 34;

    // --- Phone ---
    NSTextField *phoneHeader = JLCreateSectionHeader(jl::ns(row(jl::remote::kPhoneHeading).label));
    phoneHeader.frame = NSMakeRect(labelX, y, 300, 17);
    [self.view addSubview:phoneHeader];
    y += 22;

    _urlsLabel = JLCreateLabel(@"");
    _urlsLabel.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    _urlsLabel.selectable = YES;
    _urlsLabel.frame = NSMakeRect(labelX + 10, y, 410, 40);
    [self.view addSubview:_urlsLabel];
    y += 46;

    _qrView = [[NSImageView alloc] initWithFrame:NSMakeRect(labelX + 10, y, 180, 180)];
    _qrView.imageScaling = NSImageScaleProportionallyUpOrDown;
    _qrView.toolTip = jl::ns(row(jl::remote::kLinksRow).help);
    [self.view addSubview:_qrView];
    y += 190;

    const jl::SettingRow& newCode = row(jl::remote::kNewCodeRow);
    _newCodeButton = [NSButton buttonWithTitle:jl::ns(newCode.label) target:self action:@selector(newPairingCode:)];
    _newCodeButton.frame = NSMakeRect(labelX + 4, y, 150, 28);
    [self.view addSubview:_newCodeButton];
    NSTextField *newCodeNote = JLCreateHelperText(jl::ns(newCode.help));
    newCodeNote.frame = NSMakeRect(labelX + 162, y + 8, 270, 14);
    [self.view addSubview:newCodeNote];
    y += 36;

    NSTextField *helper = JLCreateHelperText(jl::ns(row(jl::remote::kNoteRow).label));
    helper.frame = NSMakeRect(labelX + 10, y, 420, 42);
    [self.view addSubview:helper];
}

- (void)refresh {
    const jl::remote::RemotePage::State state = page().state();
    _enabledCheckbox.state = state.enabled ? NSControlStateValueOn : NSControlStateValueOff;
    if (_portField.currentEditor == nil) _portField.integerValue = state.port;
    _portField.enabled = state.portEnabled;
    _newCodeButton.enabled = state.newCodeEnabled;
    _statusLabel.stringValue = jl::ns(state.status);
    _urlsLabel.stringValue = jl::ns(state.links);
    _qrView.image = state.qrCode ? [self qrImageForString:jl::ns(*state.qrCode)] : nil;
}

- (nullable NSImage *)qrImageForString:(NSString *)string {
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [filter setValue:[string dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *code = filter.outputImage;
    if (!code) return nil;

    // Integral nearest-neighbour scale keeps module edges sharp for scanners.
    const CGFloat scale = 8;
    CIImage *scaled = [[code imageBySamplingNearest]
                       imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
    NSCIImageRep *rep = [NSCIImageRep imageRepWithCIImage:scaled];
    NSImage *image = [[NSImage alloc] initWithSize:rep.size];
    [image addRepresentation:rep];
    return image;
}

- (void)enabledChanged:(id)sender {
    page().setEnabled(_enabledCheckbox.state == NSControlStateValueOn);
    [self refresh];
}

- (void)newPairingCode:(id)sender {
    page().newPairingCode();
    [self refresh];
}

- (void)portChanged:(id)sender {
    switch (page().enterPort(_portField.integerValue)) {
        case jl::remote::RemotePage::PortEntry::Refused:
            _portField.integerValue = jl::remote::remoteSettings().port();
            break;
        case jl::remote::RemotePage::PortEntry::Unchanged:
            break;
        case jl::remote::RemotePage::PortEntry::Stored:
            [self refresh];
            break;
    }
}

// Commit the port when focus leaves the field, not only on Return.
- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (notification.object == _portField) [self portChanged:_portField];
}

@end

// --- Preferences page registration ---
namespace {
    class remote_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[RemotePreferences alloc] init]);
        }
        const char* get_name() override { return jl::remote::kPreferencesPageName; }
        GUID get_guid() override { return jl::remote::kPreferencesPageGuid; }
        GUID get_parent_guid() override { return preferences_page::guid_tools; }
    };
    FB2K_SERVICE_FACTORY(remote_preferences_page);
}
