//
//  RemotePreferences.mm
//  foo_jl_remote_mac
//

#import "RemotePreferences.h"
#include "../fb2k_sdk.h"
#include "../Integration/ComponentInfo.h"
#include "Bridge.h"
#include "remote/fb2k/RemoteService.h"
#import "../../../../shared/PreferencesCommon.h"

#import <CoreImage/CoreImage.h>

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
    CGFloat y = 20;  // title as far from the top as foobar2000's own pages
    const CGFloat labelX = JLPrefsLeftMargin;
    const CGFloat controlX = 150;

    NSTextField *title = JLCreatePreferencesTitle(@"LAN Remote");
    title.frame = NSMakeRect(labelX, y, 400, 20);
    [self.view addSubview:title];
    JLAddPreferencesInfoButton(self.view, title, self, @selector(showComponentInfo:));
    y += 30;

    // --- Server ---
    NSTextField *serverHeader = JLCreateSectionHeader(@"Server");
    serverHeader.frame = NSMakeRect(labelX, y, 200, 17);
    [self.view addSubview:serverHeader];
    y += 22;

    _enabledCheckbox = [NSButton checkboxWithTitle:@"Enable remote control" target:self action:@selector(enabledChanged:)];
    _enabledCheckbox.frame = NSMakeRect(labelX + 10, y, 300, 20);
    [self.view addSubview:_enabledCheckbox];
    y += 28;

    NSTextField *portLabel = JLCreateLabel(@"Port:");
    portLabel.frame = NSMakeRect(labelX + 10, y + 3, 120, 17);
    [self.view addSubview:portLabel];
    _portField = [[NSTextField alloc] initWithFrame:NSMakeRect(controlX, y, 70, 22)];
    NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
    formatter.allowsFloats = NO;
    formatter.usesGroupingSeparator = NO;
    formatter.minimum = @(jl::remote::kMinPort);
    formatter.maximum = @(jl::remote::kMaxPort);
    _portField.formatter = formatter;
    _portField.delegate = self;
    _portField.target = self;
    _portField.action = @selector(portChanged:);
    _portField.toolTip = @"TCP port the remote listens on (1024-65535)";
    [self.view addSubview:_portField];
    y += 30;

    NSTextField *statusCaption = JLCreateLabel(@"Status:");
    statusCaption.frame = NSMakeRect(labelX + 10, y, 120, 17);
    [self.view addSubview:statusCaption];
    _statusLabel = JLCreateLabel(@"");
    _statusLabel.textColor = [NSColor secondaryLabelColor];
    _statusLabel.frame = NSMakeRect(controlX, y, 290, 17);
    [self.view addSubview:_statusLabel];
    y += 34;

    // --- Phone ---
    NSTextField *phoneHeader = JLCreateSectionHeader(@"Open on your phone");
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
    _qrView.toolTip = @"Scan with the phone's camera";
    [self.view addSubview:_qrView];
    y += 190;

    _newCodeButton = [NSButton buttonWithTitle:@"New pairing code" target:self action:@selector(newPairingCode:)];
    _newCodeButton.frame = NSMakeRect(labelX + 4, y, 150, 28);
    [self.view addSubview:_newCodeButton];
    NSTextField *newCodeNote = JLCreateHelperText(@"Signs out every paired phone.");
    newCodeNote.frame = NSMakeRect(labelX + 162, y + 8, 270, 14);
    [self.view addSubview:newCodeNote];
    y += 36;

    NSTextField *helper = JLCreateHelperText(
        @"The phone must be on the same Wi-Fi as this Mac. Only devices on the local\n"
        @"network can connect. In Chrome, use ⋮ > Add to Home screen for an app icon.\n"
        @"Volume range and step size are set in the remote's own settings.");
    helper.frame = NSMakeRect(labelX + 10, y, 420, 42);
    [self.view addSubview:helper];
}

- (void)refresh {
    jl::remote::HttpServer& server = jl::remote::remoteServer();
    const bool enabled = jl::remote::remoteSettings().enabled();

    _enabledCheckbox.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    if (_portField.currentEditor == nil) _portField.integerValue = jl::remote::remoteSettings().port();
    _portField.enabled = enabled;
    _newCodeButton.enabled = enabled;
    _statusLabel.stringValue = jl::ns(server.status().text);

    NSArray<NSString *> *urls = server.status().listening ? jl::ns(server.links()) : @[];
    if (urls.count > 0) {
        _urlsLabel.stringValue = [urls componentsJoinedByString:@"\n"];
        _qrView.image = [self qrImageForString:urls.firstObject];
    } else if (!enabled) {
        _urlsLabel.stringValue = @"Turn on remote control to get the link and QR code";
        _qrView.image = nil;
    } else {
        _urlsLabel.stringValue = server.status().listening ? @"No local network connection found" : @"—";
        _qrView.image = nil;
    }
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
    jl::remote::remoteSettings().setEnabled(_enabledCheckbox.state == NSControlStateValueOn);
    jl::remote::remoteServer().apply();
    [self refresh];
}

- (void)newPairingCode:(id)sender {
    jl::remote::remoteServer().resetPairingToken();
    [self refresh];
}

- (void)portChanged:(id)sender {
    const NSInteger port = _portField.integerValue;
    if (port < jl::remote::kMinPort || port > jl::remote::kMaxPort) {
        _portField.integerValue = jl::remote::remoteSettings().port();
        return;
    }
    if (port == jl::remote::remoteSettings().port()) return;
    jl::remote::remoteSettings().setPort((int)port);
    jl::remote::remoteServer().apply();
    [self refresh];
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
