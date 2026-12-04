//
//  BCPreferences.mm
//  Preferences > Tools > Bandcamp: login, Test and Save, Remove, Refresh Collection.
//

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#import "../API/BCClient.h"
#import "../API/BCCredentials.h"
#import "../Services/BCCatalogue.h"
#import "../Services/BCWishlist.h"
#include "../Core/WishlistCore.h"
#import "../../../../shared/PreferencesCommon.h"

@interface BCPrefsFlippedView : NSView
@end
@implementation BCPrefsFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface BCPreferencesController : NSViewController <NSTextFieldDelegate>
@end

@implementation BCPreferencesController {
    NSTextField *_userField;
    NSSecureTextField *_passField;
    NSTextField *_status;
    NSButton *_saveButton;
    NSTextField *_wishlistField;
    NSTextField *_wishlistStatus;
    BOOL _wishlistInvalid;   // the red "enter a profile" text stays until the next edit
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)loadView {
    self.view = [[BCPrefsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 450, 300)];
    [self buildUI];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(catalogueChanged:)
                                               name:BCCatalogueDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(wishlistChanged:)
                                               name:BCWishlistDidChangeNotification object:nil];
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
    refresh.frame = NSMakeRect(fieldX + 202, y, 146, 24);
    [self.view addSubview:refresh];
    y += 32;

    _status = JLCreateHelperText(@"");
    _status.font = [NSFont systemFontOfSize:12];
    _status.frame = NSMakeRect(fieldX, y, 340, 16);
    [self.view addSubview:_status];
    if (BCCredentials.isConfigured) [self showCatalogueStatus];
    y += 24;

    NSTextField *help = [NSTextField wrappingLabelWithString:
        @"Use the username and password from Bandcamp's Fan Settings > Subsonic. They are stored in the macOS Keychain."];
    help.font = [NSFont systemFontOfSize:10];
    help.textColor = [NSColor tertiaryLabelColor];
    help.frame = NSMakeRect(x + JLPrefsIndent, y, 400, 30);
    [self.view addSubview:help];
    y += 44;

    // The wishlist is public: it needs a profile name, not the login.
    NSTextField *wishLabel = JLCreateLabel(@"Wishlist profile:");
    wishLabel.frame = NSMakeRect(x + JLPrefsIndent, y + 3, JLPrefsLabelWidth - JLPrefsIndent, 16);
    [self.view addSubview:wishLabel];
    _wishlistField = [[NSTextField alloc] initWithFrame:NSMakeRect(fieldX, y, 212, 22)];
    _wishlistField.placeholderString = @"bandcamp.com/yourname";
    _wishlistField.stringValue = BCWishlist.shared.profile;
    _wishlistField.delegate = self;
    _wishlistField.target = self;
    _wishlistField.action = @selector(wishlistProfileEdited:);
    [self.view addSubview:_wishlistField];
    NSButton *saveProfile = [NSButton buttonWithTitle:@"Save" target:self action:@selector(wishlistProfileEdited:)];
    saveProfile.frame = NSMakeRect(fieldX + 218, y - 1, 62, 24);
    [self.view addSubview:saveProfile];
    y += 28;

    _wishlistStatus = JLCreateHelperText(@"");
    _wishlistStatus.font = [NSFont systemFontOfSize:12];
    _wishlistStatus.frame = NSMakeRect(fieldX, y, 280, 16);
    [self.view addSubview:_wishlistStatus];
    [self showWishlistStatus];
}

// Applied by Save, by Return, or when editing ends; a repeat with the same name does nothing.
- (void)controlTextDidEndEditing:(NSNotification *)note {
    if (note.object == _wishlistField) [self wishlistProfileEdited:_wishlistField];
}

// Any edit ends the "invalid" state; the text is judged again when editing ends.
- (void)controlTextDidChange:(NSNotification *)note {
    if (note.object != _wishlistField || !_wishlistInvalid) return;
    _wishlistInvalid = NO;
    [self showWishlistStatus];
}

- (void)wishlistProfileEdited:(id)sender {
    NSString *typed = [_wishlistField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const std::string text = typed.UTF8String ?: "";
    // A typo, or a password typed here by mistake, changes nothing: only an empty field clears the profile.
    const BOOL isPassword = bcwish::typedIsSecret(text, _passField.stringValue.UTF8String ?: "") ||
                            bcwish::typedIsSecret(text, BCCredentials.password.UTF8String ?: "");
    if (isPassword || bcwish::classifyProfileInput(text) == bcwish::ProfileInput::Invalid) {
        _wishlistInvalid = YES;
        [self showWishlistText:@"Enter a Bandcamp profile name or link" color:NSColor.systemRedColor];
        return;
    }
    _wishlistInvalid = NO;
    NSString *name = [BCWishlist.shared applyProfileInput:typed];
    _wishlistField.stringValue = name;
    [self showWishlistStatus];
}

- (void)wishlistChanged:(NSNotification *)note {
    if (_wishlistInvalid) return;   // a change notification must not blank the red text
    [self showWishlistStatus];
}

- (void)showWishlistText:(NSString *)text color:(NSColor *)color {
    _wishlistStatus.stringValue = text;
    _wishlistStatus.textColor = color;   // system colors follow light and dark mode
}

- (void)showWishlistStatus {
    BCWishlist *wishlist = BCWishlist.shared;
    if (wishlist.profile.length == 0) { [self showWishlistText:@"" color:NSColor.secondaryLabelColor]; return; }
    NSString *problem = wishlist.statusText;
    const NSUInteger count = wishlist.albums.count;
    if (wishlist.refreshing) {
        [self showWishlistText:@"Loading…" color:NSColor.secondaryLabelColor];
    } else if (problem.length) {
        [self showWishlistText:problem color:NSColor.systemRedColor];
    } else {
        [self showWishlistText:[NSString stringWithFormat:@"%lu album%@", (unsigned long)count, count == 1 ? @"" : @"s"]
                         color:NSColor.secondaryLabelColor];
    }
}

// The saved password is never shown or put back into the field.
- (void)refreshPasswordPlaceholder {
    _passField.stringValue = @"";
    _passField.placeholderString = BCCredentials.password.length ? @"(stored in Keychain)" : @"";
}

- (void)showStatus:(NSString *)text color:(NSColor *)color {
    _status.stringValue = text;
    _status.textColor = color;
}

- (void)catalogueChanged:(NSNotification *)note {
    // A running login test keeps its own text.
    if (BCCredentials.isConfigured && _saveButton.enabled) [self showCatalogueStatus];
}

- (void)showCatalogueStatus {
    BCCatalogue *catalogue = BCCatalogue.shared;
    NSString *problem = catalogue.statusText;
    const NSUInteger count = catalogue.albums.count;
    if (catalogue.refreshing) {
        [self showStatus:@"Loading your collection…" color:NSColor.secondaryLabelColor];
    } else if (problem.length) {
        [self showStatus:problem color:BCCredentials.isConfigured ? NSColor.systemRedColor : NSColor.secondaryLabelColor];
    } else {
        [self showStatus:[NSString stringWithFormat:@"✓ Connected: %lu album%@", (unsigned long)count, count == 1 ? @"" : @"s"]
                   color:NSColor.systemGreenColor];
    }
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
        [self showStatus:@"Enter your username and password" color:NSColor.systemRedColor];
        return;
    }
    [self showStatus:@"Testing..." color:NSColor.secondaryLabelColor];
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
            [self showStatus:TextForFailure(result) color:NSColor.systemRedColor];
            return;
        }
        if (![BCCredentials saveUsername:user password:pass]) {
            [self showStatus:@"Keychain write failed" color:NSColor.systemRedColor];
            return;
        }
        [self refreshPasswordPlaceholder];
        // A different account has a different collection.
        if (![user isEqualToString:oldUser]) [BCCatalogue.shared clear];
        [BCCatalogue.shared refresh];
    });
}

- (void)remove:(id)sender {
    if (![BCCredentials clear]) {
        [self showStatus:@"Keychain removal failed" color:NSColor.systemRedColor];
        return;
    }
    [BCCatalogue.shared clear];
    _userField.stringValue = @"";
    [self refreshPasswordPlaceholder];
    [self showStatus:@"Removed" color:NSColor.secondaryLabelColor];
}

- (void)refreshCollection:(id)sender {
    if (!BCCredentials.isConfigured) { [self showCatalogueStatus]; return; }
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
