//
//  TagWriter.h
//  foo_simplaylist_mac
//
//  The one place that writes a tag (S47): one field of one track, through foobar2000's own tag updater, as Properties does.
//  docs/TAG_EDITING.md has what keeps the rest of the file safe.
//
//  Main thread.
//

#pragma once

#include "simplaylist/TagEditRules.h"
#include "../Core/CoreNames.h"
#include "../fb2k_sdk.h"

#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace simplaylist {

// Every value of a field in a track's info, in order; none when it has no such field.
std::vector<std::string> tagValues(const file_info &info, const std::string &tag);

// The field's tag as the track's info has it, under whichever of its names (TagEdit::heldTag).
TagEdit::HeldTag heldTag(const metadb_handle_ptr &track, const file_info &info, const TagEdit::Field &field);

struct TagWriteResult {
    bool refused = false;                     // the probe's guard, or a quit: nothing was asked of the host
    std::optional<TagEdit::FilterStep> step;  // what the file's own values came to; none when the host never got to them
    unsigned code = 0;                        // the host's metadb_io::t_update_info_state
};

// Writes wanted as the field's values, or removes the field when it is empty, if the file still holds expected. The user
// hears of a file that has changed and, from the host, of an error. onDone, which may be empty, comes once on main.
void writeTag(const metadb_handle_ptr &track, const TagEdit::Field &field, const std::vector<std::string> &expected,
              const std::vector<std::string> &wanted, std::function<void(const TagWriteResult &)> onDone);

#if SIMPLAYLIST_PROBE
// The probe build writes only to files under this folder, links resolved on both sides. Empty, as at the start, refuses
// every file, so no trial can write to a real one.
void setProbeTagFolder(const std::string &folder);
#endif

}  // namespace simplaylist
