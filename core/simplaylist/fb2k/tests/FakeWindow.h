//
//  FakeWindow.h
//  foo_simplaylist_mac
//
//  A window for the panel controller without a system: it keeps to what PanelView.h asks of a window, on the Mac's side or
//  on Windows' where they differ, and writes down in wrong what the controller may not do.
//

#pragma once

#include "common/tests/Fakes.h"
#include "simplaylist/BrowserLinks.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/fb2k/PanelView.h"

#include <algorithm>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class FakeWindow final : public PanelView {
public:
    using Lines = std::vector<std::string>;
    static constexpr double kScrollBar = 15;

    std::shared_ptr<PanelInput> input;
    Lines did;
    mutable Lines wrong;
    mutable int asked = 0;                  // how often anything of it was used

    // The system's side.
    Size panel{600, 400};
    double overlay = 0;                     // overlay scroll bars take no room from the list
    bool barsTakeRoom = true;
    PanelScene seen{.inWindow = true, .windowShown = true, .windowActive = true, .hasArea = true};
    bool solid = false, held = false, buttons = false, queued = false, covered = false;   // covered: another view lies over the list
    std::optional<Point> pointer;
    PanelPart focused = PanelPart::List;
    int pick = 0;                           // what is chosen of a menu
    bool hostHasMenu = true, menuLater = false;
    std::vector<MenuItem> hostItems;        // the host's commands, which come in place of the slot
    std::function<void()> whileMenu;        // while it is open
    mutable std::function<void()> asButtonsAsked;   // as buttonsDown() is asked
    bool dragEndsInside = false, canDrag = true;
    std::function<void()> whileDrag;
    bool takesTagField = true, listCanOpen = true, searchTakes = false, reachable = false;
    std::unique_ptr<PanelDrop> onClipboard;
    FixedTextMeasurer fonts{6};

    // What it was told last.
    PanelFrames frames;
    std::optional<Rect> pill;
    Size document;
    Point offset;
    std::vector<Rect> areas;                // of the list's redraws; an empty one for all of it
    PanelMenu menu;
    std::vector<MenuItem> menuItems;
    std::vector<int> chosen;
    std::optional<TagFieldSpec> field;
    std::string typed;
    std::optional<PanelDragContent> dragged, clip;
    std::vector<TextPrompt> prompts;
    std::function<void(std::optional<std::string>)> answer;
    std::vector<status::ListRow> rows;
    bool listOpen = false, watching = false;
    std::vector<SearchMove> moves;
    std::vector<BrowserLinks::Navigation> ways;
    std::optional<bool> browserSeen;        // as the last question about a link said
    Cursor cursor = Cursor::Arrow;
    std::string tip;                        // the header's
    ToolTip pillTip;
    int resizes = 0, deepest = 0;
    int atOnce = 0;                         // changes shown at once that did something

    int count(const std::string &what) const { return (int)std::count(did.begin(), did.end(), what); }
    // What it did since the last time, without the redraws.
    Lines said() {
        Lines all = std::exchange(did, {});
        std::erase_if(all, [](const std::string &line) { return line.starts_with("redraw") || line == "commands"; });
        return all;
    }

    // --- What the system does ---

    void begin() {
        m_open = true;
        m_told = sizes();
        input->opened();
    }
    void end() {
        m_open = false;
        input->closed();
    }
    void resize(Size size) {
        panel = size;
        tellSizes();
    }
    void tellSizes() {
        if (std::exchange(m_told, sizes()) == sizes()) return;
        if (++m_depth > 20) throw std::logic_error("resized() without end");
        deepest = std::max(deepest, m_depth);
        resizes++;
        input->resized();
        m_depth--;
    }
    RowPaintPlan paint() {
        m_painting = true;
        const Rect seen{offset.x, offset.y, list().w, list().h};
        RowPaintPlan plan = input->listPlan(seen, seen);
        input->headerPlan({frames.header.w, frames.header.h}, {0, 0, frames.header.w, frames.header.h});
        input->bandPlan({frames.band.w, frames.band.h}, std::nullopt);
        if (pill) input->pillPlan({pill->w, pill->h});
        input->look();
        m_painting = false;
        return plan;
    }
    // The user scrolls.
    void scroll(double y) {
        offset.y = y;
        input->scrolled(offset);
    }
    void focusTo(PanelPart part) {
        const bool was = focused == PanelPart::List;
        focused = part;
        if (was != (part == PanelPart::List)) input->focusChanged(!was);
    }
    // The field's own end. Left comes while it is still ending.
    void endField(TagFieldEnd how) {
        m_fieldEnding = how == TagFieldEnd::Left;
        input->tagFieldEnded(how);
        m_fieldEnding = false;
    }
    void closeList(std::optional<double> pressTime) {
        if (std::exchange(listOpen, false)) input->statusListClosed(pressTime);
    }
    void chooseLater() {
        if (const auto told = std::exchange(m_choice, nullptr)) told(pick);
    }

    // --- PanelView ---

    Size panelSize() const override { return fact(), panel; }
    Size listSize() const override { return fact(), list(); }
    double scale() const override { return fact(), 1; }
    double screenHeight() const override { return fact(), 1000; }
    PanelScene scene() const override { return fact(), seen; }
    bool listFocused() const override { return fact(), focused == PanelPart::List; }
    bool reducesTransparency() const override { return fact(), solid; }
    TextMeasurer &measurer() override { return fact(), fonts; }
    Size sortMark(bool) const override { return fact(), Size{8, 5}; }
    double findBarHeight() const override { return fact(), 32; }
    double overlayBars() const override { return fact(), overlay; }
    bool scrollHeld() const override { return fact(), held; }
    void endScrollHold() override { effect("hold ends"); }
    std::optional<Point> mouse() const override { return fact(), pointer; }
    bool isAt(Point) const override { return fact(), !covered; }
    double doubleClickTime() const override { return fact(), 0.5; }
    bool buttonsDown() const override {
        fact();
        if (const auto then = asButtonsAsked) then();
        return buttons;
    }
    bool inputQueued() const override { return fact(), queued; }
    void watchInput(bool on) override { fact(), watching = on; }

    void place(const PanelFrames &next) override {
        effect("place");
        frames = next;
        tellSizes();
    }
    void placePill(std::optional<Rect> frame) override {
        effect(frame ? "pill" : "no pill");
        pill = frame;
    }
    void setDocument(Size content, Point at) override {
        effect("document");
        document = content;
        offset = at;
        if (at.y < 0 || at.x < 0 || at.y > std::max(0.0, content.h - list().h) || at.x > std::max(0.0, content.w - list().w)) {
            wrong.push_back("an offset outside the document");
        }
        m_bar = barsTakeRoom && content.h > frames.list.h ? kScrollBar : 0;
        tellSizes();
    }
    void redraw(PanelPart part) override {
        effect("redraw " + std::to_string((int)part));
        if (part == PanelPart::List) areas.push_back({});
    }
    void redraw(PanelPart part, const Rect &area) override {
        effect("redraw " + std::to_string((int)part));
        if (part == PanelPart::List) areas.push_back(area);
    }
    void showAtOnce(const std::function<void()>& change) override {
        const size_t before = did.size();
        change();
        if (did.size() > before) atOnce++;
    }
    void drawNow() override { effect("draw now"); }
    void lookChanged() override { effect("look"); }
    void focus(PanelPart part) override {
        effect("focus " + std::to_string((int)part));
        focusTo(part);
    }
    void setCursor(PanelPart, Cursor c) override { effect("cursor"), cursor = c; }
    void setToolTip(PanelPart part, std::string text, const Rect &over) override {
        effect("tip");
        if (part == PanelPart::StatusPill) pillTip = {std::move(text), over};
        else tip = std::move(text);
    }
    bool openTagField(const TagFieldSpec &spec) override {
        effect("field opens");
        if (field) wrong.push_back("a second field");
        if (!takesTagField) return false;
        field = spec;
        typed = spec.text;
        focused = PanelPart::FindBar;       // not the list
        return true;
    }
    void moveTagField(const Rect &frame) override {
        effect("field moves");
        if (field) field->frame = frame; else wrong.push_back("no field to move");
    }
    std::string tagFieldText() const override {
        fact();
        if (!field) wrong.push_back("the text of no field");
        return typed;
    }
    void closeTagField(bool atOnce) override {
        effect(atOnce ? "field closes at once" : "field closes");
        if (!field) wrong.push_back("no field to close");
        if (atOnce && m_fieldEnding) wrong.push_back("the focus taken from a field that is ending");
        field.reset();
        if (!m_fieldEnding) focused = PanelPart::List;
    }
    void showMenu(PanelPart part, Point, PanelMenu asked) override {
        effect("menu " + std::to_string((int)part));
        menu = std::move(asked);
        menuItems = menu.items;
        int id = 0;
        if (menu.host && !hostHasMenu) {
            menuItems.clear();
        } else {
            if (menu.host) {
                const auto slot = std::ranges::find_if(menuItems, [&](const MenuItem &item) { return item.id == menu.host->slot; });
                if (slot == menuItems.end()) wrong.push_back("no slot for the host's commands");
                else menuItems.insert(slot, hostItems.begin(), hostItems.end());
                if (menu.host->made) menu.host->made(menuItems);
            }
            if (menu.submenu) menu.submenu(0, true);
            if (whileMenu) whileMenu();
            id = pick;
            if (menu.submenu) menu.submenu(0, false);
        }
        const auto tell = [this, told = menu.chosen](int which) {
            chosen.push_back(which);
            if (told) told(which);
        };
        if (menuLater) {
            m_choice = tell;
        } else {
            tell(id);
        }
    }
    bool startDrag(PanelDragContent content) override {
        effect("drag");
        if (!canDrag) return false;
        dragged = std::move(content);
        if (whileDrag) whileDrag();
        if (dragEndsInside) input->dragEnded(DropEffect::Copy);
        return true;
    }
    void setClipboard(PanelDragContent content) override { effect("clipboard"), clip = std::move(content); }
    std::unique_ptr<PanelDrop> clipboard() override { return fact(), std::move(onClipboard); }
    void askText(TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) override {
        effect("ask");
        prompts.push_back(std::move(prompt));
        answer = std::move(onMain);
    }
    void showStatusList(std::vector<status::ListRow> next) override {
        effect(next.empty() ? "list closes" : "list opens");
        if (next.empty()) return closeList(std::nullopt);
        rows = std::move(next);
        if (listCanOpen && pill) {
            listOpen = true;
        } else {
            input->statusListClosed(std::nullopt);
        }
    }
    void commandsChanged() override { effect("commands"); }
    void configurationChanged() override { effect("configuration"); }
    void landed() override { effect("landed"); }
    void beep() override { effect("beep"); }
    bool toSearch(SearchMove move) override {
        effect("to the search");
        moves.push_back(move);
        return searchTakes;
    }
    bool searchReachable(bool browserVisible) const override {
        fact();
        const_cast<FakeWindow *>(this)->browserSeen = browserVisible;
        return reachable;
    }
    bool navigate(const BrowserLinks::Navigation &go, bool browserVisible) override {
        effect("navigate");
        ways.push_back(go);
        browserSeen = browserVisible;
        return searchTakes;
    }

private:
    struct Sizes {
        Size panel, list;
        double overlay = 0;
        bool operator==(const Sizes &) const = default;
    };
    void fact() const {
        asked++;
        if (!m_open) wrong.push_back("asked while there is no window");
    }
    void effect(const std::string &what) {
        fact();
        if (m_painting) wrong.push_back(what + " inside a paint");
        did.push_back(what);
    }
    Size list() const { return {std::max(0.0, frames.list.w - m_bar), std::max(0.0, frames.list.h)}; }
    Sizes sizes() const { return {panel, list(), overlay}; }

    bool m_open = false, m_painting = false, m_fieldEnding = false;
    double m_bar = 0;
    Sizes m_told;
    int m_depth = 0;
    std::function<void(int)> m_choice;
};

JL_COMPONENT_END
