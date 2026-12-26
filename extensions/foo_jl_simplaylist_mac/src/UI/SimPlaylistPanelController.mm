//
//  SimPlaylistPanelController.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistPanelController.h"
#import "SimPlaylistController.h"
#include "../Integration/PanelPartsService.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SearchPageShortcut.h"
#import "../Integration/WelcomeCoordinator.h"
#include "../../../../shared/mac/Bridge.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/fb2k/PanelController.h"

#include <memory>

using jl::simplaylist::PanelInput;
using jl::simplaylist::SearchMove;

@implementation SimPlaylistPanelController {
    jl::HostParameters _words;
    std::unique_ptr<simplaylist::PanelWindow> _window;
    std::shared_ptr<PanelInput> _input;
}

@synthesize backToResults = _backToResults;
@synthesize switchSource = _switchSource;
@synthesize toField = _toField;

- (instancetype)initWithParameters:(NSDictionary *)words {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _words = jl::hostParameters(words);
        __weak SimPlaylistPanelController *weakSelf = self;
        simplaylist::PanelAround around;
        around.landed = [weakSelf] {
            if (SimPlaylistPanelController *panel = weakSelf) simplaylist::welcomeNoteLanded(panel->_window->list());
        };
        around.embeddedSearch = [weakSelf](SearchMove move) { return [weakSelf goToSearch:move]; };
        around.backToResults = [weakSelf] { simplaylist::runBackToResults(weakSelf.view.window); };
        _window = std::make_unique<simplaylist::PanelWindow>(std::move(around));
        _input = jl::simplaylist::makePanelController(*_window, simplaylist::panelParts(), _words);
    }
    return self;
}

- (void)dealloc {
    _window->close();
}

- (void)loadView {
    self.view = _window->open(_input);
    SimPlaylistNotePanel(self);
    // Cmd+Shift+F in this window goes to its search field: the app's one monitor, from the first panel.
    simplaylist::installSearchPageShortcut();
}

- (std::optional<bool>)goToSearch:(SearchMove)move {
    switch (move) {
        case SearchMove::Back:
            if (!_backToResults) return std::nullopt;
            _backToResults();
            return true;
        case SearchMove::PreviousSource:
        case SearchMove::NextSource:
            if (!_switchSource) return std::nullopt;
            return _switchSource(move == SearchMove::PreviousSource ? -1 : 1) == YES;
        case SearchMove::Field:
            if (!_toField) return std::nullopt;
            _toField();
            return true;
    }
    return std::nullopt;
}

- (NSView *)listView {
    (void)self.view;
    return _window->list();
}

- (BOOL)showsBrowserPlaylist {
    const std::optional<size_t> shown = _input->playlist();
    return shown && simplaylist::browsingOn() && shown == simplaylist::findRole(jl::simplaylist::PanelRole::Browser);
}

- (BOOL)isBrowserPanel {
    return jl::simplaylist::parsePanelHostParams(_words).bind == jl::simplaylist::PanelBindKind::Browser;
}

- (simplaylist::PanelWindow &)window {
    return *_window;
}

- (const std::shared_ptr<PanelInput> &)input {
    return _input;
}

@end

SimPlaylistPanelViewController *SimPlaylistMakePanel(NSDictionary *words) {
#if SIMPLAYLIST_PROBE
    // The probe reads the parts of this one.
    return [[SimPlaylistController alloc] initWithParameters:words];
#else
    return [[SimPlaylistPanelController alloc] initWithParameters:words];
#endif
}
