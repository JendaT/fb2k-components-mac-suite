//
//  PrefsEditors.h
//  foo_simplaylist_mac
//
//  The preferences pages' pattern fields: the group presets' three with the tick that turns the group pattern on, and the
//  library sort pattern. What typing, leaving a field, a switch of preset and the button that replaces a typo do, when each
//  is saved, and what the line under a field says. The platform hands over what is typed and shows what these hold.
//
//  Loading writes nothing, and leaving a field saves only what differs from what is stored. Typing saves by itself half a
//  second after the last key. A save that waits then still runs when the page has closed: the editor lives until it has.
//  So a page over a draft calls flush() before it applies the draft, and one of flush() and discard() before the draft goes.
//
//  Main thread only. Unit tested in tests/PrefsEditorsTests.cpp.
//

#pragma once

#include "GroupPresets.h"
#include "PrefsPages.h"
#include "common/Executor.h"

#include <array>
#include <functional>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

enum class PatternField { Header, Group, Subgroup };
inline constexpr PatternField kPatternFields[] = {PatternField::Header, PatternField::Group, PatternField::Subgroup};

class PresetEditor : public std::enable_shared_from_this<PresetEditor> {
public:
    struct Host {
        std::function<std::string(std::string_view pattern)> preview;  // runs the pattern on a track, so typing puts it off
        std::function<void(bool stored)> saved;                        // the panels have to hear of it either way
        std::function<void()> showTexts;                               // the fields' texts and the box are others than typed
        std::function<void()> showStates;                              // the lines, and what takes input
    };

    // The presets outlive it.
    static std::shared_ptr<PresetEditor> make(presets::Store &presets, Executor &executor, Host host);

    void load();                      // writes nothing, not even the copy of a damaged list
    std::vector<std::string> names() const;
    std::size_t active() const { return m_active; }

    const std::string &text(PatternField field) const { return m_texts[(std::size_t)field]; }
    bool ticked() const { return m_ticked; }
    bool boxEnabled() const;
    bool enabled(PatternField field) const;
    PatternLine line(PatternField field) const;

    // Before a switch or an untick, end the editing of the group pattern's field, which may be about to be disabled.
    void choose(std::size_t preset);  // what was typed goes to the preset that was active
    void tick(bool on);
    // What a field and the box hold now, with no more to it: before the end of an editing that a click on the box brings
    // about, and before any of the others when the platform doesn't report each key.
    void take(PatternField field, std::string text) { textOf(field) = std::move(text); }
    void takeTick(bool on) { m_ticked = on; }
    void typed(PatternField field, std::string text);
    void editingEnded(PatternField field);
    // End the field's editing first, so that its editor can't put the old text back.
    void replaceTypo(PatternField field);
    void flush();                     // saves what was typed now, if it differs from what's stored
    // Drops the save and the previews that wait. Until the next load nothing is stored, also when a closing field reports
    // the end of its editing.
    void discard();

private:
    struct Private {};

public:
    PresetEditor(Private, presets::Store &presets, Executor &executor, Host host);

private:
    std::string &textOf(PatternField field) { return m_texts[(std::size_t)field]; }
    void showPreset();
    void preview(PatternField field);
    void commit();
    void store();
    void save();
    bool differs() const;

    presets::Store &m_store;
    Executor &m_executor;
    const Host m_host;
    std::vector<presets::Preset> m_presets;  // as loaded or saved, which is what's stored
    std::size_t m_active = 0;
    std::array<std::string, std::size(kPatternFields)> m_texts, m_previews;
    bool m_ticked = false;
    std::array<TimerToken, std::size(kPatternFields)> m_previewDue;
    TimerToken m_saveDue;
};

class LibrarySortEditor : public std::enable_shared_from_this<LibrarySortEditor> {
public:
    struct Host {
        std::function<std::string()> stored;                 // the default for none
        std::function<void(const std::string &)> store;      // an empty one brings the default back
        std::function<void()> sort;                          // the library selection, again
        std::function<void()> showText, showStates;
    };

    static std::shared_ptr<LibrarySortEditor> make(Executor &executor, Host host);

    void load(bool enabled);
    void enable(bool enabled);                               // with the checkbox above it
    bool enabled() const { return m_enabled; }
    const std::string &text() const { return m_text; }
    PatternLine line() const;

    void take(std::string text) { m_text = std::move(text); }
    void typed(std::string text);
    // Sorts only if this saves or the pattern isn't the one it last sorted by from here.
    void editingEnded();
    void replaceTypo();
    bool flush();                                            // as PresetEditor's, without sorting. Whether it stored
    void discard();                                          // as PresetEditor's

private:
    struct Private {};

public:
    LibrarySortEditor(Private, Executor &executor, Host host) : m_executor(executor), m_host(std::move(host)) {}

private:
    std::string pattern() const;

    Executor &m_executor;
    const Host m_host;
    std::string m_text, m_sortedBy;
    bool m_enabled = false, m_discarded = false;
    TimerToken m_saveDue;
};

JL_COMPONENT_END
