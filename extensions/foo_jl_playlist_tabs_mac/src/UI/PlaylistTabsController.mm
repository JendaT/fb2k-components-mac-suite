//
//  PlaylistTabsController.mm
//  foo_jl_playlist_tabs
//

#include "../fb2k_sdk.h"
#import "PlaylistTabsController.h"
#import "PlaylistTabsView.h"
#include "Bridge.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
#include "playlist_tabs/fb2k/SdkPlaylists.h"

using namespace jl::playlist_tabs;

namespace {

NSTextField *addField(NSStackView *stack, NSString *label, const std::string &value, NSString *placeholder) {
    NSTextField *field = [NSTextField textFieldWithString:jl::ns(value)];
    field.placeholderString = placeholder;
    field.accessibilityLabel = label;
    [field.widthAnchor constraintEqualToConstant:320].active = YES;
    [stack addArrangedSubview:[NSTextField labelWithString:label]];
    [stack addArrangedSubview:field];
    [stack setCustomSpacing:10 afterView:field];
    return field;
}

class PanelDisplay final : public TabsDisplay {
public:
    __weak PlaylistTabsView *view = nil;

    void show(const TabList &list) override { [view showList:list]; }

    void askName(const std::string &current, std::function<void(std::string)> named) override {
        NSWindow *window = view.window;
        if (!window) return;
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Rename Playlist";
        [alert addButtonWithTitle:@"Rename"];
        [alert addButtonWithTitle:@"Cancel"];
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 230, 22)];
        field.stringValue = jl::ns(current);
        field.accessibilityLabel = @"Name";
        alert.accessoryView = field;
        alert.window.initialFirstResponder = field;
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn) named(jl::str(field.stringValue));
        }];
    }

    void askAutoplaylist(const AutoplaylistSpec &start, std::function<void(AutoplaylistSpec)> made) override {
        NSWindow *window = view.window;
        if (!window) return;
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"New Autoplaylist";
        alert.informativeText = @"It holds the tracks of the library that match the query, and follows the library.";
        [alert addButtonWithTitle:@"Create"];
        [alert addButtonWithTitle:@"Cancel"];
        NSStackView *stack = [[NSStackView alloc] init];
        stack.orientation = NSUserInterfaceLayoutOrientationVertical;
        stack.alignment = NSLayoutAttributeLeading;
        stack.spacing = 4;
        NSTextField *name = addField(stack, @"Name", start.name, nil);
        NSTextField *query = addField(stack, @"Query", start.query, @"%rating% IS 5");
        NSTextField *sort = addField(stack, @"Sort by (optional)", start.sort, @"%album artist% - %date%");
        [stack setFrameSize:stack.fittingSize];
        alert.accessoryView = stack;
        alert.window.initialFirstResponder = query;
        name.nextKeyView = query;
        query.nextKeyView = sort;
        sort.nextKeyView = name;
        [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn) {
                made({.name = jl::str(name.stringValue), .query = jl::str(query.stringValue), .sort = jl::str(sort.stringValue)});
            }
        }];
    }
};

}  // namespace

@implementation PlaylistTabsController {
    PanelDisplay _display;
    std::unique_ptr<TabsModel> _model;  // declared after _display, which it uses, so that it is destroyed first
    jl::ObserverList<>::Token _changes;
}

- (void)loadView {
    __weak PlaylistTabsController *weakSelf = self;
    jl::PromptOptions prompts;
    prompts.place = jl::PromptOptions::Place::Sheet;
    prompts.window = [weakSelf] { return (__bridge void *)weakSelf.view.window; };
    _model = std::make_unique<TabsModel>(makeSdkPlaylists(jl::fb2kx::makeConsoleLog("[Playlist Tabs]")), jl::makeExecutor(),
                                         jl::makePrompts(prompts), _display);

    PlaylistTabsView *view = [[PlaylistTabsView alloc] initWithModel:*_model];
    _display.view = view;
    self.view = view;

    _changes = playlistChanges().add([weakSelf] {
        if (PlaylistTabsController *controller = weakSelf) controller->_model->playlistsChanged();
    });
    _model->refresh();
}

- (void)dealloc {
    [_display.view clearModel];
}

@end
