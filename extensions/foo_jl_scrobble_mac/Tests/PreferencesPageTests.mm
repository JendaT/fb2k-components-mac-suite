//
//  PreferencesPageTests.mm
//  foo_jl_scrobble_mac
//
//  core/scrobble/tests/fixtures/preferences_page.txt with the real page and its
//  controls. Time, the network, the browser and the alert are the test's.
//

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include "scrobble/tests/PreferencesWorld.h"

#import "../src/UI/ScrobbleColorUtils.h"
#import "../src/UI/ScrobblePreferencesController.h"

extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView *, NSButton *) {}

namespace {

/// The scrobbler that the classes under test find
jl::scrobble::Scrobbler* theScrobbler = nullptr;
class MacRig;
MacRig* rig = nullptr;

template <class T> T* as(NSView* v) { return [v isKindOfClass:[T class]] ? (T*)v : nil; }

NSString* text(NSView* v) { return as<NSTextField>(v).stringValue; }

class MacRig final : public prefsworld::Rig {
public:
    MacRig() {
        rig = this;
        begin();
        theScrobbler = made.get();
    }
    ~MacRig() override {
        close();
        w.network->sent.clear();
        settle();
        told.reset();
        made.reset();
        theScrobbler = nullptr;
        rig = nullptr;
    }

    /// Both what the scrobbler posts and what goes to the real main loop
    void settle() override {
        for (int round = 0; round < 4; ++round) {
            @autoreleasepool {
                w.executor->runAll();
                __block bool reached = false;
                CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopDefaultMode, ^{ dispatch_async(dispatch_get_main_queue(), ^{ reached = true; }); });
                while (!reached) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
            }
        }
    }

    void open() override {
        @autoreleasepool {
            page_ = [[ScrobblePreferencesController alloc] init];
            NSView* v = page_.view;
            size_ = v.frame.size;
            columns_ = "table";                                     // before the layout fits them in
            for (NSTableColumn* c in table().tableColumns) columns_ += ", " + jl::str(c.title) + " " + whole(c.width) + " or " + whole(c.minWidth);
            v.frame = NSMakeRect(0, 0, 450, 900);
            v.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            [v layoutSubtreeIfNeeded];
        }
    }
    void close() override { @autoreleasepool { page_ = nil; } }
    bool isOpen() const override { return page_ != nil; }

    std::vector<std::string> layout() override {
        std::vector<std::pair<double, std::string>> lines;
        NSView* v = page_.view;
        [v layoutSubtreeIfNeeded];
        for (NSView* one in v.subviews) {
            const std::string what = describe(one);
            if (what.empty()) continue;
            const NSRect r = [one alignmentRectForFrame:one.frame];
            const double top = v.flipped ? NSMinY(r) : NSHeight(v.bounds) - NSMaxY(r);
            lines.push_back({top, whole(NSMinX(r)) + "," + whole(top) + (as<NSScrollView>(one) ? " " + whole(NSWidth(r)) + "x" + whole(NSHeight(r)) : "") + " " + what});
        }
        std::ranges::stable_sort(lines, {}, &std::pair<double, std::string>::first);
        std::vector<std::string> out{"page " + whole(size_.width) + "x" + whole(size_.height)};
        for (auto& [top, line] : lines) out.push_back(std::move(line));
        return out;
    }

    prefsworld::Values values() override {
        using namespace prefsworld;
        Values now;
        for (NSView* one in all(page_.view)) {
            if (auto* p = as<NSPopUpButton>(one)) now[labelOf(p)] = jl::str(p.titleOfSelectedItem);
            else if (auto* c = as<NSColorWell>(one)) {
                const bool system = [c.color isEqual:NSColor.windowBackgroundColor];
                now[labelOf(c)] = shownColour(system ? std::nullopt : std::optional(ScrobbleARGBFromColor(c.color))) + unlessEnabled(c.enabled);
            }
            else if (isSwitch(one)) now[jl::str(((NSButton*)one).title)] = onOff(((NSButton*)one).state == NSControlStateValueOn);
            else if (auto* s = as<NSProgressIndicator>(one)) now["spinner"] = onOff(!s.hidden);
            else if (auto* i = as<NSImageView>(one); i && as<NSStackView>(i.superview)) now["picture"] = onOff(i.contentTintColor == nil);
        }
        NSArray<NSView*>* info = accountTexts();
        now["account"] = jl::str(text(info[0]));
        now["account status"] = jl::str(text(info[1]));
        NSButton* button = accountButton();
        now["account button"] = jl::str(button.title) + unlessEnabled(button.enabled);
        now["delete button"] = onOff(deleteButton().enabled);
        for (NSView* one in page_.view.subviews) {
            if ([text(one) hasPrefix:@"Queue:"]) now["queue line"] = jl::str(text(one));
            if ([text(one) hasPrefix:@"Session:"]) now["session line"] = jl::str(text(one));
        }

        NSTableView* t = table();
        std::vector<std::string> rows, chosen;
        for (NSInteger row = 0; row < [t.dataSource numberOfRowsInTableView:t]; ++row) {
            std::vector<std::string> cells;
            for (NSTableColumn* c in t.tableColumns) cells.push_back(jl::str(text([t.delegate tableView:t viewForTableColumn:c row:row])));
            rows.push_back(joined(cells, " / "));
        }
        for (NSUInteger i = t.selectedRowIndexes.firstIndex; i != NSNotFound; i = [t.selectedRowIndexes indexGreaterThanIndex:i]) chosen.push_back(std::to_string(i));
        now["tracks"] = joined(rows, "; ");
        now["selected"] = joined(chosen, " ");
        return now;
    }

    void toggle(const std::string& label) override {
        for (NSView* one in all(page_.view)) {
            if (!isSwitch(one) || jl::str(((NSButton*)one).title) != label) continue;
            [(NSButton*)one performClick:nil];
            return;
        }
        note("no such switch");
    }
    void pick(const std::string& label, const std::string& title) override {
        for (NSView* one in all(page_.view)) {
            auto* p = as<NSPopUpButton>(one);
            if (!p || labelOf(p) != label) continue;
            [p selectItemWithTitle:jl::ns(title)];
            [NSApp sendAction:p.action to:p.target from:p];
            return;
        }
        note("no such menu");
    }
    void pickColour(std::uint32_t argb) override {
        for (NSView* one in all(page_.view)) {
            auto* c = as<NSColorWell>(one);
            if (!c) continue;
            c.color = jl::colour({jl::scrobble::colourOfSetting(argb)}, nil);
            [NSApp sendAction:c.action to:c.target from:c];
        }
    }
    void pressAccountButton() override { NSButton* b = accountButton(); [NSApp sendAction:b.action to:b.target from:b]; }
    void pressDelete() override { NSButton* b = deleteButton(); [NSApp sendAction:b.action to:b.target from:b]; }
    void select(const std::vector<std::size_t>& rows) override {
        NSMutableIndexSet* set = [NSMutableIndexSet indexSet];
        for (const std::size_t r : rows) [set addIndex:r];
        [table() selectRowIndexes:set byExtendingSelection:NO];
    }
    NSImageView* accountPicture() const {
        for (NSView* one in all(page_.view)) if (auto* i = as<NSImageView>(one)) return i;
        return nil;
    }
    NSModalResponse ask(NSAlert* a) {
        std::vector<std::string> buttons;
        for (NSButton* b in a.buttons) buttons.push_back(jl::str(b.title));
        const bool yes = asked(jl::str(a.messageText), jl::str(a.informativeText), buttons, a.alertStyle == NSAlertStyleWarning);
        return yes ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn;
    }

private:
    ScrobblePreferencesController* page_ = nil;
    NSSize size_{};
    std::string columns_;

    static std::string whole(double v) { return std::to_string(std::llround(v)); }
    static NSArray<NSView*>* all(NSView* v) {
        NSMutableArray<NSView*>* list = [NSMutableArray array];
        for (NSView* one in v.subviews) {
            [list addObject:one];
            if (as<NSStackView>(one)) [list addObjectsFromArray:all(one)];
        }
        return list;
    }
    static bool isSwitch(NSView* v) { return as<NSButton>(v) && !as<NSPopUpButton>(v) && ((NSButtonCell*)((NSButton*)v).cell).showsStateBy != NSNoCellMask; }
    static std::string labelOf(NSView* control) { return jl::str(text(control.superview.subviews.firstObject)); }

    NSTableView* table() const {
        for (NSView* one in page_.view.subviews) if (auto* s = as<NSScrollView>(one)) return (NSTableView*)s.documentView;
        return nil;
    }
    /// The one above the switches, whatever it says
    NSButton* accountButton() const { return pushButton(0); }
    NSButton* deleteButton() const { return pushButton(1); }
    NSButton* pushButton(int n) const {
        for (NSView* one in page_.view.subviews)
            if (as<NSButton>(one) && !isSwitch(one) && ((NSButton*)one).bezelStyle != NSBezelStyleHelpButton && n-- == 0) return (NSButton*)one;
        return nil;
    }
    NSArray<NSView*>* accountTexts() const {
        for (NSView* one in all(page_.view))
            if (auto* s = as<NSStackView>(one); s && s.orientation == NSUserInterfaceLayoutOrientationVertical) return s.arrangedSubviews;
        return nil;
    }

    std::string describe(NSView* v) {
        if (auto* t = as<NSTextField>(v)) {
            const bool medium = [t.font isEqual:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]];
            const char* kind = t.font.pointSize > 14 ? "title " : medium ? "heading " : [t.textColor isEqual:NSColor.tertiaryLabelColor] ? "hint " : "line ";
            return kind + jl::str(t.stringValue);
        }
        if (as<NSScrollView>(v)) return columns_;
        if (auto* s = as<NSStackView>(v)) {
            std::string line;
            for (NSView* part in s.arrangedSubviews) {
                if (auto* p = as<NSPopUpButton>(part)) {
                    line += " [" + joined(jl::strs(p.itemTitles), ", ") + "]";
                } else if (as<NSColorWell>(part)) {
                    line += " [colour]";
                } else if (as<NSTextField>(part)) {
                    line += (line.empty() ? "" : " ") + jl::str(text(part));
                } else {
                    return "account";
                }
            }
            return line;
        }
        if (isSwitch(v)) return "switch " + jl::str(((NSButton*)v).title);
        if (auto* b = as<NSButton>(v); b && b.bezelStyle != NSBezelStyleHelpButton) return "button " + jl::str(b.title);
        return "";
    }
};

template <class Block> void replace(Class c, SEL s, Block mine) {
    method_setImplementation(class_getInstanceMethod(c, s), imp_implementationWithBlock(mine));
}

} // namespace

jl::scrobble::Scrobbler& jl::scrobble::scrobbler() { return *theScrobbler; }

TEST(scenarios) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        replace(NSAlert.class, @selector(runModal), ^NSModalResponse(NSAlert* a) { return rig->ask(a); });
        replace(NSDateFormatter.class, @selector(stringFromDate:), ^NSString*(NSDateFormatter* f, NSDate* d) {
            CHECK(f.dateStyle == NSDateFormatterShortStyle && f.timeStyle == NSDateFormatterShortStyle);
            return jl::ns(prefsworld::shownDate(d.timeIntervalSince1970));
        });
        prefsworld::runAll([] { return std::make_unique<MacRig>(); },
                           [](MacRig& on, const std::string& command, const prefsworld::Arguments& a) { @autoreleasepool { prefsworld::run(on, command, a); } });
    }
}

TEST(account_picture) {
    @autoreleasepool {
        MacRig on;
        on.open();
        NSImageView* picture = on.accountPicture();
        CHECK(NSEqualSizes([picture alignmentRectForFrame:picture.frame].size, NSMakeSize(48, 48)));
        CHECK_EQ(picture.layer.cornerRadius, 24.0);
        CHECK([picture.image.accessibilityDescription isEqualToString:@"Profile"]);
    }
}
