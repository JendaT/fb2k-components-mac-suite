//
//  SearchField.h
//  foo_simplaylist_mac
//
//  The search element's field without its control (unified-search design 2.3, 3.3): when a change of its text or of an input
//  method's composition is told, and what its keys do.
//  - A text is told once, however it changed. While an input method composes, its marked text isn't told; the commit is.
//  - A composition's beginning is told, and its end unless a changed text tells it.
//  - Return tells a change not told yet first. Esc clears the text, and on an empty field goes to the Browser.
//  - Right and Left go to the element only with the caret at the text's end, nothing selected or composing, and never for a
//    held key: one held to reach the end mustn't run on into the sources (S46).
//  - Down, Up and Tab go to the element, with how they were pressed (SourceWalk.h).
//  A key the element doesn't take is the control's own.
//
//  Main thread only. Tested by tests/SearchFieldTests.cpp.
//

#pragma once

#include "SourceWalk.h"
#include "common/Geometry.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <string>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

enum class SearchFieldKey { Return, Escape, Left, Right, Up, Down, Tab };

struct SearchFieldEvents {
    virtual ~SearchFieldEvents() = default;
    virtual void textChanged(const std::string &text) = 0;
    virtual void composingChanged() = 0;
    virtual void clearText() = 0;  // the control's text; told as a change after it
    virtual void returnPressed() = 0;
    virtual void escapeWhenEmpty() = 0;
    // True: taken.
    virtual bool step(int delta, SourceKey how) = 0;        // Down +1, Up -1
    virtual bool tab() = 0;
    virtual bool sourceKey(int delta) = 0;  // Right +1, Left -1
};

class SearchFieldModel {
public:
    static constexpr double kBarHeight = 32;
    static constexpr const char *kLabel = "Search";  // the placeholder, and for a screen reader

    explicit SearchFieldModel(SearchFieldEvents &events) : m_events(events) {}

    void setText(std::string text) { m_told = std::move(text); }  // by the element: tells nothing

    // The control's text may have changed. Whether it had.
    bool changed(const std::string &text) {
        if (text == m_told) return false;
        m_told = text;
        m_events.textChanged(text);
        return true;
    }
    // An edit: typing, pasting, an input method's commit.
    void edited(const std::string &text, bool composing) {
        const bool other = composing != std::exchange(m_composing, composing);
        if (!changed(text) && other) m_events.composingChanged();
    }
    // Whether a moved caret may be a composition's: then read() is due a turn of the main thread later. Systems tell the end
    // of an abandoned composition before its marked text is gone, and a commit's before its text.
    bool caretMoved(bool composing) {
        if (!(composing || m_composing) || m_readQueued) return false;
        m_readQueued = true;
        return true;
    }
    void read(const std::string &text, bool composing) {
        m_readQueued = false;
        if (composing == std::exchange(m_composing, composing)) return;
        if (!composing && changed(text)) return;  // it ended in another text, and no edit told it
        m_events.composingChanged();
    }

    // Whether the key is taken. atEnd: the caret is after the last character and nothing is selected.
    bool key(SearchFieldKey key, SourceKey how, const std::string &text, bool atEnd) {
        switch (key) {
            case SearchFieldKey::Return:
                changed(text);
                m_events.returnPressed();
                return true;
            case SearchFieldKey::Escape:
                if (text.empty()) {
                    m_events.escapeWhenEmpty();
                } else {
                    m_events.clearText();
                    changed("");
                }
                return true;
            case SearchFieldKey::Left:
            case SearchFieldKey::Right:
                return atEnd && !how.composing && !how.held && m_events.sourceKey(key == SearchFieldKey::Right ? 1 : -1);
            case SearchFieldKey::Up: return m_events.step(-1, how);
            case SearchFieldKey::Down: return m_events.step(1, how);
            case SearchFieldKey::Tab: return tabGoesToTracks(how) && m_events.tab();
        }
        return false;
    }

    // Whether the text, without the spaces around it, has at least count characters as the user sees them.
    static bool hasCharacters(std::string_view text, size_t count) {
        text = text::trim(text);
        size_t found = 0;
        for (size_t at = 0; at < text.size() && found < count; at = text::nextCharacter(text, at)) found++;
        return found >= count;
    }

    // The control in the bar, centred at its own height.
    static Rect place(Size bar, double fieldHeight) {
        constexpr double kSideInset = 8;
        const double height = std::min(fieldHeight > 0 ? fieldHeight : 22, bar.h);
        return {kSideInset, std::floor((bar.h - height) / 2), std::max(0.0, bar.w - 2 * kSideInset), height};
    }

private:
    SearchFieldEvents &m_events;
    std::string m_told;
    bool m_composing = false;  // as last seen
    bool m_readQueued = false;
};

JL_COMPONENT_END
