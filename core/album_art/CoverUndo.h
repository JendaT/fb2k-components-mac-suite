#pragma once

#include "album_art/CoverLog.h"
#include "album_art/PanelSave.h"

JL_COMPONENT_BEGIN(album_art)

struct UndoReport {
    enum class End {
        Undone,
        NoTrash,                                                   // nothing was done: the user has to say whether the picture may be deleted
        Kept,                                                      // nothing was done; message says why
    } end = End::Kept;
    std::string message;
};
// Takes a saved picture out of its folder and gives those that it replaced their names back. Only if the file is still the one that
// was saved and all the old ones are there; else nothing changes. If a step fails, all is as before. On the lane of the files.
UndoReport undoSave(Files& files, WriteHost& writer, const SavedCover& saved, const std::string& folder, bool mayDelete, path::Style style = path::kNative);

struct UndoParts {
    std::shared_ptr<CoverLog> covers;
    std::shared_ptr<WriteHost> writer;
    std::shared_ptr<ArtHost> art;
    std::shared_ptr<Files> files;
    std::shared_ptr<Prompts> prompts;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<Log> log;
    WriteGate& gate;
};
// The same with its questions, the list and the panels. folder: the cover's, as the disk names it now, or empty if its disk isn't there.
// Main thread; returns at once. A successful one says nothing: the panels show it.
void undoSaved(SavedCover saved, std::string folder, UndoParts parts, path::Style style = path::kNative);

JL_COMPONENT_END
