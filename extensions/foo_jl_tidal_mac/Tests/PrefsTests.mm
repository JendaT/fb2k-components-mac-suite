//
//  PrefsTests.mm
//  foo_jl_tidal_mac
//
//  The preferences page: its account part in the scenarios of
//  core/tidal/tests/AccountScenarios.h, on the real sign-in with stand-ins for
//  all that is outside; its texts and what each setting stores and does. With
//  two paths the program writes the recorded texts there instead of comparing
//  with them.
//

#include "../src/fb2k_sdk.h"
#include "AuthRig.h"
#include "../../../core/tidal/fb2k/tests/FakePlayer.h"
#include "../../../core/tidal/tests/AccountScenarios.h"
#import "../src/UI/TidalPreferencesController.h"
#include "tidal/fb2k/TidalConfig.h"

#include "tidal/fb2k/TidalHost.h"

// The page asks for neither.
jl::tidal::TidalPlatform jl::tidal::tidalPlatform() { throw std::logic_error("not here"); }
extern "C" void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

using namespace jl::tidal;
using jl::ns;
using jl::str;
using jl::tidal::player::world;

#pragma mark - The account

static MacRig *g_macRig = nullptr;

static std::string colorName(NSColor *color) {
    const std::pair<NSColor *, const char *> all[] = {{NSColor.labelColor, "label"},          {NSColor.secondaryLabelColor, "secondary"},
                                                      {NSColor.tertiaryLabelColor, "tertiary"}, {NSColor.systemRedColor, "red"},
                                                      {NSColor.systemOrangeColor, "orange"},    {NSColor.systemYellowColor, "yellow"}};
    for (const auto &[known, name] : all) {
        if ([known isEqual:color]) return name;
    }
    return "another";
}

struct MacPage final : account::Page {
    JLTidalPreferencesController *controller = nil;

    void open() override {
        controller = [[JLTidalPreferencesController alloc] init];
        (void)controller.view;
    }
    void close() override { controller = nil; }
    template <class T = NSTextField> T *part(const char *name) { return [controller valueForKey:@(name)]; }
    void press(account::Button button) override {
        const char *const names[] = {"authButton", "browserButton", "reconnectButton", "browserFinishButton", "browserCancelButton"};
        NSButton *const b = part<NSButton>(names[static_cast<int>(button)]);
        if (b.isEnabled) [b sendAction:b.action to:b.target];
    }
    void paste(const std::string &text) override { part("browserPasteField").stringValue = ns(text); }
    void tick() override {
        SEL const update = NSSelectorFromString(@"updateAuthUI");
        ((void (*)(id, SEL))[controller methodForSelector:update])(controller, update);
    }
    std::optional<std::string> shownText(const char *name) {
        NSTextField *const label = part(name);
        return label.isHidden ? std::nullopt : std::optional(str(label.stringValue));
    }
    std::optional<account::ButtonLook> shownButton(const char *name) {
        NSButton *const b = part<NSButton>(name);
        if (b.isHidden) return std::nullopt;
        return account::ButtonLook{str(b.title), static_cast<bool>(b.isEnabled)};
    }
    account::PageLook look() override {
        account::PageLook out{.name = str(part("usernameLabel").stringValue),
                              .status = str(part("authStatusLabel").stringValue),
                              .statusColor = colorName(part("authStatusLabel").textColor),
                              .token = shownText("tokenStatusLabel"),
                              .tokenColor = colorName(part("tokenStatusLabel").textColor),
                              .kind = shownText("signInTypeLabel"),
                              .code = shownText("userCodeLabel"),
                              .reconnect = shownButton("reconnectButton"),
                              .browser = shownButton("browserButton"),
                              .account = shownButton("authButton"),
                              .isStacked = part<NSStackView>("authButtonRow").orientation == NSUserInterfaceLayoutOrientationVertical,
                              .isBusy = !part<NSView>("authSpinner").isHidden,
                              .message = shownText("browserMessageLabel")};
        if (!part<NSView>("browserPanel").isHidden) {
            NSTextField *const field = part("browserPasteField");
            out.pasting = {str(field.stringValue), static_cast<bool>(field.isEnabled), !part<NSView>("browserSpinner").isHidden};
            if ([part<NSButton>("browserFinishButton") isEnabled] != field.isEnabled) out.pasting->pasted += " !! the button differs";
        }
        return out;
    }
};

#pragma mark - The rest of the page

static std::string g_page;
static void say(const std::string &line) { g_page += line + "\n"; }

/// Every text of the page, from the top.
static void writeTexts(NSView *view) {
    for (NSView *part in view.subviews) {
        if (NSPopUpButton *const popup = [part isKindOfClass:NSPopUpButton.class] ? (NSPopUpButton *)part : nil) {
            say("  popup: " + jl::text::join(jl::strs(popup.itemTitles), " | ") + " at " + std::to_string(popup.indexOfSelectedItem));
        } else if (NSButton *const button = [part isKindOfClass:NSButton.class] ? (NSButton *)part : nil) {
            const bool isBox = [button.cell showsStateBy] & NSContentsCellMask && button.imagePosition != NSNoImage && button.title.length > 0;
            say("  " + std::string(isBox ? button.state == NSControlStateValueOn ? "[x] " : "[ ] " : "button ") + str(button.title));
        } else if ([part isKindOfClass:NSTextField.class]) {
            NSTextField *const field = (NSTextField *)part;
            say("  \"" + str(field.stringValue) + "\"" + (field.placeholderString.length ? " (" + str(field.placeholderString) + ")" : ""));
        } else {
            writeTexts(part);
        }
    }
}

static std::optional<std::string> g_picked;
@interface FolderPanel : NSObject
@property (nonatomic) BOOL canChooseFiles, canChooseDirectories, canCreateDirectories, allowsMultipleSelection;
@property (nonatomic, copy) NSString *message;
@property (nonatomic, copy) NSURL *directoryURL, *URL;
@end
@implementation FolderPanel
- (NSModalResponse)runModal {
    if (self.canChooseFiles || !self.canChooseDirectories || !self.canCreateDirectories || self.allowsMultipleSelection) say("!! another kind of panel");
    say("  panel \"" + str(self.message) + "\" in \"" + str(self.directoryURL.path) + "\"");
    if (!g_picked) return NSModalResponseCancel;
    self.URL = [NSURL fileURLWithPath:ns(*g_picked) isDirectory:YES];
    return NSModalResponseOK;
}
@end

static void pressAll(NSView *view, NSString *title, NSInteger *skip) {
    for (NSView *part in view.subviews) {
        NSButton *const button = [part isKindOfClass:NSButton.class] ? (NSButton *)part : nil;
        if ([button.title isEqual:title] && (*skip)-- == 0) [button sendAction:button.action to:button.target];
        pressAll(part, title, skip);
    }
}

struct PageTest {
    JLTidalPreferencesController *page = nil;

    void open() {
        page = [[JLTidalPreferencesController alloc] init];
        (void)page.view;
    }
    void press(NSString *title, NSInteger which) {
        say("> " + str(title) + " " + std::to_string(which));
        pressAll(page.view, title, &which);
    }
    void folders() {
        for (const char *name : {"libraryPathField", "incomePathField"}) {
            NSTextField *const field = [page valueForKey:@(name)];
            say("  " + str(field.stringValue) + " (" + colorName(field.textColor) + ")");
        }
        say("  stored \"" + TidalConfig::getLibraryRoot() + "\", \"" + TidalConfig::getIncomeFolder() + "\"");
    }
    void toggle(const char *name) {
        NSButton *const box = [page valueForKey:@(name)];
        box.state = box.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        say("> " + std::string(name) + (box.state == NSControlStateValueOn ? " on" : " off"));
        const auto epoch = ::tidal::sharedStreamCache().currentEpoch();
        world().written.clear();
        [box sendAction:box.action to:box.target];
        g_page += world().written;
        if (const auto cleared = ::tidal::sharedStreamCache().currentEpoch() - epoch) say("  streams cleared " + std::to_string(cleared));
        say(std::string("  debug ") + (TidalConfig::isDebugLoggingEnabled() ? "on" : "off") + ", DASH " + (TidalConfig::isDASHEnabled() ? "on" : "off") +
            ", ReplayGain " + (TidalConfig::isReplayGainEnabled() ? "on" : "off"));
    }

    void run() {
        ::tidal::setLogBackend([](LogLevel level, const char *line) { world().line(std::string(level == LogLevel::Error ? "log E " : "log ") + (line + 8)); });
        const auto settings = fb2k::configStore::get();
        TidalConfig::setDebugLoggingEnabled(false);
        say("== the page");
        open();
        writeTexts(page.view);
        say("== the page with downloads");
        settings->setConfigBool("tidal.TI_download_on", true);
        TidalConfig::setIncomeFolder("/music/in");
        open();
        writeTexts(page.view);
        folders();

        say("== qualities");
        NSPopUpButton *quality = nil;
        for (int stored = 0; stored < 7; ++stored) {
            settings->setConfigInt("tidal.preferred_quality", stored);
            open();
            quality = [page valueForKey:@"qualityPopup"];
            say("  stored " + std::to_string(stored) + ": " + std::to_string(quality.indexOfSelectedItem));
        }
        for (NSInteger i = 0; i < quality.numberOfItems; ++i) {
            [quality selectItemAtIndex:i];
            [quality sendAction:quality.action to:quality.target];
            say("  chosen " + std::to_string(i) + ": " + std::to_string(settings->getConfigInt("tidal.preferred_quality", -1)));
        }

        say("== the status line");
        NSPopUpButton *display = nil;
        for (int stored = -1; stored < 4; ++stored) {
            settings->setConfigInt("tidal.signin_display", stored);
            open();
            display = [page valueForKey:@"signInDisplayPopup"];
            say("  stored " + std::to_string(stored) + ": " + std::to_string(display.indexOfSelectedItem));
        }
        __block int told = 0;
        id const observer = [NSNotificationCenter.defaultCenter addObserverForName:JLTidalAuthStateDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *) { ++told; }];
        for (NSInteger i = 0; i < display.numberOfItems; ++i) {
            [display selectItemAtIndex:i];
            [display sendAction:display.action to:display.target];
            say("  chosen " + std::to_string(i) + ": " + std::to_string(settings->getConfigInt("tidal.signin_display", -1)) + ", told " + std::to_string(told));
        }
        [NSNotificationCenter.defaultCenter removeObserver:observer];

        say("== boxes");
        file_info_impl info;
        replaygain_info gain = replaygain_info_invalid;
        gain.m_track_gain = -7;
        info.set_replaygain(gain);
        world().stored = {{"tidal://track/1", info}, {"tidal://track/2", info}, {"/a.flac", info}};
        world().playlists = {{"tidal://track/1", "/a.flac"}, {"tidal://track/2", "tidal://track/1"}};
        for (const char *name : {"debugCheckbox", "debugCheckbox", "dashCheckbox", "dashCheckbox", "replayGainCheckbox", "replayGainCheckbox", "replayGainCheckbox"}) toggle(name);
        toggle("replayGainCheckbox");
        world().hintFailure = "no hints";
        toggle("replayGainCheckbox");
        world().hintFailure.clear();
        world().written.clear();

        say("== folders");
        for (NSInteger which : {0, 1}) {
            g_picked = std::nullopt;
            press(@"Choose…", which);
            folders();
            g_picked = "/music/Složka " + std::to_string(which);
            press(@"Choose…", which);
            folders();
        }
        press(@"Clear", 0);
        folders();
        press(@"Clear", 1);
        folders();
        press(@"Choose…", 1);
        page = nil;
    }
};

#pragma mark -

extern "C" foobar2000_client *foobar2000_get_interface(foobar2000_api *, void *);

static std::map<std::string, std::string> readSections(const char *path) {
    std::map<std::string, std::string> out;
    std::ifstream in(path, std::ios::binary);
    for (std::string line, name; std::getline(in, line);) {
        if (line.starts_with("== ")) name = line.substr(3);
        else if (!line.starts_with("#")) out[name] += line + "\n";
    }
    return out;
}
static std::map<std::string, std::string> sectionsOf(const std::string &text) {
    std::map<std::string, std::string> out;
    std::string name;
    for (const std::string &line : jl::tidal::player::writtenLines(text)) {
        if (line.starts_with("== ")) name = line.substr(3);
        else out[name] += line + "\n";
    }
    return out;
}
static void compare(const std::map<std::string, std::string> &is, const std::map<std::string, std::string> &was) {
    CHECK_EQ(is.size(), was.size(), "every scenario recorded");
    for (const auto &[name, content] : is) {
        const auto found = was.find(name);
        CHECK(found != was.end(), "%s: recorded", name.c_str());
        if (found == was.end()) continue;
        const std::string different = player::firstDifference(name, content, player::writtenLines(found->second));
        CHECK(different.empty(), "%s", different.c_str());
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        player::startProgram(*foobar2000_get_interface(&player::program(), nullptr));
        foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
        replaceSystem();
        replace([JLTidalAuthService class], @selector(shared), YES, ^(id) { return g_macRig->service(); });
        replace([NSDate class], @selector(date), YES, ^(id) { return [NSDate dateWithTimeIntervalSince1970:now()]; });
        replace([NSOpenPanel class], @selector(openPanel), YES, ^(id) { return [[FolderPanel alloc] init]; });
        for (Class c in @[[NSDate class], [[NSDate dateWithTimeIntervalSince1970:1] class], [[NSDate dateWithTimeIntervalSince1970:1.2345678e9] class]]) {
            class_replaceMethod(c, @selector(timeIntervalSinceNow), imp_implementationWithBlock(^NSTimeInterval(NSDate *date) { return date.timeIntervalSince1970 - now(); }), "d@:");
        }

        std::string accounts;
        for (const account::Scenario &scenario : account::scenarios()) {
            @autoreleasepool {
                tidal::setLogBackend([](tidal::LogLevel level, const char *line) { g_rig->logged(level, line); });
                MacRig rig;
                g_macRig = &rig;
                MacPage page;
                accounts += std::string("== ") + scenario.name + "\n" + account::outcome(rig, page, scenario);
            }
        }
        {
            MacRig rig;
            g_macRig = &rig;
            rig.restart();
            PageTest().run();
        }
        if (argc > 2) {
            std::ofstream(argv[1], std::ios::binary) << "# What the account part of the preferences shows, scenario by scenario. See ../AccountScenarios.h.\n"
                                                        "# Recorded, never edited.\n" << accounts;
            std::ofstream(argv[2], std::ios::binary) << "# The Mac's preferences page: its texts from the top, what is stored and what is done. See\n"
                                                        "# Tests/PrefsTests.mm of the Mac component. Recorded, never edited.\n" << g_page;
        } else {
            compare(sectionsOf(accounts), readSections(JL_FIXTURES "/account_scenarios.txt"));
            compare(sectionsOf(g_page), readSections(JL_FIXTURES "/prefs_page.txt"));
        }
        tidal::setLogBackend(nullptr);
    }
    return testHarnessFinish("Prefs");
}
