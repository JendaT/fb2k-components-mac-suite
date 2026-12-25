//
//  ReviewWindowTests.mm
//  foo_jl_bpm_mac
//
//  The review window itself plays core/bpm/tests/fixtures/review.txt through
//  its own table, boxes and buttons, never on the screen, and has to show
//  what was recorded.
//
// TEST_DEPS: src/UI/BpmResultsWindowController.mm ../../shared/mac/MacBridge.mm
//

#import "../src/UI/BpmResultsWindowController.h"

#include "bpm/BpmValue.h"
#include "bpm/tests/ReviewScript.h"
#include "bpm/tests/TestHarness.h"

using namespace jl::bpm;

namespace {

std::string text(NSString *s) { return s ? s.UTF8String : ""; }

void press(NSButton *button) { [NSApp sendAction:button.action to:button.target from:button]; }

struct WindowPlayer final : ReviewPlayer {
    BpmResultsWindowController *controller = nil;
    std::vector<ScriptTrack> tracks;
    std::vector<std::string> written;

    NSTableView *table() { return [controller valueForKey:@"table"]; }
    NSButton *writeButton() { return [controller valueForKey:@"writeButton"]; }
    NSButton *button(NSString *title) {
        for (NSView *view in controller.window.contentView.subviews) {
            if ([view isKindOfClass:NSButton.class] && [((NSButton *)view).title isEqualToString:title]) return (NSButton *)view;
        }
        return nil;
    }
    id cell(NSTableColumn *column, NSInteger row) {
        return [(id<NSTableViewDelegate>)controller tableView:table() viewForTableColumn:column row:row];
    }

    void open(const std::vector<ScriptTrack> &all) override {
        tracks = all;
        std::vector<ReviewInput> input;
        for (const ScriptTrack &t : all) {
            TrackRow row;
            row.currentTag = t.tag;
            row.currentBpm = parseBpm(t.tag);
            row.isTidalStream = t.place == "stream";
            row.isLocalFile = t.place == "file";
            row.source = t.source == "tidal" ? ResultSource::Tidal : t.source == "analysis" ? ResultSource::Analysis : ResultSource::None;
            row.bpm = t.bpm;
            row.strength = t.strength;
            row.problem = t.problem;
            input.push_back({ row, t.title, t.path });
        }
        controller = [[BpmResultsWindowController alloc] initWithModel:std::make_shared<ReviewModel>(std::move(input))
                                                                 write:[this](const std::vector<ReviewModel::Tag> &tags) {
                                                                     for (const auto &tag : tags) written.push_back("> " + tracks.at(tag.track).path + "\t" + tag.value);
                                                                 }];
    }
    void sort(const std::vector<std::pair<std::string, bool>> &columns) override {
        NSMutableArray<NSSortDescriptor *> *descriptors = [NSMutableArray array];
        for (const auto &[id, ascending] : columns) {
            NSSortDescriptor *clicked = [table() tableColumnWithIdentifier:@(id.c_str())].sortDescriptorPrototype;
            [descriptors addObject:ascending ? clicked : clicked.reversedSortDescriptor];
        }
        table().sortDescriptors = descriptors;
    }
    void check(std::int64_t row, bool on) override {
        [table() layoutSubtreeIfNeeded];
        NSButton *box = [table() viewAtColumn:0 row:static_cast<NSInteger>(row) makeIfNecessary:YES];
        box.state = on ? NSControlStateValueOn : NSControlStateValueOff;
        press(box);
    }
    void scale(const std::vector<std::int64_t> &rows, double factor) override {
        NSMutableIndexSet *selected = [NSMutableIndexSet indexSet];
        for (std::int64_t row : rows) [selected addIndex:static_cast<NSUInteger>(row)];
        [table() selectRowIndexes:selected byExtendingSelection:NO];
        press(button(factor > 1.0 ? @"Double" : @"Halve"));
    }
    std::vector<std::string> shown() override {
        std::vector<std::string> out{ "> " + text(controller.window.title) };
        NSArray<NSTableColumn *> *columns = table().tableColumns;
        for (NSInteger row = 0; row < table().numberOfRows; row++) {
            NSButton *box = cell(columns[0], row);
            std::string line = std::string("> ") + (box.state == NSControlStateValueOn ? "x" : "-") + (box.enabled ? "" : " off");
            for (NSUInteger c = 1; c < columns.count; c++) {
                NSTextField *label = cell(columns[c], row);
                NSColor *colour = label.textColor;
                line += "\t" + text(label.stringValue) + "|" + text(label.toolTip) + "|" +
                        (label.alignment == NSTextAlignmentRight ? "right" : "left") +
                        (colour == NSColor.labelColor             ? ""
                         : colour == NSColor.secondaryLabelColor ? " grey"
                         : colour == NSColor.systemOrangeColor   ? " orange"
                         : colour == NSColor.systemRedColor      ? " red"
                                                                 : " another colour");
            }
            out.push_back(line);
        }
        out.push_back("> " + text([[controller valueForKey:@"summary"] stringValue]));
        out.push_back("> [" + text(writeButton().title) + "]" + (writeButton().enabled ? "" : " off"));
        return out;
    }
    std::vector<std::string> write() override {
        press(writeButton());
        return written;
    }
};

void testRecordedWindow() {
    const std::string here = __FILE__;
    WindowPlayer player;
    int shown = 0;
    for (const ScriptStep &step : playReview(here.substr(0, here.rfind('/')) + "/../../../core/bpm/tests/fixtures/review.txt", player)) {
        g_context = step.line;
        CHECK_EQ(step.got.size(), step.expected.size(), "as many lines as recorded");
        for (std::size_t i = 0; i < std::min(step.got.size(), step.expected.size()); i++) {
            const bool same = step.got[i] == step.expected[i];
            if (!same) printf("  got      %s\n  expected %s\n", step.got[i].c_str(), step.expected[i].c_str());
            CHECK(same, "the recorded line");
        }
        if (!step.expected.empty()) shown++;
    }
    CHECK_EQ(shown, 15, "every step");
}

void testColumns() {
    g_context = "columns";
    BpmResultsWindowController *controller = [[BpmResultsWindowController alloc] initWithModel:std::make_shared<ReviewModel>(std::vector<ReviewInput>())
                                                                                         write:[](const std::vector<ReviewModel::Tag> &) {}];
    NSArray<NSTableColumn *> *columns = [[controller valueForKey:@"table"] tableColumns];
    struct { const char *id, *title; double width, minWidth; bool stretches; } const expected[] = {
        { "write", "", 24, 24, false },  { "track", "Track", 330, 40, true },     { "tag", "Tag", 60, 40, false },
        { "new", "New", 60, 40, false }, { "compare", "vs Tag", 70, 40, false }, { "source", "Source", 220, 40, true },
    };
    CHECK_EQ(columns.count, 6, "six columns");
    for (NSUInteger i = 0; i < columns.count; i++) {
        NSTableColumn *column = columns[i];
        g_context = expected[i].id;
        CHECK(text(column.identifier) == expected[i].id && text(column.title) == expected[i].title, "id and title");
        CHECK(column.width == expected[i].width && column.minWidth == expected[i].minWidth, "widths");
        CHECK(((column.resizingMask & NSTableColumnAutoresizingMask) != 0) == expected[i].stretches, "stretches");
        CHECK((column.resizingMask & NSTableColumnUserResizingMask) != 0, "the user can resize it");
        CHECK((column.sortDescriptorPrototype != nil) == (i != 0), "sorts");
    }
    CHECK(columns[0].maxWidth == 24 && columns[1].maxWidth > 10000, "only the boxes have a largest width");
    CHECK(text(columns[0].headerToolTip) == "Write this value", "tooltip of the boxes");
}

} // namespace

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        testRecordedWindow();
        testColumns();
        TEST_MAIN_END();
    }
}
