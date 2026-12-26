//
//  PanelControllerTagEdit.cpp
//
//  A click on a cell opens its tag in a field. The file is read first, away from the main thread, and only a tag that the
//  cell shows as it is, and that can be written back whole, gets one.
//

#include "PanelControllerSides.h"

#include "SDKGuard.h"
#include "TagWriter.h"
#include "TitleFormatHelper.h"
#include "common/Text.h"
#include "simplaylist/TagEditRules.h"
#include "simplaylist/fb2k/DragNativePath.h"

JL_COMPONENT_BEGIN(simplaylist)

using Values = std::vector<std::string>;

struct PanelController::TagCheck {
    metadb_handle_ptr track;
    TagEdit::Field field;
    abort_callback_impl abort;   // a newer request and the quit send it

    TagCheck(const metadb_handle_ptr &item, const TagEdit::Field &column) : track(item), field(column) {}
};

struct PanelController::TagRequest {
    metadb_handle_ptr track;
    TagEdit::Field field;
    std::string shown, title;    // the cell's text, and the track's
    uint64_t list = 0;           // m_listSerial at its start
    uint64_t wait = 0;           // the click's, for LinkSession
    Executor *executor = nullptr;
    std::weak_ptr<GateHeld<TagCheck, QuitGate>> check;

    // From another thread, as what waits for the abort may be woken inside.
    void stop() {
        std::shared_ptr<GateHeld<TagCheck, QuitGate>> held = check.lock();
        check.reset();
        if (held) executor->post(Priority::UserInitiated, [held = std::move(held)] { held->value().abort.abort(); });
    }
};

struct PanelController::TagToken {
    metadb_handle_ptr track;     // let go of at quit
    TagEdit::Field field;
    Values raw;
    std::string start, placeholder, spoken;
};

namespace {

std::string formatted(const metadb_handle_ptr &track, const file_info &info, const std::string &pattern) {
    titleformat_object::ptr script;
    pfc::string8 text;
    if (!titleformat_compiler::get()->compile(script, pattern.c_str())) return {};
    track->format_title_from_external_info(info, nullptr, text, script, nullptr);
    return text.c_str();
}

// A field foobar2000 may make up or take from elsewhere is a tag only where it shows what the tag has.
bool showsItsTag(const metadb_handle_ptr &track, const file_info &info, const TagEdit::Field &field, const Values &raw) {
    if (field.known) return true;
    return !raw.empty() && formatted(track, info, "[%" + field.shown + "%]") == TagEdit::joined(raw, ", ");
}

std::optional<Values> checkedValues(const metadb_handle_ptr &track, const TagEdit::Field &field, abort_callback &abort,
                                    const std::function<bool(const std::string &)> &mayWrite) {
    const char *path = track->get_path();
    pfc::string8 native;
    if (!foobar2000_io::filesystem::g_get_native_path(path, native, abort)) return std::nullopt;
    if (mayWrite && !mayWrite(native.c_str())) return std::nullopt;

    // A file with more tracks inside keeps their tags in one place, which a write of one would touch for all.
    input_info_reader::ptr reader;
    input_entry::g_open_for_info_read(reader, nullptr, path, abort);
    if (reader->get_subsong_count() != 1) return std::nullopt;

    const metadb_info_container::ptr info = track->get_full_info_ref(abort);
    Values raw = heldTag(track, info->info(), field).values;
    if (!TagEdit::startText(raw).editable || !showsItsTag(track, info->info(), field, raw)) return std::nullopt;
    return raw;
}

bool mayBeTaggedFile(const metadb_handle_ptr &track) {
    if (track->get_subsong_index() != 0) return false;
    const char *path = track->get_path();
    pfc::string8 native;
    if (!foobar2000_io::extract_native_path(path, native) && !isMacVolumePath(path)) return false;
    return !TagEdit::lowered(path).ends_with(".cue");
}

}  // namespace

// MARK: - Asking for a tag

void PanelController::askForTag(const std::string &columnId, const std::string &pattern, int64_t index, uint64_t serial) {
    if (m_tagRequest) answerTag(nullptr);
    auto request = std::make_shared<TagRequest>();
    request->executor = &executor();
    request->wait = serial;
    m_tagRequest = request;
    std::shared_ptr<GateHeld<TagCheck, QuitGate>> check;
    runGuarded("Tag edit", [&] {
        const uint64_t list = m_listSerial;
        flush();
        if (m_tagRequest != request) return;
        const std::optional<TagEdit::Field> field = TagEdit::columnField(columnId, pattern);
        const metadb_handle_ptr track = m_listSerial == list ? linkTrack(index) : metadb_handle_ptr();
        metadb_info_container::ptr info;
        if (!field || closing() || track.is_empty() || !mayBeTaggedFile(track) || !track->get_info_ref(info)) return;
        request->track = track;
        request->field = *field;
        request->list = list;
        request->shown = TitleFormatHelper::format(track, TitleFormatHelper::compile(pattern.c_str()));
        request->title = TitleFormatHelper::format(track, TitleFormatHelper::compile("%title%"));
        auto made = std::make_shared<GateHeld<TagCheck, QuitGate>>(*m_parts->closing, track, *field);
        if (*made) check = std::move(made);
    });
    if (m_tagRequest != request) return;   // the flush brought a change that ended it
    if (!check) {
        answerTag(nullptr);
        return;
    }
    request->check = check;
    const uint64_t number = ++m_tagSerial;
    executor().post(Priority::UserInitiated, [this, number, check = std::move(check), gate = m_parts->closing, mayWrite = m_parts->mayWrite,
                                              executor = &executor(), panel = weak_from_this()]() mutable {
        std::optional<Values> raw;
        try {
            if (!gate->isShuttingDown()) {
                TagCheck &asked = check->value();
                raw = checkedValues(asked.track, asked.field, asked.abort, mayWrite);
            }
        } catch (...) {   // an unreadable file, or the abort: no field
        }
        check.reset();
        executor->postMain([this, number, raw = std::move(raw), panel = std::move(panel)] {
            if (const auto self = panel.lock()) runGuarded("Tag edit", [&] { tagRead(number, raw); });
        });
    });
}

void PanelController::tagRead(uint64_t number, const std::optional<Values> &raw) {
    const std::shared_ptr<TagRequest> request = m_tagRequest;
    if (!open() || !request || number != m_tagSerial) return;
    flush();
    if (m_tagRequest != request) return;
    if (!raw || request->list != m_listSerial || closing()) {
        answerTag(nullptr);
        return;
    }
    auto token = std::make_shared<TagToken>();
    token->track = request->track;
    token->field = request->field;
    token->raw = *raw;
    token->start = TagEdit::startText(*raw).text;
    if (!text::isValidUtf8(token->start)) {   // the field couldn't show it as it is
        answerTag(nullptr);
        return;
    }
    const std::string &shown = request->shown;
    if (raw->empty() && !shown.empty() && shown != "?" && shown != "\u2013" && text::isValidUtf8(shown)) token->placeholder = shown;
    token->spoken = "Edit " + TagEdit::displayName(token->field);
    if (!request->title.empty() && text::isValidUtf8(request->title)) token->spoken += " of " + request->title;
    answerTag(std::move(token));
}

void PanelController::answerTag(std::shared_ptr<TagToken> token) {
    const std::shared_ptr<TagRequest> request = std::exchange(m_tagRequest, nullptr);
    if (!request) return;
    request->track.release();
    request->stop();
    const std::optional<TextPlace> place = m_links.tagCame(*m_list, m_edit, request->wait);
    if (place && token) openTagField(*place, std::move(token));
}

// MARK: - The field

void PanelController::openTagField(const TextPlace &place, std::shared_ptr<TagToken> token) {
    endTagEdit(false);
    Source source(*this, false);
    const PaintState state = paintState();
    const PlacedText at = TextPlaces(m_rows, shownColumns(), state, source).placed(place);
    if (at.cell.empty()) return;
    m_edit.opened(place);
    m_tag = token;
    if (m_linksOffered) m_links.mouseGone(*m_list);
    const std::optional<Rect> frame = m_edit.frame(*m_list, at.cell);
    if (!frame) {
        m_edit.closed();
        m_tag.reset();
        return;
    }
    m_field = *frame;
    const bool opened = m_view->openTagField({m_field, token->start, at.font, at.align, token->placeholder, token->spoken});
    if (opened || m_tag != token) return;
    m_edit.closed();
    m_tag.reset();
}

bool PanelController::tagIsAt(int64_t index) const { return m_tag && m_tag->track.is_valid() && linkTrack(index) == m_tag->track; }

void PanelController::placeTagField() {
    if (!m_edit.open()) return;
    const std::optional<Rect> frame = m_edit.frame(*m_list, m_field);
    if (!frame) {
        endTagEdit(false);
        return;
    }
    if (*frame == m_field) return;
    m_field = *frame;
    m_view->moveTagField(m_field);
}

void PanelController::endTagEdit(bool focusAtOnce) {
    if (!m_edit.open()) return;
    m_edit.closed();
    m_tag.reset();
    m_view->closeTagField(focusAtOnce);
}

// The focus has gone elsewhere, or is about to: what was typed is saved, a turn later, unless the panel has been away.
void PanelController::leaveTagField() {
    if (!m_edit.open()) return;
    saveLeftTag();
    std::string typed = m_view->tagFieldText();
    if (TagEdit::leavingSaves(typed)) m_leftTag = LeftTag{m_tag, std::move(typed), m_away};
    endTagEdit(false);
    if (m_leftTag) hop([this] { saveLeftTag(); });
}

void PanelController::saveLeftTag() {
    const std::optional<LeftTag> left = std::exchange(m_leftTag, std::nullopt);
    if (left && left->away == m_away) saveTag(*left->token, left->typed);
}

void PanelController::tagFieldEnded(TagFieldEnd how) {
    if (!open() || !m_edit.open()) return;
    switch (how) {
        case TagFieldEnd::Left: leaveTagField(); break;
        case TagFieldEnd::Escape: endTagEdit(true); break;
        case TagFieldEnd::Return: {
            const std::shared_ptr<TagToken> token = m_tag;
            if (saveTag(*token, m_view->tagFieldText()) && m_tag == token) endTagEdit(true);
            break;
        }
    }
}

// False: it can't be saved like this, and the field stays.
bool PanelController::saveTag(TagToken &token, const std::string &typed) {
    bool taken = false;
    runGuarded("Tag edit", [&] {
        if (token.track.is_empty()) {   // let go of at quit
            taken = true;
            return;
        }
        const TagEdit::Change change = TagEdit::changeOf(token.field, token.raw, token.start, typed);
        if (!text::isValidUtf8(typed) || change.refusal != TagEdit::Refusal::None) {
            m_view->beep();
            return;
        }
        if (change.write) {
            writeTag(token.track, token.field, token.raw, change.values, [gate = m_parts->closing] { return gate->isShuttingDown(); }, nullptr);
        }
        taken = true;
    });
    return taken;
}

void PanelController::releaseTags() {
    if (m_tagRequest) answerTag(nullptr);
    if (m_tag) m_tag->track.release();
}

JL_COMPONENT_END
