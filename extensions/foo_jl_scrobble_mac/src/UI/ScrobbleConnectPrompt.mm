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
    if (account.signInKind == ScrobbleSignInBrowser && !account.needsServer && !account.needsSignIn) {
        [prompt submit];
    } else {
        [prompt askWithError:nil];
    }
}

+ (void)disconnect:(ScrobbleAccount *)account {
    NSUInteger queued = account.queuedCount;
    if (queued == 0) {
        [account disconnectDiscardingQueue:NO];
        return;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"%lu scrobbles have not been sent to %@ yet.",
                         (unsigned long)queued, account.name];
    alert.informativeText = @"Keep them until you connect again, or delete them?";
    [alert addButtonWithTitle:@"Disconnect and Keep"];
    [alert addButtonWithTitle:@"Disconnect and Delete"];
    [alert addButtonWithTitle:@"Cancel"];
    NSModalResponse response = [alert runModal];
    if (response == NSAlertThirdButtonReturn) return;
    [account disconnectDiscardingQueue:response == NSAlertSecondButtonReturn];
}

- (void)submit {
    [_account connectWithServer:_server username:_username secret:_secret completion:^(NSString *errorMessage) {
        // Not from here: the main dispatch queue would stand still while the alert is open
        if (errorMessage) [self performSelector:@selector(askWithError:) withObject:errorMessage afterDelay:0];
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
    // The alert sizes itself by the frame, which a stack view doesn't keep
    NSView *accessory = [[NSView alloc] init];
    form.translatesAutoresizingMaskIntoConstraints = NO;
    [accessory addSubview:form];
    [NSLayoutConstraint activateConstraints:@[
        [form.topAnchor constraintEqualToAnchor:accessory.topAnchor],
        [form.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor],
    ]];
    accessory.frame = NSMakeRect(0, 0, kWidth, ceil(form.fittingSize.height));

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Connect to %@", _account.name];
    alert.informativeText = errorMessage ?: _account.hint ?: @"";
    if (errorMessage) alert.alertStyle = NSAlertStyleWarning;
    if (form.arrangedSubviews.count > 0) alert.accessoryView = accessory;
    [alert addButtonWithTitle:@"Connect"];
    [alert addButtonWithTitle:@"Cancel"];
    if (_account.needsSignIn) [alert addButtonWithTitle:@"Disconnect"];
    [alert layout];
    alert.window.initialFirstResponder = serverField ?: usernameField ?: secretField;

    NSModalResponse response = [alert runModal];
    if (response == NSAlertThirdButtonReturn) [ScrobbleConnectPrompt disconnect:_account];
    if (response != NSAlertFirstButtonReturn) return;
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
