//
//  BCPreferences.mm
//  Preferences > Tools > Bandcamp: login, Test and Save, Remove, Refresh Collection.
//

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#import "../API/BCClient.h"
#import "../API/BCCredentials.h"
#import "../Services/BCCatalogue.h"
#import "../../../../shared/PreferencesCommon.h"

@interface BCPrefsFlippedView : NSView
@end
@implementation BCPrefsFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface BCPreferencesController : NSViewController
@end

@implementation BCPreferencesController {
    NSTextField *_userField;
    NSSecureTextField *_passField;
    NSTextField *_status;
    NSButton *_saveButton;
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView {
    self.view = [[BCPrefsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 450, 220)];
    [self buildUI];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(catalogueChanged:)
                                               name:BCCatalogueDidChangeNotification object:nil];
}

- (void)buildUI {
    CGFloat y = 10, x = JLPrefsLeftMargin, fieldX = x + JLPrefsLabelWidth;

    NSTextField *title = JLCreatePreferencesTitle(@"Bandcamp");
    title.frame = NSMakeRect(x, y, 400, 20);
    [self.view addSubview:title];
    y += 28;

    NSTextField *userLabel = JLCreateLabel(@"Username:");
    userLabel.frame = NSMakeRect(x + JLPrefsIndent, y + 3, JLPrefsLabelWidth - JLPrefsIndent, 16);
    [self.view addSubview:userLabel];
    _userField = [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, y, 280, 22)];
    _userField.stringValue = BCCredentials.username ?: @"";
    [self.view addSubview:_userField];
    y += 30;

    NSTextField *passLabel = JLCreateLabel(@"Password:");
    passLabel.frame = NSMakeRect(x + JLPrefsIndent, y + 3, JLPrefsLabelWidth - JLPrefsIndent, 16);
    [self.view addSubview:passLabel];
    _passField = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(fieldX, y, 280, 22)];
    [self.view addSubview:_passField];
    [self refreshPasswordPlaceholder];
    y += 34;

    _saveButton = [NSButton buttonWithTitle:@"Test and Save" target:self action:@selector(testAndSave:)];
    _saveButton.frame = NSMakeRect(fieldX, y, 110, 24);
    [self.view addSubview:_saveButton];
    NSButton *remove = [NSButton buttonWithTitle:@"Remove" target:self action:@selector(remove:)];
    remove.frame = NSMakeRect(fieldX + 118, y, 76, 24);
    [self.view addSubview:remove];
    NSButton *refresh = [NSButton buttonWithTitle:@"Refresh Collection" target:self action:@selector(refreshCollection:)];
    refresh.frame = NSMakeRect(fieldX + 202, y, 130, 24);
    [self.view addSubview:refresh];
    y += 32;

    _status = JLCreateHelperText(@"");
    _status.frame = NSMakeRect(fieldX, y, 340, 14);
    [self.view addSubview:_status];
    y += 24;

    NSTextField *help = [NSTextField wrappingLabelWithString:
        @"Use the username and password from Bandcamp's Fan Settings > Subsonic. They are stored in the macOS Keychain."];
    help.font = [NSFont systemFontOfSize:10];
    help.textColor = [NSColor tertiaryLabelColor];
    help.frame = NSMakeRect(x + JLPrefsIndent, y, 400, 30);
    [self.view addSubview:help];
}

// The saved password is never shown or put back into the field.
- (void)refreshPasswordPlaceholder {
    _passField.stringValue = @"";
    _passField.placeholderString = BCCredentials.password.length ? @"(stored in Keychain)" : @"";
}

- (void)catalogueChanged:(NSNotification *)note {
    if (BCCredentials.isConfigured) _status.stringValue = BCCatalogue.shared.statusText;
}

static NSString *Trimmed(NSString *s) {
    return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSString *TextForFailure(BCResult r) {
    return r == BCResultBadLogin ? @"Bandcamp didn't accept the login" : @"Can't reach Bandcamp";
}

- (void)testAndSave:(id)sender {
    NSString *user = Trimmed(_userField.stringValue);
    NSString *pass = Trimmed(_passField.stringValue);
    NSString *oldUser = BCCredentials.username ?: @"";
    if (pass.length == 0 && [user isEqualToString:oldUser]) pass = BCCredentials.password ?: @"";
    if (user.length == 0 || pass.length == 0) {
        _status.stringValue = @"Enter your username and password";
        return;
    }
    _status.stringValue = @"Testing...";
    _saveButton.enabled = NO;
    BCClient *client = BCClient.shared;
    const NSUInteger startVersion = BCCredentials.version;
    // ping accepts any login, so the second call is the real test.
    [client call:@"ping" params:@{} username:user password:pass completion:^(BCResult r1, NSData *) {
        if (r1 != BCResultOK) { [self finishTest:r1 user:user pass:pass oldUser:oldUser version:startVersion]; return; }
        [client call:@"getAlbumList2" params:@{ @"type": @"alphabeticalByName", @"size": @"1" }
            username:user password:pass completion:^(BCResult r2, NSData *data) {
            BCResult r = r2;
            if (r == BCResultOK && [BCResponseParser albumsFromListData:data] == nil) r = BCResultServerError;
            [self finishTest:r user:user pass:pass oldUser:oldUser version:startVersion];
        }];
    }];
}

- (void)finishTest:(BCResult)result user:(NSString *)user pass:(NSString *)pass oldUser:(NSString *)oldUser version:(NSUInteger)startVersion {
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_saveButton.enabled = YES;
        if (BCCredentials.version != startVersion) {
            // The login was removed or changed while testing: this result is out of date.
            self->_status.stringValue = @"";
            return;
        }
        if (result != BCResultOK) {
            self->_status.stringValue = TextForFailure(result);
            return;
        }
        if (![BCCredentials saveUsername:user password:pass]) {
            self->_status.stringValue = @"Keychain write failed";
            return;
        }
        [self refreshPasswordPlaceholder];
        self->_status.stringValue = @"Saved";
        // A different account has a different collection.
        if (![user isEqualToString:oldUser]) [BCCatalogue.shared clear];
        [BCCatalogue.shared refresh];
    });
}

- (void)remove:(id)sender {
    if (![BCCredentials clear]) {
        _status.stringValue = @"Keychain removal failed";
        return;
    }
    [BCCatalogue.shared clear];
    _userField.stringValue = @"";
    [self refreshPasswordPlaceholder];
    _status.stringValue = @"Removed";
}

- (void)refreshCollection:(id)sender {
    if (!BCCredentials.isConfigured) { _status.stringValue = BCCatalogue.shared.statusText; return; }
    _status.stringValue = @"Refreshing...";
    [BCCatalogue.shared refresh];
}

@end

namespace {
    // uuidgen: 230BA0E5-DE28-4114-A97D-DB4C6E8BF106
    static const GUID guid_bandcamp_preferences = {
        0x230ba0e5, 0xde28, 0x4114,
        {0xa9, 0x7d, 0xdb, 0x4c, 0x6e, 0x8b, 0xf1, 0x06}
    };

    class bandcamp_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[BCPreferencesController alloc] init]);
        }
        const char* get_name() override { return "Bandcamp"; }
        GUID get_guid() override { return guid_bandcamp_preferences; }
        GUID get_parent_guid() override { return preferences_page::guid_tools; }
    };

    FB2K_SERVICE_FACTORY(bandcamp_preferences_page);
}
