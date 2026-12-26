//
//  PlaylistNotesCodec.h
//  foo_simplaylist_mac
//
//  A playlist's notes as the bytes of its notes property: UTF-8 JSON (docs/NOTES.md of the component).
//
//  Tested by tests/PlaylistNotesCodecTests.cpp.
//

#pragma once

#include "PlaylistNotes.h"

#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// Without drafts. nullopt for words that aren't UTF-8; a path that isn't leaves its key out.
std::optional<std::string> encodeNotes(const NoteList &list);

// nullopt for anything but what this version writes: a newer version's, or damaged bytes. Nothing is guessed, so that
// such a property is never taken for an empty one and written over. `at` is at most the count, `was` as stored.
std::optional<NoteList> decodeNotes(const std::string &bytes);

JL_COMPONENT_END
