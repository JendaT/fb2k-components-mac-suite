//
//  SimPlaylistController+TagEdit.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+TagEdit.h.
//
//  A request: main refuses what it can tell by the path, then a worker reads the stored tag and looks at the file, and main
//  answers if the list hasn't moved. The worker's hop back carries texts alone: the track stays in the request, on main,
//  and the worker's own handle goes with its place in the shutdown gate.
//

#import "SimPlaylistController+TagEdit.h"
#import "SimPlaylistController+Links.h"
#import "SimPlaylistController+Private.h"
#include "../Core/ShutdownGate.h"
#include "../Core/TagEditRules.h"
#include "../Core/TitleFormatHelper.h"
#include "../Core/VolumeLocality.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/SDKGuard.h"
#include "../Integration/TagWriter.h"

#include <memory>
#include <optional>
#include <string>
#include <unistd.h>
#include <vector>

namespace {

using TagEdit::Field;
using Values = std::vector<std::string>;

struct TagCheck {
    metadb_handle_ptr track;
    Field field;
    abort_callback_impl abort;  // a newer request and the quit send it

    TagCheck(const metadb_handle_ptr &item, const Field &column) : track(item), field(column) {}
};
using TagTicket = simplaylist::GateHeld<TagCheck>;

// Off main, as abort() can wait on whoever listens to it. The ticket keeps its place in the gate meanwhile.
void sendAbort(const std::weak_ptr<TagTicket> &ticket) {
    std::shared_ptr<TagTicket> held = ticket.lock();
    if (!held) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        try {
            held->value().abort.abort();
        } catch (...) {
        }
    });
}

std::string formatted(const metadb_handle_ptr &track, const file_info &info, const std::string &pattern) {
    titleformat_object::ptr script;
    pfc::string8 text;
    if (!titleformat_compiler::get()->compile(script, pattern.c_str())) return {};
    track->format_title_from_external_info(info, nullptr, text, script, nullptr);
    return text.c_str();
}

// Whether a name that isn't one of foobar2000's own for a tag shows the tag of that name on this track, and not something a
// component or foobar2000 computes. With a tag stored the name must show it. With none it must show nothing, and must show
// a value put there for the test: a component's field can be empty for this one track. To prove (docs/TAG_EDITING.md): that
// the second test tells the two apart; if not, only a name with a tag stored can be allowed.
bool showsItsTag(const metadb_handle_ptr &track, const file_info &info, const Field &field, const Values &raw) {
    if (field.known) return true;
    if (formatted(track, info, "[%" + field.shown + "%]") != TagEdit::joined(raw, ", ")) return false;
    if (!raw.empty()) return true;
    const std::string mark = "jl-simplaylist-7f3c1e52-tag-test";
    file_info_impl marked(info);
    marked.meta_set(field.tag.c_str(), mark.c_str());
    return formatted(track, marked, "%" + field.shown + "%") == mark;
}

// On the worker. The stored values, or none when this text can't be edited: another component's or a calculated field, a
// file that can't be written, or one with several tracks inside, where a write would touch the other tracks' tags too.
// Throws what the host throws.
std::optional<Values> checkedValues(TagCheck &check) {
    const char *path = check.track->get_path();
    pfc::string8 native;
    // It can wait a second on a volume that isn't answering (DragNativePath.h).
    if (!foobar2000_io::filesystem::g_get_native_path(path, native, check.abort)) return std::nullopt;
    if (access(native.c_str(), W_OK) != 0) return std::nullopt;
    input_info_reader::ptr reader;
    input_entry::g_open_for_info_read(reader, nullptr, path, check.abort);
    if (reader->get_subsong_count() != 1) return std::nullopt;
    // The info foobar2000 keeps, or the file's own when that one is partial.
    const metadb_info_container::ptr info = check.track->get_full_info_ref(check.abort);
    Values raw = simplaylist::heldTag(check.track, info->info(), check.field).values;
    if (!TagEdit::startText(raw).editable || !showsItsTag(check.track, info->info(), check.field, raw)) return std::nullopt;
    return raw;
}

// What a path alone rules out: a stream, a file inside an archive, a cue sheet.
bool mayBeTaggedFile(const metadb_handle_ptr &track) {
    if (track->get_subsong_index() != 0) return false;
    const char *path = track->get_path();
    pfc::string8 native;
    if (!foobar2000_io::extract_native_path(path, native) && !simplaylist::isMacVolumePath(path)) return false;
    const std::string name = TagEdit::lowered(path);
    return name.size() < 4 || name.compare(name.size() - 4, 4, ".cue") != 0;
}

}  // namespace

// The edit's own state, which the view hands back: the tag as it was when the field opened.
@interface SimPlaylistTagEditToken : NSObject {
@public
    metadb_handle_ptr track;
    Field field;
    Values raw;
    std::string startText;
}
@end
@implementation SimPlaylistTagEditToken
@end

// A request in flight.
@interface SimPlaylistTagEditRequest : NSObject {
@public
    metadb_handle_ptr track;
    Field field;
    std::string shown;  // the cell's text
    std::string title;
    uint64_t list;  // _linkListSerial at its start
    std::weak_ptr<TagTicket> ticket;
    void (^completion)(SimPlaylistTagEdit *_Nullable);
}
@end
@implementation SimPlaylistTagEditRequest
- (void)dealloc {
    sendAbort(ticket);
}
@end

@implementation SimPlaylistController (TagEdit)

// Ends the request, once.
- (void)answerTagEditRequest:(SimPlaylistTagEditRequest *)request with:(nullable SimPlaylistTagEdit *)edit {
    if (self->_tagEditRequest == request) self->_tagEditRequest = nil;
    request->track.release();
    sendAbort(request->ticket);
    void (^completion)(SimPlaylistTagEdit *_Nullable) = request->completion;
    request->completion = nil;
    if (completion) completion(edit);
}

- (void)prepareTagEditOfColumnId:(NSString *)columnId
                         pattern:(NSString *)pattern
                         atIndex:(NSInteger)index
                      completion:(void (^)(SimPlaylistTagEdit *_Nullable))completion {
    if (self->_tagEditRequest) [self answerTagEditRequest:self->_tagEditRequest with:nil];
    SimPlaylistTagEditRequest *request = [[SimPlaylistTagEditRequest alloc] init];
    request->completion = [completion copy];

    // As -goToLink:atIndex: does: an edit of the list noted and not brought yet would have moved the index.
    const uint64_t list = self->_linkListSerial;
    SimPlaylistCallbackManager::instance().flushPendingNow();
    const std::optional<Field> field = TagEdit::columnField(columnId.UTF8String ?: "", pattern.UTF8String ?: "");
    const metadb_handle_ptr track = self->_linkListSerial == list ? [self linkTrackAt:index] : metadb_handle_ptr();
    metadb_info_container::ptr info;
    if (!field || simplaylist::hostIsShuttingDown() || track.is_empty() || !mayBeTaggedFile(track) ||
        !track->get_info_ref(info)) {
        [self answerTagEditRequest:request with:nil];
        return;
    }
    request->track = track;
    request->field = *field;
    request->list = list;
    request->shown = simplaylist::TitleFormatHelper::format(track, simplaylist::TitleFormatHelper::compile(pattern.UTF8String));
    request->title = simplaylist::TitleFormatHelper::format(track, simplaylist::TitleFormatHelper::compile("%title%"));

    auto ticket = std::make_shared<TagTicket>(simplaylist::hostShutdownGate(), track, *field);
    if (!*ticket) {
        [self answerTagEditRequest:request with:nil];
        return;
    }
    request->ticket = ticket;
    self->_tagEditRequest = request;
    const uint64_t serial = ++self->_tagEditSerial;
    __weak SimPlaylistController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        auto raw = std::make_shared<std::optional<Values>>();
        try {
            if (!simplaylist::hostIsShuttingDown()) *raw = checkedValues(ticket->value());
        } catch (...) {
            // A file that is gone, busy or not one foobar2000 reads, or the abort: not editable.
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            simplaylist::runGuarded("Tag edit", ^{
                [weakSelf tagEditRequest:serial read:*raw];
            });
        });
    });
}

- (void)tagEditRequest:(uint64_t)serial read:(const std::optional<Values> &)raw {
    SimPlaylistTagEditRequest *request = self->_tagEditRequest;
    if (!request || serial != self->_tagEditSerial) return;
    SimPlaylistCallbackManager::instance().flushPendingNow();
    if (self->_tagEditRequest != request) return;
    if (!raw || request->list != self->_linkListSerial || simplaylist::hostIsShuttingDown()) {
        [self answerTagEditRequest:request with:nil];
        return;
    }
    SimPlaylistTagEditToken *token = [[SimPlaylistTagEditToken alloc] init];
    token->track = request->track;
    token->field = request->field;
    token->raw = *raw;
    token->startText = TagEdit::startText(*raw).text;
    SimPlaylistTagEdit *edit = [[SimPlaylistTagEdit alloc] init];
    NSString *text = [NSString stringWithUTF8String:token->startText.c_str()];
    if (!text) {  // not UTF-8: the field couldn't show it as it is
        [self answerTagEditRequest:request with:nil];
        return;
    }
    edit.text = text;
    // So a title that is really the file's name shows grey in an empty field, and is never saved as a value.
    NSString *shown = [NSString stringWithUTF8String:request->shown.c_str()];
    if (raw->empty() && shown.length && ![shown isEqualToString:@"?"] && ![shown isEqualToString:@"\u2013"]) {
        edit.placeholder = shown;
    }
    edit.fieldName = [NSString stringWithUTF8String:TagEdit::displayName(token->field).c_str()] ?: @"";
    edit.trackTitle = [NSString stringWithUTF8String:request->title.c_str()] ?: @"";
    edit.token = token;
    self->_tagEditToken = token;
    [self answerTagEditRequest:request with:edit];
}

- (BOOL)tagEdit:(SimPlaylistTagEdit *)edit isAtIndex:(NSInteger)index {
    SimPlaylistTagEditToken *token = edit.token;
    return token && token->track.is_valid() && [self linkTrackAt:index] == token->track;
}

// By the track itself, so nothing that happens to the list can aim the write at another file.
- (BOOL)saveTagEdit:(SimPlaylistTagEdit *)edit text:(NSString *)text {
    SimPlaylistTagEditToken *token = edit.token;
    if (!token || token->track.is_empty()) return YES;  // let go of at quit
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];  // by length: a NUL doesn't cut it
    if (!utf8) {
        NSBeep();
        return NO;
    }
    const std::string typed(static_cast<const char *>(utf8.bytes), utf8.length);
    const TagEdit::Change change = TagEdit::changeOf(token->field, token->raw, token->startText, typed);
    if (change.refusal != TagEdit::Refusal::None) {
        NSBeep();
        return NO;
    }
    if (change.write) simplaylist::writeTag(token->track, token->field, token->raw, change.values, nullptr);
    return YES;
}

- (void)releaseTagEditsForQuit {
    if (self->_tagEditRequest) [self answerTagEditRequest:self->_tagEditRequest with:nil];
    SimPlaylistTagEditToken *token = self->_tagEditToken;
    if (token) token->track.release();
}

@end
