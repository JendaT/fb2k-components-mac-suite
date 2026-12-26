#pragma once
#include "common/DragEntities.h"
#include "queue_manager/PanelReload.h"
#include "queue_manager/QueueDrop.h"
#include "queue_manager/QueuePanel.h"
#include <SDK/foobar2000.h>
JL_COMPONENT_BEGIN(queue_manager)

// What the panel shows and does. Main thread.

struct QueueEntry { metadb_handle_ptr track; QueueRow row; };
std::vector<QueueEntry> readQueue();

// Moves the entry to the front and lets playback take it from there. Nothing happens if the queue has changed since
// it was read: the reload that follows shows it.
void playEntry(const std::vector<QueueEntry>& shown, std::size_t index, PanelReload& panel);

// False: nothing to move, or the rows aren't there any more.
bool moveRows(const std::vector<std::size_t>& rows, std::size_t before, PanelReload& panel);
bool insertRows(const PlaylistRows& dragged, std::size_t before, PanelReload& panel);
// Tracks by location, in no playlist. nullopt or an empty list: the drag had none to read.
bool insertTracks(const std::optional<drag::OrderedDrop>& dragged, std::size_t before, PanelReload& panel);
// Adds the links of the text to the active playlist, and once foobar2000 has read them, to the end of the queue.
bool queueLinks(std::string_view text);
void refuseFiles();

void runMenuCommand(int id);                                       // of contextMenu()

JL_COMPONENT_END
