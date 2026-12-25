//
//  QueueManagerPreferences.mm
//  foo_jl_queue_manager
//
//  Preferences page for Queue Manager configuration
//

#import "QueueManagerPreferences.h"
#include "../fb2k_sdk.h"
#include "Bridge.h"
#include "queue_manager/AboutText.h"
#include "queue_manager/QueuePreferences.h"
#include "queue_manager/fb2k/StopAfterQueue.h"
#include "queue_manager/fb2k/StoredSettings.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"

using namespace jl::queue_manager;

// Flipped view for top-to-bottom layout (unique class name per extension)
@interface QueueManagerFlippedView : NSView
@end
@implementation QueueManagerFlippedView
- (BOOL)isFlipped { return YES; }
@end

@implementation QueueManagerPreferences {
    PreferencesPage _page;
    NSMutableDictionary<NSNumber *, NSButton *> *_switches;        // by index in _page.rows
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _page = preferencesPage([](bool on) { stop_after_queue::setEnabled(on); });
        _switches = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSString *)preferencesTitle {
    return jl::ns(_page.title);
}

- (void)viewWillAppear {
    [super viewWillAppear];
    // Menus can change settings while this page is not visible
    [self loadSettings];
}

- (void)loadView {
    self.view = [[QueueManagerFlippedView alloc] initWithFrame:NSMakeRect(0, 0, _page.size.w, _page.size.h)];
    [self buildUI];
    [self loadSettings];
}

- (void)addView:(NSView *)view at:(const jl::Rect &)box {
    view.frame = jl::cg(box);
    [self.view addSubview:view];
}

- (void)buildUI {
    NSTextField *title = JLCreatePreferencesTitle(jl::ns(_page.title));
    [self addView:title at:_page.titleBox];
    JLAddPreferencesInfoButton(self.view, title, self, @selector(showComponentInfo:));

    for (size_t i = 0; i < _page.rows.size(); i++) {
        const PlacedRow &placed = _page.rows[i];
        NSString *label = jl::ns(placed.row.label);
        if (placed.row.kind == jl::SettingRow::Kind::Heading) {
            [self addView:JLCreateSectionHeader(label) at:placed.box];
            continue;
        }
        NSButton *button = [[NSButton alloc] initWithFrame:NSZeroRect];
        button.buttonType = NSButtonTypeSwitch;
        button.title = label;
        button.target = self;
        button.action = @selector(switchChanged:);
        button.tag = (NSInteger)i;
        [self addView:button at:placed.box];
        _switches[@(i)] = button;
        if (!placed.row.help.empty()) [self addView:JLCreateHelperText(jl::ns(placed.row.help)) at:placed.help];
    }
}

- (void)loadSettings {
    [_switches enumerateKeysAndObjectsUsingBlock:^(NSNumber *index, NSButton *button, BOOL *stop) {
        const jl::SettingRow &row = self->_page.rows[index.unsignedIntegerValue].row;
        button.state = jl::settingValue(row, settings().store()) != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    }];
    [self updateEnabled];
}

- (void)updateEnabled {
    [_switches enumerateKeysAndObjectsUsingBlock:^(NSNumber *index, NSButton *button, BOOL *stop) {
        const jl::SettingRow &row = self->_page.rows[index.unsignedIntegerValue].row;
        button.enabled = !row.enabled || row.enabled(settings().store());
    }];
}

- (void)switchChanged:(NSButton *)sender {
    const PlacedRow &changed = _page.rows[(size_t)sender.tag];
    jl::changeSetting(changed.row, settings().store(), sender.state == NSControlStateValueOn ? 1 : 0);
    if (changed.decidesEnabled) [self updateEnabled];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

// Preferences page registration
namespace {
    // FROZEN: see Main.mm. Hand-typed but verified unique across the suite;
    // changing a registered page GUID gains nothing and risks stale state.
    static const GUID guid_queue_manager_preferences = {
        0x7F3A2B1C, 0x4D5E, 0x6F78,
        {0x9A, 0xBC, 0xDE, 0xF0, 0x12, 0x34, 0x56, 0x78}
    };

    class queue_manager_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[QueueManagerPreferences alloc] init]);
        }

        const char* get_name() override {
            return kComponentName;
        }

        GUID get_guid() override {
            return guid_queue_manager_preferences;
        }

        GUID get_parent_guid() override {
            return preferences_page::guid_display;
        }
    };

    FB2K_SERVICE_FACTORY(queue_manager_preferences_page);
}
