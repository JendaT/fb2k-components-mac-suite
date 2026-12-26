//
//  PrefsEditors.cpp
//  foo_simplaylist_mac
//
//  See PrefsEditors.h.
//

#include "PrefsEditors.h"

#include "ConfigDefaults.h"
#include "PrefsRules.h"
#include "PrefsText.h"

#include <chrono>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

constexpr Millis kSaveDelay = std::chrono::milliseconds(500);
constexpr Millis kPreviewDelay = std::chrono::milliseconds(400);

}  // namespace

// --- The group presets ---

std::shared_ptr<PresetEditor> PresetEditor::make(presets::Store &presets, Executor &executor, Host host) {
    return std::make_shared<PresetEditor>(Private(), presets, executor, std::move(host));
}

PresetEditor::PresetEditor(Private, presets::Store &presets, Executor &executor, Host host)
    : m_store(presets), m_executor(executor), m_host(std::move(host)) {}

void PresetEditor::load() {
    m_presets = m_store.read();
    m_active = activePreset(m_presets, m_store.loadActiveIndex());
    showPreset();
}

std::vector<std::string> PresetEditor::names() const {
    std::vector<std::string> out;
    for (const presets::Preset &preset : m_presets) out.push_back(preset.name);
    return out;
}

void PresetEditor::showPreset() {
    const presets::Preset preset = m_active < m_presets.size() ? m_presets[m_active] : presets::Preset();
    textOf(PatternField::Header) = preset.headerPattern;
    textOf(PatternField::Subgroup) = preset.subgroupPattern();
    textOf(PatternField::Group) = preset.groupingPattern;
    // A stored flag with no pattern reads as off, as the next save stores it.
    m_ticked = groupPatternOn(preset.groupingPatternEnabled, !preset.groupingPattern.empty());
    for (const PatternField field : kPatternFields) preview(field);
    m_host.showTexts();
    m_host.showStates();
}

void PresetEditor::preview(PatternField field) {
    m_previewDue[(std::size_t)field].reset();
    m_previews[(std::size_t)field] = m_host.preview(text(field));
}

bool PresetEditor::boxEnabled() const { return groupPatternCheckboxEnabled(!text(PatternField::Header).empty()); }

bool PresetEditor::enabled(PatternField field) const {
    return field != PatternField::Group || groupPatternFieldEnabled(!text(PatternField::Header).empty(), m_ticked);
}

PatternLine PresetEditor::line(PatternField field) const {
    return patternLine(PatternUse::Grouping, "", text(field), m_previews[(std::size_t)field], enabled(field));
}

void PresetEditor::commit() {
    presets::Preset &preset = m_presets[m_active];
    preset.headerPattern = text(PatternField::Header);
    preset.setSubgroupPattern(text(PatternField::Subgroup));
    // Unticked, the pattern stays with its flag off; cleared, it goes with its flag.
    preset.groupingPattern = text(PatternField::Group);
    preset.groupingPatternEnabled = groupPatternOn(m_ticked, !preset.groupingPattern.empty());
}

void PresetEditor::store() { m_host.saved(m_store.save(m_presets, (std::int64_t)m_active)); }

void PresetEditor::save() {
    if (m_active >= m_presets.size()) return;
    commit();
    store();
}

bool PresetEditor::differs() const {
    if (m_active >= m_presets.size()) return false;
    const presets::Preset &preset = m_presets[m_active];
    return text(PatternField::Header) != preset.headerPattern || text(PatternField::Subgroup) != preset.subgroupPattern() ||
           text(PatternField::Group) != preset.groupingPattern;
}

void PresetEditor::choose(std::size_t preset) {
    if (preset >= m_presets.size() || preset == m_active) return;
    // A save that waits is of the preset on its way out. Later it would write the new one's fields.
    m_saveDue.reset();
    commit();
    m_active = preset;
    showPreset();
    store();
}

void PresetEditor::tick(bool on) {
    if (m_active >= m_presets.size()) return;
    m_saveDue.reset();
    m_ticked = on;
    commit();
    presets::Preset &preset = m_presets[m_active];
    preset.tickGroupingPattern(on);
    textOf(PatternField::Group) = preset.groupingPattern;
    preview(PatternField::Group);
    m_host.showTexts();
    m_host.showStates();
    store();
}

void PresetEditor::typed(PatternField field, std::string text) {
    textOf(field) = std::move(text);
    m_host.showStates();
    m_previewDue[(std::size_t)field] = m_executor.after(kPreviewDelay, [weak = weak_from_this(), field] {
        const std::shared_ptr<PresetEditor> me = weak.lock();
        if (!me) return;
        me->preview(field);
        me->m_host.showStates();
    }, WhileTracking::Wait);
    m_saveDue = m_executor.after(kSaveDelay, [self = shared_from_this()] {
        const std::shared_ptr<PresetEditor> me = self;  // the reset may take the task's own away
        me->m_saveDue.reset();
        me->save();
    }, WhileTracking::Wait);
}

void PresetEditor::flush() {
    const std::shared_ptr<PresetEditor> me = shared_from_this();  // the task that waits may hold the last one
    m_saveDue.reset();
    if (differs()) save();
}

void PresetEditor::discard() {
    const std::shared_ptr<PresetEditor> me = shared_from_this();
    m_saveDue.reset();
    for (TimerToken &due : m_previewDue) due.reset();
    m_presets.clear();  // with no preset nothing below stores
}

void PresetEditor::editingEnded(PatternField field) {
    const std::shared_ptr<PresetEditor> me = shared_from_this();
    flush();
    // A cleared group pattern is off: the box says so once the editing has ended, as typing may go on past empty.
    if (field == PatternField::Group && text(field).empty() && m_ticked) {
        m_ticked = false;
        m_host.showTexts();
        m_host.showStates();
    }
}

void PresetEditor::replaceTypo(PatternField field) {
    if (!enabled(field)) return;
    const PatternTypoFix fix = patternTypoFix(text(field));
    if (!fix.typo) return;
    textOf(field) = fix.fixed;
    m_host.showTexts();
    typed(field, fix.fixed);
    editingEnded(field);
}

// --- The library sort pattern ---

std::shared_ptr<LibrarySortEditor> LibrarySortEditor::make(Executor &executor, Host host) {
    return std::make_shared<LibrarySortEditor>(Private(), executor, std::move(host));
}

void LibrarySortEditor::load(bool enabled) {
    m_discarded = false;
    m_text = m_host.stored();
    m_enabled = enabled;
    m_sortedBy = pattern();
    m_host.showText();
    m_host.showStates();
}

void LibrarySortEditor::enable(bool enabled) {
    m_enabled = enabled;
    m_host.showStates();
}

PatternLine LibrarySortEditor::line() const {
    return patternLine(PatternUse::Sorting, prefs_text::kLibrarySortNote, m_text, "", m_enabled);
}

std::string LibrarySortEditor::pattern() const {
    return m_text.empty() ? std::string(simplaylist_config::kDefaultLibrarySelectionSortPattern) : m_text;
}

void LibrarySortEditor::typed(std::string text) {
    m_text = std::move(text);
    m_host.showStates();
    if (m_discarded) return;
    m_saveDue = m_executor.after(kSaveDelay, [self = shared_from_this()] {
        const std::shared_ptr<LibrarySortEditor> me = self;
        me->m_saveDue.reset();
        me->m_host.store(me->m_text);
    }, WhileTracking::Wait);
}

bool LibrarySortEditor::flush() {
    const std::shared_ptr<LibrarySortEditor> me = shared_from_this();
    m_saveDue.reset();
    if (m_discarded || pattern() == m_host.stored()) return false;
    m_host.store(m_text);
    return true;
}

void LibrarySortEditor::discard() {
    const std::shared_ptr<LibrarySortEditor> me = shared_from_this();
    m_saveDue.reset();
    m_discarded = true;
}

void LibrarySortEditor::editingEnded() {
    const std::shared_ptr<LibrarySortEditor> me = shared_from_this();
    if (m_discarded) return;
    const std::string now = pattern();
    if (!flush() && now == m_sortedBy) return;
    m_host.sort();
    m_sortedBy = now;
}

void LibrarySortEditor::replaceTypo() {
    if (!m_enabled) return;
    const PatternTypoFix fix = patternTypoFix(m_text);
    if (!fix.typo) return;
    m_text = fix.fixed;
    m_host.showText();
    typed(fix.fixed);
    editingEnded();
}

JL_COMPONENT_END
