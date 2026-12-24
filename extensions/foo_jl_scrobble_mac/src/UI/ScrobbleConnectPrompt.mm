//
//  ScrobbleConnectPrompt.mm
//  foo_jl_scrobble_mac
//

#import "ScrobbleConnectPrompt.h"
#import "../Services/ScrobbleAccount.h"

static const CGFloat kWidth = 320;

@interface ScrobbleConnectPrompt ()
@property (nonatomic, strong) ScrobbleAccount *account;
@property (nonatomic, copy) NSString *server;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *secret;
@end

@implementation ScrobbleConnectPrompt

+ (void)connect:(ScrobbleAccount *)account {
    ScrobbleConnectPrompt *prompt = [[self alloc] init];
    prompt.account = account;
    prompt.server = account.needsServer ? account.server : nil;
    prompt.username = account.username;

    // Nothing to ask: straight to the browser
    if (account.signInKind == ScrobbleSignInBrowser && !account.needsServer) {
        [prompt submit];
    } else {
        [prompt askWithError:nil];
    }
}

- (void)submit {
    [_account connectWithServer:_server username:_username secret:_secret completion:^(NSString *errorMessage) {
        if (errorMessage) [self askWithError:errorMessage];
    }];
}

- (void)askWithError:(NSString *)errorMessage {
    NSStackView *form = [[NSStackView alloc] init];
    form.orientation = NSUserInterfaceLayoutOrientationVertical;
    form.alignment = NSLayoutAttributeLeading;
    form.spacing = 4;

    NSTextField *serverField = nil, *usernameField = nil, *secretField = nil;
    if (_account.needsServer) {
        serverField = [self addField:[[NSTextField alloc] init] label:@"Server address" value:_server to:form];
        serverField.placeholderString = @"https://";
    }
    if (_account.signInKind == ScrobbleSignInHandlePassword) {
        usernameField = [self addField:[[NSTextField alloc] init] label:@"Handle" value:_username to:form];
        usernameField.placeholderString = @"name.bsky.social";
    }
    if (_account.signInKind != ScrobbleSignInBrowser) {
        secretField = [self addField:[[NSSecureTextField alloc] init] label:_account.secretLabel value:_secret to:form];
    }
    if (_account.helpURL) {
        NSButton *help = [NSButton buttonWithTitle:[NSString stringWithFormat:@"Get the %@...",
                                                    [self lowercasedFirst:_account.secretLabel]]
                                            target:self action:@selector(openHelp:)];
        help.controlSize = NSControlSizeSmall;
        help.font = [NSFont systemFontOfSize:11];
        [form addArrangedSubview:help];
    }
    [form layoutSubtreeIfNeeded];
    form.frame = NSMakeRect(0, 0, kWidth, form.fittingSize.height);

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Connect to %@", _account.name];
    alert.informativeText = errorMessage ?: _account.hint ?: @"";
    if (errorMessage) alert.alertStyle = NSAlertStyleWarning;
    alert.accessoryView = form;
    [alert addButtonWithTitle:@"Connect"];
    [alert addButtonWithTitle:@"Cancel"];
    [alert layout];
    alert.window.initialFirstResponder = serverField ?: usernameField ?: secretField;

    if ([alert runModal] != NSAlertFirstButtonReturn) return;
    _server = [serverField.stringValue copy];
    _username = [usernameField.stringValue copy];
    _secret = [secretField.stringValue copy];
    [self submit];
}

- (NSTextField *)addField:(NSTextField *)field label:(NSString *)label value:(NSString *)value to:(NSStackView *)form {
    NSTextField *caption = [NSTextField labelWithString:label];
    caption.font = [NSFont systemFontOfSize:11];
    [form addArrangedSubview:caption];

    field.stringValue = value ?: @"";
    [field.widthAnchor constraintEqualToConstant:kWidth].active = YES;
    [form addArrangedSubview:field];
    [form setCustomSpacing:10 afterView:field];
    return field;
}

/// "User token" -> "user token", "API key" stays
- (NSString *)lowercasedFirst:(NSString *)label {
    if ([label hasPrefix:@"API"]) return label;
    return [[label substringToIndex:1].lowercaseString stringByAppendingString:[label substringFromIndex:1]];
}

- (void)openHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:_account.helpURL]];
}

@end
