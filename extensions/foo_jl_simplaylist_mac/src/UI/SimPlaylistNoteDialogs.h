//
//  SimPlaylistNoteDialogs.h
//  foo_simplaylist_mac
//
//  The dialogs of the notes between tracks, as core asks for them (core/simplaylist/NoteMenu.h). Each runs the run loop
//  and answers before the call returns. Main thread.
//

#pragma once

#include "simplaylist/NoteMenu.h"

namespace simplaylist {

jl::simplaylist::NoteDialogs &noteDialogs();

}  // namespace simplaylist
