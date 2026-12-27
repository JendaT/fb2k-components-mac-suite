#pragma once

#include <SDK/foobar2000.h>
#include "album_art/ArtMenu.h"
#include "album_art/AutoCovers.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(album_art)

// The automatic covers, the list of saved covers and its Undo, for the whole process: made at the first use and never destroyed.
// Main thread, but for the log's own rules.

struct CoverPlatform {
    std::shared_ptr<CoverFinder> finder;
    std::function<std::set<std::string>()> sources;
    std::function<bool()> online;
    std::shared_ptr<WriteHost> writer;
    std::shared_ptr<Files> files;
    std::shared_ptr<SettingsStore> settings;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<LocalCalendar> calendar;
    std::shared_ptr<Prompts> prompts;
    std::shared_ptr<Log> log;
    std::string folder, cacheFolder;                               // for the list, and for the covers that are only shown; they may have to be made
};
CoverPlatform coverPlatform();                                     // each platform's own files define it

std::shared_ptr<CoverLog> coverLog();
std::shared_ptr<CoverCache> coverCache();
void startCovers();                                                // when foobar2000 has started
AutoCovers& autoCovers();
void findCoversOf(metadb_handle_list_cref tracks);                 // of their albums, once the user has agreed

void clearShownCovers();                                           // and the panels show none of them any more

// For CoverFallback, on any thread. Nothing before startCovers and once foobar2000 quits.
std::optional<ShownCover> shownCoverOf(const metadb_handle_ptr& track);
std::optional<Bytes> readShownCover(const ShownCover& cover);      // waits for the computer's own disk

AlbumNote albumNote(const metadb_handle_ptr& track);               // of the folder it is in
void undoSavedCover(const metadb_handle_ptr& track);               // the one that albumNote names
void undoSavedCover(const std::string& id);
std::optional<std::string> fileOf(const SavedCover& cover);        // as the disk names it now; nothing if its disk isn't there

// A folder as foobar2000 names it, for storeSkipFolders, and back. Empty if there is none.
std::string hostFolderOf(const std::string& native);
std::string nativeFolderOf(const std::string& host);

JL_COMPONENT_END
