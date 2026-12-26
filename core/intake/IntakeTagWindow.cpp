//
//  IntakeTagWindow.cpp
//  foo_jl_intake
//

#include "intake/IntakeTagWindow.h"

#include <algorithm>
#include <utility>

#include "intake/IntakeTagWindowLayout.h"

JL_COMPONENT_BEGIN(intake)

namespace {

const char *const kInterrupted = "An earlier tag write was interrupted: finish it first";

std::string groupKey(const TagGroup &g) {
    switch (g.kind) {
        case TagGroupKind::Album: return "album";
        case TagGroupKind::Ids: return "ids";
        case TagGroupKind::Track: break;
    }
    return "track:" + g.trackPath;
}

} // namespace

std::string tagRowKey(std::string_view path, std::string_view field) {
    return "row:" + std::string(path) + "\n" + std::string(field);
}

std::shared_ptr<TagWindow> TagWindow::create(std::shared_ptr<Executor> executor, std::function<double()> now) {
    return std::shared_ptr<TagWindow>(new TagWindow(std::move(executor), std::move(now)));
}

TagWindow::TagWindow(std::shared_ptr<Executor> executor, std::function<double()> now)
    : executor_(std::move(executor)), now_(std::move(now)) {}

void TagWindow::setView(std::unique_ptr<TagWindowView> view) {
    view_ = std::move(view);
    reload();
    view_->showProgress();
    view_->showNotice();
}

// --- the model ---

TagMergeSummary TagWindow::open(TagRelease release) {
    openedStatus_ = release.status;
    hasRelease_ = true;
    const TagMergeSummary s = model_.open(std::move(release));
    modelChanged();
    return s;
}

TagMergeSummary TagWindow::merge(TagRelease release, TagReviewModel::MergeKind kind) {
    if (!hasRelease_) return open(std::move(release));
    const TagMergeSummary s = model_.merge(std::move(release), kind);
    modelChanged();
    return s;
}

void TagWindow::modelChanged() {
    if (closed_) return;
    if (typing_) {
        reloadPending_ = true;
        return;
    }
    reload();
}

// --- the table ---

void TagWindow::buildRows() {
    groups_ = hasRelease_ ? tagGroups(model_.release()) : std::vector<TagGroup>();
    rows_.clear();
    for (size_t i = 0; i < groups_.size(); i++) {
        const TagGroup &g = groups_[i];
        if (g.rows.empty()) continue;  // an IDs group with no ID fields
        auto group = std::make_shared<TagTableRow>();
        group->kind = TagTableRow::Kind::Group;
        group->key = groupKey(g);
        group->group = i;
        for (const TagRowRef &ref : g.rows) {
            auto row = std::make_shared<TagTableRow>();
            row->key = tagRowKey(ref.path, ref.field);
            row->path = ref.path;
            row->field = ref.field;
            row->label = ref.label;
            const TagFieldRow *album = ref.path.empty() ? model_.release().row("", ref.field) : nullptr;
            if (album) {
                for (TagCurrentLine &line : tagCurrentLines(*album)) {
                    auto value = std::make_shared<TagTableRow>();
                    value->kind = TagTableRow::Kind::Value;
                    value->key = row->key + " value " + std::to_string(row->children.size());
                    value->line = std::move(line);
                    row->children.push_back(std::move(value));
                }
            }
            group->children.push_back(std::move(row));
        }
        if (seen_.insert(group->key).second && !g.collapsed) expanded_.insert(group->key);
        rows_.push_back(std::move(group));
    }
}

void TagWindow::reload() {
    if (closed_) return;
    if (typing_) {  // a reload would drop the typing: after it
        reloadPending_ = true;
        showFooter();
        return;
    }
    reloadPending_ = false;
    buildRows();
    const std::vector<TagColumn> shown = columns();
    if (std::find(shown.begin(), shown.end(), focus_) == shown.end() || focus_ == TagColumn::Field ||
        focus_ == TagColumn::NewValue) {
        focus_ = TagColumn::Current;
    }
    view_->showTable();
    showHeader();
    showFooter();
}

TagTableRowPtr TagWindow::rowAt(std::string_view key) const {
    for (const TagTableRowPtr &group : rows_) {
        if (group->key == key) return group;
        for (const TagTableRowPtr &row : group->children) {
            if (row->key == key) return row;
            for (const TagTableRowPtr &value : row->children) {
                if (value->key == key) return value;
            }
        }
    }
    return nullptr;
}

void TagWindow::setExpanded(const std::string &key, bool expanded) {
    if (expanded) expanded_.insert(key);
    else expanded_.erase(key);
}

std::vector<TagColumn> TagWindow::columns() const {
    return tagVisibleColumns(tagColumns(model_.release()));
}

std::string TagWindow::columnTitle(TagColumn column) const {
    return column == TagColumn::Current ? tagColumns(model_.release()).currentTitle : tagColumnSpec(column).title;
}

std::vector<double> TagWindow::fitColumns(double width) {
    std::vector<TagColumn> shown = columns();
    if (shown == fitted_) return {};
    fitted_ = std::move(shown);
    return tagColumnWidths(fitted_, width);
}

std::optional<TagCell> TagWindow::cell(const TagTableRow &row, TagColumn column, bool selected) const {
    TagCell out;
    if (row.kind == TagTableRow::Kind::Group) return std::nullopt;
    if (row.kind == TagTableRow::Kind::Value) {  // the files under Field, their value under Current
        out.colour = Role::SecondaryText;
        if (column == TagColumn::Field) {
            out.text = row.line.files;
            out.smallFont = true;
            out.tip = row.line.tooltip;
            return out;
        }
        if (column != TagColumn::Current) return std::nullopt;
        out.text = out.tip = row.line.text;
        out.spoken = row.line.files + ": " + row.line.text;
        return out;
    }

    const TagRelease &r = model_.release();
    const TagFieldRow *f = r.row(row.path, row.field);
    if (!f) return std::nullopt;
    const TagPick *pick = model_.pick(f->path, f->field);
    switch (column) {
        case TagColumn::Field: {
            out.text = row.label;
            out.colour = f->writable ? Role::Text : Role::TertiaryText;
            out.tip = row.label == f->field ? f->field : f->field + "  " + row.label;
            if (!f->alias.empty() && f->alias != f->field) out.tip += "\nIn this file: " + f->alias;
            break;
        }
        case TagColumn::Current: {
            const TagCurrentCell c = tagCurrentCell(*f);
            out.text = c.text;
            out.colour = !f->writable ? Role::TertiaryText : c.mixed ? Role::SecondaryText : Role::Text;
            out.tip = c.mixed ? c.tooltip : c.text.empty() ? "(empty)" : c.text;
            out.spoken = tagColumns(r).currentTitle + ": " + (c.text.empty() ? "empty" : c.text);
            out.focused = selected && focus_ == column;
            break;
        }
        case TagColumn::Mb:
        case TagColumn::Discogs:
        case TagColumn::Canonical: {
            const TagSource source = tagColumnSource(column);
            const TagCandidateCell c = tagCandidateCell(*f, source);
            const TagCandidate *candidate = f->candidate(source);
            out.text = c.text;
            out.colour = c.pickable ? Role::Text : Role::TertiaryText;
            out.hint = c.hintWord;
            out.hintColour = c.colour;
            out.hintDimmed = !c.pickable;
            const auto others = !candidate ? 0
                                           : std::count_if(candidate->agree.begin(), candidate->agree.end(), [&](TagSource a) {
                                                 return a != source && a != TagSource::Unknown;
                                             });
            if (others) out.agree = "+" + std::to_string(others);
            if (!c.present) break;
            out.picked = pick && pick->source == source && candidate && pick->value == candidate->value;
            out.focused = selected && focus_ == column;
            // The value first: the cell may cut it off.
            out.tip = c.tooltip.empty() ? c.text : c.text + "\n" + c.tooltip;
            if (!c.pickable) out.tip += "\nThis file takes no tag writes";
            out.spoken = c.accessibilityLabel + (out.picked ? ", picked" : "");
            break;
        }
        case TagColumn::NewValue: {
            const TagNewValueCell c = tagNewValueCell(pick);
            out.text = c.text;
            out.colour = !f->writable ? Role::TertiaryText : pick && pick->applied ? Role::SecondaryText : Role::Text;
            out.mark = c.check ? TagMark::Check : c.warning ? TagMark::Warning : TagMark::None;
            std::vector<std::string> lines;
            if (pick) {
                lines.push_back(c.text);  // the value first here too
                lines.push_back(pick->source == TagSource::User ? "Typed" : std::string("From ") + tagSourceTitle(pick->source));
            }
            if (!c.tooltip.empty()) lines.push_back(c.tooltip);
            if (pick && pick->applied) {
                lines.push_back(r.filesFrom == TagFilesFrom::Library ? "Written" : "Stored with the album");
            }
            for (size_t i = 0; i < lines.size(); i++) out.tip += (i ? "\n" : "") + lines[i];
            out.spoken = pick ? "New value: " + c.text + (c.warning ? ", warning" : "") : "New value: none";
            break;
        }
    }
    return out;
}

TagGroupCell TagWindow::groupCell(const TagTableRow &row) const {
    TagGroupCell out;
    if (row.group >= groups_.size()) return out;
    const TagGroup &g = groups_[row.group];
    out.title = g.title;
    if (g.kind == TagGroupKind::Track) {
        if (const TagTrack *t = model_.release().trackAt(g.trackPath)) {
            out.note = tagTrackNote(*t);
            out.dimmed = !t->writable;
        }
        out.tip = g.trackPath;
    } else if (g.kind == TagGroupKind::Ids) {
        out.note = "filled only where a file has none, unless typed";
    }
    return out;
}

// --- header, controls, footer ---

void TagWindow::showHeader() {
    view_->showHeader();
    view_->showControls();
}

void TagWindow::showFooter() {
    if (model_.rememberArtistNames().empty()) remember_ = false;
    view_->showFooter();
    view_->showControls();
}

TagSourceLine TagWindow::sourceLine(TagSource source) const {
    TagSourceLine out;
    const TagRelease &r = model_.release();
    if (hasRelease_) out.text = tagSourceLine(r, source);
    const TagSourceRelease &s = source == TagSource::Mb ? r.mb : r.discogs;
    for (const TagAlternative &a : s.alternatives) {
        const bool current = a.releaseId == s.releaseId;
        out.releases.push_back({tagAlternativeLabel(a), a.releaseId, current});
        if (!current) out.hasMenu = !out.text.empty();
    }
    return out;
}

TagHeader TagWindow::header() const {
    TagHeader out;
    const TagRelease &r = model_.release();
    if (hasRelease_) {
        out.windowTitle = tagWindowTitle(r);
        out.title = tagReleaseTitle(r);
        out.status = tagStatusLine(r);
        out.issues = tagHeaderIssueLines(r);
        if (r.recoveryPending) out.recovery = tagIssueText("recovery_pending");
        if (r.writeInProgress) out.write = tagIssueText("write_in_progress");
    } else {
        out.windowTitle = placeholderTitle_.empty() ? kTagWindowTitle : placeholderTitle_;
        out.title = placeholderTitle_;
    }
    out.statusChange = tagStatusChangeLine(openedStatus_, liveStatus_);
    out.mb = sourceLine(TagSource::Mb);
    out.discogs = sourceLine(TagSource::Discogs);
    out.note = headerNote_;
    return out;
}

const std::string *TagWindow::blocked(unsigned control) const {
    const auto it = blocks_.find(control);
    return it == blocks_.end() ? nullptr : &it->second;
}

void TagWindow::block(unsigned controls, const std::string &why) {
    for (unsigned bit = 1; bit < kTagControlAll; bit <<= 1) {
        if (controls & bit) blocks_[bit] = why;
    }
    view_->showControls();
}

void TagWindow::unblock(unsigned controls) {
    for (unsigned bit = 1; bit < kTagControlAll; bit <<= 1) {
        if (controls & bit) blocks_.erase(bit);
    }
    view_->showControls();
}

bool TagWindow::picksAllowed() const {
    return hasRelease_ && model_.picksEnabled() && !blocked(kTagControlPicks);
}

TagButton TagWindow::button(std::string title, unsigned control) const {
    const std::string *why = blocked(control);
    return {std::move(title), true, !why, why ? *why : std::string()};
}

TagControlStates TagWindow::controls() const {
    const TagRelease &r = model_.release();
    TagControlStates out;
    // Off for `why`; without an album even when there is no reason to give.
    const auto off = [&](TagButton &b, const std::string &why) {
        if (b.enabled && !why.empty()) b = {b.title, b.shown, false, why};
    };

    const TagApplyState apply = model_.applyState();
    out.apply = button(apply.title, kTagControlApply);
    if (!hasRelease_) out.apply = {apply.title, true, false, "No album read yet"};
    else if (!apply.enabled && out.apply.enabled) out.apply = {apply.title, true, false, apply.why};

    out.preview = button("Preview…", kTagControlPreview);
    if (model_.counts().picked == 0) off(out.preview, "No changes picked");
    if (r.filesFrom == TagFilesFrom::Unknown) off(out.preview, "Intake named no files to write");

    out.allBetter = button("Pick all better", kTagControlAllBetter);
    if (const std::string *why = blocked(kTagControlPicks)) off(out.allBetter, *why);
    if (hasRelease_ && !model_.picksEnabled()) off(out.allBetter, kInterrupted);
    if (!hasRelease_) out.preview.enabled = out.allBetter.enabled = false;

    out.clear = button("Clear stored picks", kTagControlClear);
    out.clear.shown = hasRelease_ && r.choices.present && !r.choices.written;

    if (hasRelease_) out.undoRecords = tagUndoMenu(r);
    out.undo = button(kTagUndoTitle, kTagControlUndo);
    out.undo.shown = !out.undoRecords.empty();
    if (out.undo.enabled) out.undo.tip = "Undo a tag write: the records are kept";

    out.finish = button("Finish the interrupted write", kTagControlFinish);
    out.finish.shown = hasRelease_ && r.recoveryPending;
    out.readAgain = button("Read again", kTagControlReadAgain);
    out.readAgain.shown = hasRelease_ && r.writeInProgress;

    out.switchRelease = button(kTagOtherReleaseTitle, kTagControlSwitchRelease);
    if (out.switchRelease.enabled) out.switchRelease.tip = "Compare with another release";
    return out;
}

TagFooter TagWindow::footer() const {
    TagFooter out;
    if (hasRelease_) out.counts = model_.footerText();
    out.rememberNames = tagRememberNamesText(model_.rememberArtistNames());
    out.rememberEnabled = !out.rememberNames.empty();
    out.remember = remember_ && out.rememberEnabled;
    return out;
}

bool TagWindow::rememberArtist() const {
    return remember_ && !model_.rememberArtistNames().empty();
}

// --- the flow's lines ---

void TagWindow::setPlaceholderTitle(std::string title) {
    placeholderTitle_ = std::move(title);
    showHeader();
}

void TagWindow::setLiveStatus(std::string status) {
    liveStatus_ = std::move(status);
    showHeader();
}

void TagWindow::setHeaderNote(std::string note) {
    headerNote_ = std::move(note);
    showHeader();
}

void TagWindow::showProgress(std::string activity, std::string detail, double start, bool stoppable) {
    if (closed_) return;
    progress_ = Progress{std::move(activity), std::move(detail), start, stoppable};
    view_->showProgress();
    if (!timer_) {
        timer_ = executor_->every(std::chrono::seconds(1), Millis(0), [weak = weak_from_this()] {
            if (const auto self = weak.lock()) self->tick();
        });
    }
}

void TagWindow::tick() {
    if (progress_) view_->showProgress();
}

void TagWindow::setProgressNote(std::string note) {
    progressNote_ = std::move(note);
    view_->showProgress();
}

void TagWindow::hideProgress() {
    timer_.reset();
    progress_.reset();
    setProgressNote({});
}

TagProgress TagWindow::progress() const {
    TagProgress out;
    out.note = progressNote_;
    if (!progress_) return out;
    out.shown = true;
    out.stoppable = progress_->stoppable;
    out.text = tagProgressText(progress_->activity, now_() - progress_->start, progress_->detail);
    return out;
}

void TagWindow::showNotice(std::optional<TagNotice> notice) {
    notice_ = std::move(notice);
    view_->showNotice();
}

void TagWindow::showPreview(const TagApplyReply &reply) {
    TagPreview p = tagPreview(reply, model_.release());
    ask({p.title, p.changes ? p.info : std::string(), std::move(p.lines), {"OK"}}, [](int) {});
}

void TagWindow::ask(const TagPrompt &prompt, std::function<void(int chosen)> done) {
    view_->ask(prompt, std::move(done));
}

// --- showing and closing ---

void TagWindow::bringToFront() {
    if (!closed_) view_->bringToFront();
}

void TagWindow::requestClose() {
    if (closed_ || closing_) return;
    commitTyping();
    if (model_.picksLostOnClose(runningWrite_) == 0) closeNow();
    else askDiscardThenClose();
}

bool TagWindow::mayClose() {
    if (closing_ || closed_) return true;
    commitTyping();
    if (model_.picksLostOnClose(runningWrite_) == 0) {
        closing_ = true;
        return true;
    }
    askDiscardThenClose();
    return false;
}

void TagWindow::askDiscardThenClose() {
    const size_t lost = model_.picksLostOnClose(runningWrite_);
    const bool writing = runningWrite_ != TagRunningWrite::None;
    const std::string what = writing ? "part of the running tag write" : "stored or written";
    TagPrompt prompt;
    prompt.message = writing ? "Close without applying all picked changes?" : "Close without applying the picked changes?";
    prompt.info = lost == 1 ? "1 picked change is not " + what + ". It is lost when the window closes."
                            : std::to_string(lost) + " picked changes are not " + what +
                                  ". They are lost when the window closes.";
    prompt.buttons = {"Discard and close", "Cancel"};
    ask(prompt, [weak = weak_from_this()](int chosen) {
        const auto self = weak.lock();
        if (self && chosen == 0) self->closeNow();
    });
}

void TagWindow::closeWithoutAsking() {
    if (closed_) return;
    if (typing_) view_->endTyping(false);
    closeNow();
}

void TagWindow::closeNow() {
    if (closed_ || closing_) return;
    closing_ = true;
    view_->close();
}

void TagWindow::windowClosed() {
    if (closed_) return;
    closed_ = true;
    // The flow may drop its reference below, and the view is still in the
    // middle of the native close.
    executor_->postMain([self = shared_from_this()] {});
    timer_.reset();
    if (events.closed) events.closed();
}

// --- what the user does ---

void TagWindow::press(TagRequest request) {
    if (closed_) return;
    commitTyping();  // the typed value counts
    if (request == TagRequest::Apply && !controls().apply.enabled) return;
    if (events.request) events.request(request);
}

void TagWindow::pressNoticeButton() {
    if (notice_ && notice_->buttonRequest != TagRequest::None) press(notice_->buttonRequest);
}

void TagWindow::chooseUndo(const std::string &undoId) {
    if (!closed_ && events.undo) events.undo(undoId);
}

void TagWindow::chooseRelease(TagSource source, const std::string &releaseId) {
    const TagRelease &r = model_.release();
    if (closed_ || releaseId == (source == TagSource::Mb ? r.mb : r.discogs).releaseId) return;
    if (events.switchSource) events.switchSource(source, releaseId);
}

void TagWindow::picksChanged(const std::string *key) {
    if (key) view_->showRow(*key);
    else reload();
    showFooter();
    if (events.picksChanged) events.picksChanged();
}

bool TagWindow::pick(const TagTableRow &row, TagColumn column) {
    if (row.kind != TagTableRow::Kind::Field || !picksAllowed()) return false;
    const TagPick *before = model_.pick(row.path, row.field);
    const TagPick old = before ? *before : TagPick();
    const bool had = before != nullptr;
    TagPickStatus status = TagPickStatus::NoCandidate;
    if (column == TagColumn::Current) {
        status = model_.pickCurrent(row.path, row.field);
    } else if (tagColumnSource(column) != TagSource::Unknown) {
        status = model_.pickCandidate(row.path, row.field, tagColumnSource(column));
    }
    if (status != TagPickStatus::Ok) return false;
    focus_ = column;
    const TagPick *after = model_.pick(row.path, row.field);
    const bool changed = had != (after != nullptr) ||
                         (after && (after->source != old.source || after->value != old.value || after->check != old.check));
    const std::string key = row.key;
    picksChanged(&key);
    return changed;
}

void TagWindow::click(const TagTableRow &row, TagColumn column) {
    if (column == TagColumn::Field || column == TagColumn::NewValue || row.kind != TagTableRow::Kind::Field) return;
    const TagColumn old = focus_;
    // A cell with no candidate: the focus stays where it was.
    if (!pick(row, column) && tagColumnSource(column) != TagSource::Unknown) focus_ = old;
}

TagKeyResult TagWindow::key(const KeyInput &input, const TagTableRow *row) {
    if (input.modifiers != 0) return TagKeyResult::Pass;
    const bool field = row && row->kind == TagTableRow::Kind::Field;
    const TagKeyResult other = row && row->kind == TagTableRow::Kind::Group ? TagKeyResult::Toggle : TagKeyResult::Pass;
    switch (input.key) {
        case Key::Left:
        case Key::Right: {
            if (!field) return TagKeyResult::Pass;
            if (const TagFieldRow *f = model_.release().row(row->path, row->field)) {
                focus_ = tagStepCell(*f, tagColumns(model_.release()), focus_, input.key == Key::Left ? -1 : 1);
                view_->showRow(row->key);
            }
            return TagKeyResult::Done;
        }
        case Key::Space:
            if (!field) return other;
            pick(*row, focus_);
            return TagKeyResult::Done;
        case Key::Return: return field ? TagKeyResult::Type : other;
        case Key::Escape: requestClose(); return TagKeyResult::Done;
        default: return TagKeyResult::Pass;
    }
}

// --- typing ---

bool TagWindow::mayType(const TagTableRow &row) const {
    if (row.kind != TagTableRow::Kind::Field || !picksAllowed() || typing_) return false;
    const TagFieldRow *f = model_.release().row(row.path, row.field);
    return f && f->writable;
}

std::optional<std::string> TagWindow::beginTyping(const TagTableRow &row) {
    if (!mayType(row)) return std::nullopt;
    const TagFieldRow *f = model_.release().row(row.path, row.field);
    std::string start;
    if (const TagPick *p = model_.pick(row.path, row.field)) start = tagValueText(p->value);
    else if (f->current.size() == 1) start = tagValueText(f->current[0].value);
    typing_ = Typing{row.path, row.field};
    return start;
}

void TagWindow::commitTyping() {
    if (typing_) view_->endTyping(true);
}

void TagWindow::endTyping(bool keep, const std::string &shown, const std::string &text) {
    if (!typing_) return;
    const Typing typing = *std::exchange(typing_, std::nullopt);
    // The start text picks nothing: a pick there stays as it was, with its
    // source.
    const bool changed = keep && text != shown && picksAllowed() &&
                         model_.pickTyped(typing.path, typing.field, text) == TagPickStatus::Ok;
    if (reloadPending_) {
        if (changed) picksChanged(nullptr);
        else reload();
        return;
    }
    const std::string key = tagRowKey(typing.path, typing.field);
    if (changed) picksChanged(&key);
    else view_->showRow(key);
}

// --- a column's picks ---

std::optional<TagColumnChoice> TagWindow::columnChoice(const TagTableRow &row, TagColumn column) const {
    const TagSource source = tagColumnSource(column);
    if (row.kind != TagTableRow::Kind::Field || source == TagSource::Unknown || source == TagSource::Current ||
        row.path.empty()) {
        return std::nullopt;
    }
    const TagColumnPlan plan = model_.planColumn(source, row.field);
    if (plan.paths.empty()) return std::nullopt;
    return TagColumnChoice{plan.title, picksAllowed(), source, row.field};
}

void TagWindow::chooseColumn(TagSource source, const std::string &field) {
    if (!picksAllowed()) return;
    TagColumnPlan plan = model_.planColumn(source, field);
    if (plan.paths.empty()) return;
    if (!plan.asksFirst) {
        if (model_.applyColumn(plan)) picksChanged(nullptr);
        return;
    }
    const std::string name = tagSourceTitle(plan.source);
    TagPrompt prompt;
    prompt.message = plan.title + "?";
    prompt.info = plan.leftOut.empty() ? name + " matched only part of this album; check the picks after."
                                       : name + " matched only some tracks of this album. These tracks get no " + name +
                                             " value and keep theirs:";
    prompt.lines = std::move(plan.leftOut);
    prompt.buttons = {"Use " + name, "Cancel"};
    ask(prompt, [weak = weak_from_this(), source, field](int chosen) {
        const auto self = weak.lock();
        if (chosen != 0 || !self || self->closed_ || !self->picksAllowed()) return;
        // Planned again: a reply may have come while the prompt was open.
        if (self->model_.applyColumn(self->model_.planColumn(source, field))) self->picksChanged(nullptr);
    });
}

JL_COMPONENT_END
