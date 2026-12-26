#pragma once
#include <SDK/foobar2000.h>
#include "playback_controls/MenuCommands.h"

// The commands of foobar2000's context menu, asked of their owners: the entries of the menu itself have no ids.
JL_COMPONENT_BEGIN(playback_controls)

struct ContextCommand { contextmenu_item::ptr owner; t_uint32 index = 0; };

// Those that the full menu has for these tracks, by path. What fails is left out and on the console.
std::vector<CommandEntry> contextCommands(metadb_handle_list_cref tracks, const GUID& caller);

// `sub` is null for a command that is one entry by itself. False: there is no such entry for these tracks.
bool displayOf(const ContextCommand& command, const GUID& sub, metadb_handle_list_cref tracks, const GUID& caller, unsigned& flags);
bool runContextCommand(const ContextCommand& command, const GUID& sub, metadb_handle_list_cref tracks, const GUID& caller);

JL_COMPONENT_END
