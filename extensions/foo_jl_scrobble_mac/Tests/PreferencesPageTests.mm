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
extern "C" __attribute__((visibility("hidden"))) NSButton *JLSuiteGuideButton(NSButton *) { return [[NSButton alloc] init]; }

namespace {

/// The scrobbler that the classes under test find
jl::scrobble::Scrobbler* theScrobbler = nullptr;
class MacRig;
MacRig* rig = nullptr;

template <class T> T* as(NSView* v) { return [v isKindOfClass:[T class]] ? (T*)v : nil; }

NSString* text(NSView* v) { return as<NSTextField>(v).stringValue; }

using prefsworld::Dialog, prefsworld::Reply;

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
                w.executor->advance(jl::Millis(0));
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
            container_ = as<NSScrollView>(v).documentView;
            size_ = v.frame.size;
            columns_ = "table";                                     // before the layout fits them in
            for (NSTableColumn* c in table().tableColumns) columns_ += ", " + jl::str(c.title) + " " + whole(c.width) + " or " + whole(c.minWidth);
            v.frame = NSMakeRect(0, 0, 450, 900);
            v.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
            [v layoutSubtreeIfNeeded];
        }
    }
    void close() override { @autoreleasepool { page_ = nil; container_ = nil; } }
    bool isOpen() const override { return page_ != nil; }

    std::vector<std::string> layout() override {
        std::vector<std::pair<double, std::string>> lines;
        [page_.view layoutSubtreeIfNeeded];
        for (NSView* one in container_.subviews) {
            const std::string what = describe(one);
            if (what.empty()) continue;
            const NSRect r = [one alignmentRectForFrame:one.frame];
            lines.push_back({NSMinY(r), whole(NSMinX(r)) + "," + whole(NSMinY(r)) + (as<NSScrollView>(one) ? " " + whole(NSWidth(r)) + "x" + whole(NSHeight(r)) : "") + " " + what});
        }
        std::ranges::stable_sort(lines, {}, &std::pair<double, std::string>::first);
        std::vector<std::string> out{"page " + whole(size_.width) + "x" + whole(size_.height) + ", all of it " + whole(NSHeight(container_.frame))};
        for (auto& [top, line] : lines) out.push_back(std::move(line));
        return out;
    }
    std::string describe(NSView* v) {
        if (auto* t = as<NSTextField>(v)) {
            const bool medium = [t.font isEqual:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]];
            const char* kind = t.font.pointSize > 14 ? "title " : medium ? "heading " : [t.textColor isEqual:NSColor.tertiaryLabelColor] ? "hint " : "line ";
            return kind + jl::str(t.stringValue);
        }
        if (as<NSScrollView>(v)) return columns_;
        if (auto* s = as<NSStackView>(v)) {
            if (isSwitch(s.arrangedSubviews.firstObject)) {
                std::string line = "service " + jl::str(((NSButton*)s.arrangedSubviews.firstObject).title) + ", parts";
                for (NSView* part in s.arrangedSubviews) {
                    if (part.hidden) continue;
                    const NSRect r = [part alignmentRectForFrame:part.frame];
                    line += " " + whole(NSMinX(r)) + (as<NSTextField>(part) ? "" : "+" + whole(NSWidth(r)));
                }
                return line;
            }
            std::string line;
            for (NSView* part in s.arrangedSubviews) {
                if (auto* p = as<NSPopUpButton>(part)) line += " [" + joined(jl::strs(p.itemTitles), ", ") + "]";
                else if (as<NSColorWell>(part)) line += " [colour]";
                else line += (line.empty() ? "" : " ") + jl::str(text(part));
            }
            return line;
        }
        if (isSwitch(v)) return "switch " + jl::str(((NSButton*)v).title);
        if (auto* b = as<NSButton>(v); b && b.bezelStyle != NSBezelStyleHelpButton) return "button " + jl::str(b.title);
        return "";
    }
    prefsworld::Values values() override {
        using namespace prefsworld;
        Values now;
        for (NSView* one in all(container_)) {
            if (auto* p = as<NSPopUpButton>(one)) now[labelOf(p)] = jl::str(p.titleOfSelectedItem);
            else if (auto* c = as<NSColorWell>(one)) {
                const bool system = [c.color isEqual:NSColor.windowBackgroundColor];
                now[labelOf(c)] = shownColour(system ? std::nullopt : std::optional(ScrobbleARGBFromColor(c.color))) + unlessEnabled(c.enabled);
            }
            else if (isSwitch(one) && one.superview == container_) now[jl::str(((NSButton*)one).title)] = onOff(((NSButton*)one).state == NSControlStateValueOn);
        }
        for (NSStackView* s in services()) {
            NSArray<NSView*>* parts = s.arrangedSubviews;
            NSButton *box = (NSButton*)parts[0], *button = (NSButton*)parts[1];
            NSImageView* picture = (NSImageView*)parts[2];
            now[jl::str(box.title)] = shownService(box.state == NSControlStateValueOn, box.enabled, jl::str(button.title), jl::str(text(parts[3])), !picture.hidden);
            if (![parts[3].toolTip isEqual:text(parts[3])]) note("another tooltip");
            if (![button.accessibilityLabel isEqual:[NSString stringWithFormat:@"%@ %@", button.title, box.title]]) note("spoken as " + jl::str(button.accessibilityLabel));
        }
        now["delete button"] = onOff(deleteButton().enabled);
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
        for (NSView* one in container_.subviews) if (isSwitch(one) && jl::str(((NSButton*)one).title) == label) { [(NSButton*)one performClick:nil]; return; }
        note("no such switch");
    }
    void pick(const std::string& label, const std::string& title) override {
        for (NSView* one in all(container_)) {
            auto* p = as<NSPopUpButton>(one);
            if (!p || labelOf(p) != label) continue;
            [p selectItemWithTitle:jl::ns(title)];
            [NSApp sendAction:p.action to:p.target from:p];
            return;
        }
        note("no such menu");
    }
    void pickColour(std::uint32_t argb) override {
        for (NSView* one in all(container_)) if (auto* c = as<NSColorWell>(one)) {
            c.color = [NSColor colorWithSRGBRed:(argb >> 16 & 0xFF) / 255.0 green:(argb >> 8 & 0xFF) / 255.0 blue:(argb & 0xFF) / 255.0 alpha:(argb >> 24) / 255.0];
            [NSApp sendAction:c.action to:c.target from:c];
        }
    }
    void pressService(std::size_t n) override { NSButton* b = (NSButton*)services()[n].arrangedSubviews[1]; [NSApp sendAction:b.action to:b.target from:b]; }
    void switchService(std::size_t n) override { [(NSButton*)services()[n].arrangedSubviews[0] performClick:nil]; }
    void pressDelete() override { NSButton* b = deleteButton(); [NSApp sendAction:b.action to:b.target from:b]; }
    void select(const std::vector<std::size_t>& rows) override {
        NSMutableIndexSet* set = [NSMutableIndexSet indexSet];
        for (const std::size_t r : rows) [set addIndex:r];
        [table() selectRowIndexes:set byExtendingSelection:NO];
    }
    NSModalResponse ask(NSAlert* a) {
        Dialog d{jl::str(a.messageText), jl::str(a.informativeText), {}, false, {}, ""};
        // An NSAlert is a warning by default: only one that says so
        d.warning = a.alertStyle == NSAlertStyleWarning;
        for (NSButton* b in a.buttons) d.buttons.push_back(jl::str(b.title));
        std::vector<NSTextField*> fields;
        NSButton* help = nil;
        NSString* label = nil;
        for (NSView* v in ((NSStackView*)a.accessoryView.subviews.firstObject).arrangedSubviews) {
            if (auto* f = as<NSTextField>(v); f && f.editable) { fields.push_back(f); d.fields.push_back({jl::str(label), jl::str(f.placeholderString ?: @""), jl::str(f.stringValue), as<NSSecureTextField>(f) != nil}); }
            else if (f) label = f.stringValue;
            else help = as<NSButton>(v);
        }
        if (help) d.help = jl::str(help.title);
        if (!fields.empty() && a.window.initialFirstResponder != fields[0]) note("another field has the focus");
        if (help) { [NSApp sendAction:help.action to:help.target from:help];}
        const Reply r = asked(d);
        for (std::size_t i = 0; i < fields.size() && i < r.values.size(); ++i) fields[i].stringValue = jl::ns(r.values[i]);
        return NSAlertFirstButtonReturn + static_cast<NSInteger>(r.button);
    }

    NSArray<NSStackView*>* services() const {
        NSMutableArray* list = [NSMutableArray array];
        for (NSView* one in container_.subviews) if (auto* s = as<NSStackView>(one); s && isSwitch(s.arrangedSubviews.firstObject)) [list addObject:s];
        return list;
    }

private:
    ScrobblePreferencesController* page_ = nil;
    NSView* container_ = nil;
    NSSize size_{};
    std::string columns_;

    static std::string whole(double v) { return std::to_string(std::llround(v)); }
    static NSArray<NSView*>* all(NSView* v) {
        NSMutableArray<NSView*>* list = [NSMutableArray array];
        for (NSView* one in v.subviews) { [list addObject:one]; if (as<NSStackView>(one)) [list addObjectsFromArray:all(one)]; }
        return list;
    }
    static bool isSwitch(NSView* v) { return as<NSButton>(v) && !as<NSPopUpButton>(v) && ((NSButtonCell*)((NSButton*)v).cell).showsStateBy != NSNoCellMask; }
    static std::string labelOf(NSView* control) { return jl::str(text(control.superview.subviews.firstObject)); }
    NSTableView* table() const { for (NSView* one in container_.subviews) if (auto* s = as<NSScrollView>(one)) return (NSTableView*)s.documentView; return nil; }
    NSButton* deleteButton() const { for (NSView* one in container_.subviews) if (as<NSButton>(one) && !isSwitch(one) && ((NSButton*)one).bezelStyle != NSBezelStyleHelpButton) return (NSButton*)one; return nil; }

};

template <class Block> void replace(Class c, SEL s, Block mine) {
    method_setImplementation(class_getInstanceMethod(c, s), imp_implementationWithBlock(mine));
}

} // namespace

jl::scrobble::Scrobbler& jl::scrobble::scrobbler() { return *theScrobbler; }

TEST(scenarios) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        replace(NSWorkspace.class, @selector(openURL:), ^BOOL(id, NSURL* url) { rig->note("browser " + jl::str(url.absoluteString)); return YES; });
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
        on.w.secrets->held = {{"lastfm_session", "k1"}, {"lastfm_username", "quietfox"}};
        on.open();
        prefsworld::run(on, "start", {""});
        prefsworld::run(on, "answer", {"1", R"({"user":{"name":"quietfox","image":[{"size":"large","#text":"https://img.example/me.png"}]}})"});
        prefsworld::run(on, "picture", {"3"});
        NSImageView* picture = (NSImageView*)on.services()[0].arrangedSubviews[2];
        CHECK(!picture.hidden);
        [picture.superview layoutSubtreeIfNeeded];
        CHECK(NSEqualSizes([picture alignmentRectForFrame:picture.frame].size, NSMakeSize(18, 18)));
        CHECK_EQ(picture.layer.cornerRadius, 9.0);
        CHECK(on.services()[0].spacing == 8);
    }
}

// The text can be longer than the page is wide
TEST(long_status) {
    @autoreleasepool {
        MacRig on;
        on.open();
        NSTextField* status = (NSTextField*)on.services()[0].arrangedSubviews[3];
        status.stringValue = [@"" stringByPaddingToLength:400 withString:@"long " startingAtIndex:0];
        [on.services()[0].superview layoutSubtreeIfNeeded];
        CHECK(NSWidth(on.services()[0].frame) <= 450 - 36 - 20);
        CHECK(status.lineBreakMode == NSLineBreakByTruncatingTail);
    }
}
