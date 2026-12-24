//
//  TagWriter.mm
//  foo_simplaylist_mac
//
//  See TagWriter.h.
//

#include "TagWriter.h"
#include "../Core/ShutdownGate.h"
#include "SDKGuard.h"

#include <atomic>
#include <climits>
#include <cstdlib>
#include <memory>

using TagEdit::FilterStep;

namespace simplaylist {

namespace {

// What the filter found, for the completion, which comes on main after it.
struct Outcome {
    std::vector<std::string> inFile;  // written before step
    std::atomic<int> step{-1};        // a FilterStep; -1 until the filter has run
};

// One named field changes in the info as read from the file, and nothing else: that is what keeps the other fields. The
// host's keeping of what a partial info leaves out isn't relied on (op_flag_partial_info_aware, SDK/metadb.h: "Unused in
// 2.0..2.25").
void setField(file_info &info, const std::string &tag, const std::vector<std::string> &values) {
    // Every entry of that name, as tagValues reads them: meta_remove_field takes only the first away.
    info.meta_remove_if([&](const char *name) { return pfc::stringCompareCaseInsensitive(name, tag.c_str()) == 0; });
    for (const std::string &value : values) info.meta_add(tag.c_str(), value.c_str());
}

void reportOutcome(const metadb_handle_ptr &track, const TagEdit::Field &field, const std::vector<std::string> &wanted,
                   const Outcome &outcome, const TagWriteResult &result) {
    if (result.step == FilterStep::ChangedElsewhere || result.step == FilterStep::AlreadyThere) {
        if (result.step == FilterStep::ChangedElsewhere) {
            const std::string text = TagEdit::changedElsewhereText(TagEdit::displayName(field), outcome.inFile, wanted);
            popup_message::g_show(text.c_str(), "SimPlaylist");
        }
        // Another program wrote the file: the row shows what foobar2000 last read, which is out of date.
        metadb_io_v2::get()->load_info_async(pfc::list_single_ref_t<metadb_handle_ptr>(track), metadb_io::load_info_force,
                                             core_api::get_main_window(), metadb_io_v2::op_flag_delay_ui, nullptr);
    } else if (result.code != metadb_io::update_info_success) {
        // On an error the host's own dialog names the file and the reason.
        FB2K_console_formatter() << "[SimPlaylist] " << field.tag.c_str() << " not saved: "
                                 << (result.code == metadb_io::update_info_aborted ? "stopped" : "error")
                                 << " (" << result.code << ")";
    }
}

#if SIMPLAYLIST_PROBE
std::string &probeTagFolder() {
    static auto *folder = new std::string();
    return *folder;
}

std::string resolvedPath(const char *path) {
    char resolved[PATH_MAX];
    return realpath(path, resolved) ? std::string(resolved) : std::string();
}

bool probeMayWrite(const metadb_handle_ptr &track) {
    if (probeTagFolder().empty()) return false;
    pfc::string8 native;
    if (!foobar2000_io::extract_native_path(track->get_path(), native)) return false;
    const std::string folder = resolvedPath(probeTagFolder().c_str()), file = resolvedPath(native.c_str());
    return folder.size() > 1 && file.size() > folder.size() + 1 && file.compare(0, folder.size() + 1, folder + "/") == 0;
}
#endif

}  // namespace

#if SIMPLAYLIST_PROBE
void setProbeTagFolder(const std::string &folder) {
    probeTagFolder() = folder;
}
#endif

std::vector<std::string> tagValues(const file_info &info, const std::string &tag) {
    std::vector<std::string> values;
    for (t_size i = 0; i < info.meta_get_count(); i++) {
        if (pfc::stringCompareCaseInsensitive(info.meta_enum_name(i), tag.c_str()) != 0) continue;
        for (t_size v = 0; v < info.meta_enum_value_count(i); v++) values.emplace_back(info.meta_enum_value(i, v));
    }
    return values;
}

TagEdit::HeldTag heldTag(const metadb_handle_ptr &track, const file_info &info, const TagEdit::Field &field) {
    return TagEdit::heldTag(field, tagValues(info, field.tag),
                            field.other.empty() ? std::vector<std::string>() : tagValues(info, field.other),
                            TagEdit::isID3File(track->get_path()));
}

void writeTag(const metadb_handle_ptr &track, const TagEdit::Field &field, const std::vector<std::string> &expected,
              const std::vector<std::string> &wanted, std::function<void(const TagWriteResult &)> onDone) {
    bool refused = track.is_empty() || hostIsShuttingDown();
#if SIMPLAYLIST_PROBE
    refused = refused || !probeMayWrite(track);
#endif
    if (refused) {
        TagWriteResult result;
        result.refused = true;
        if (onDone) onDone(result);
        return;
    }

    // The updater's thread runs the filter, so it owns copies. Its values are the file's as read a moment before the write.
    auto outcome = std::make_shared<Outcome>();
    const metadb_handle_ptr item = track;
    const TagEdit::Field changed = field;
    const std::vector<std::string> from = expected, to = wanted;
    auto filter = file_info_filter::create([outcome, item, changed, from, to](trackRef location, t_filestats, file_info &info) {
        if (location != item) return false;
        // Under the name the file has now: what foobar2000 last read can be out of date.
        const TagEdit::HeldTag held = heldTag(item, info, changed);
        outcome->inFile = held.values;
        const FilterStep step = TagEdit::filterStep(outcome->inFile, from, to);
        if (step == FilterStep::Write) {
            setField(info, held.name, to);
            if (!held.twin.empty()) setField(info, held.twin, to);
        }
        outcome->step.store((int)step, std::memory_order_release);
        return step == FilterStep::Write;
    });
    auto done = fb2k::makeCompletionNotify([outcome, item, changed, to, onDone](unsigned code) {
        TagWriteResult result;
        result.code = code;
        const int step = outcome->step.load(std::memory_order_acquire);
        if (step >= 0) result.step = (FilterStep)step;
        const TagWriteResult known = result;
        runGuarded("Tag edit", ^{
            if (!hostIsShuttingDown()) reportOutcome(item, changed, to, *outcome, known);
            if (onDone) onDone(known);
        });
    });
    metadb_io_v2::get()->update_info_async(pfc::list_single_ref_t<metadb_handle_ptr>(item), filter,
                                           core_api::get_main_window(), metadb_io_v2::op_flag_delay_ui, done);
}

}  // namespace simplaylist
