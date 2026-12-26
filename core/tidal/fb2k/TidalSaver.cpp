//
//  TidalSaver.cpp
//

#include "tidal/fb2k/TidalSaver.h"

#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/fb2k/TidalSavedFiles.h"

JL_COMPONENT_BEGIN(tidal)

SaverHost saverHost(std::shared_ptr<Files> files, std::shared_ptr<Processes> processes, NameOrder comesBefore) {
    return {.isEnabled = TidalConfig::isDownloadFeatureEnabled,
            .libraryRoot = TidalConfig::getLibraryRoot,
            .genreMap = TidalConfig::getGenreMapJSON,
            .setGenreMap = TidalConfig::setGenreMapJSON,
            .findFfmpeg = [files = std::move(files), processes = std::move(processes)] { return findFfmpeg(*files, *processes); },
            .comesBefore = std::move(comesBefore),
            .onHostMain = [](Task task) { fb2k::inMainThread(std::move(task)); },
            .askForCollection = askForCollection,
            .writeTags = writeFileTags,
            .swapRows = swapPlaylistRows};
}

LibrarySaver &librarySaver() {
    // Never destroyed: its lane may run while the program ends.
    static auto *const saver = [] {
        const TidalPlatform &platform = component().platform;
        return new LibrarySaver({.api = platform.api,
                                 .streams = platform.services.streams,
                                 .dash = platform.dash,
                                 .http = platform.downloadHttp,
                                 .files = platform.files,
                                 .processes = platform.processes,
                                 .temporaryFolder = platform.temporaryFolder,
                                 .executor = platform.executor,
                                 .clock = platform.clock,
                                 .host = saverHost(platform.files, platform.processes, platform.comesBefore)});
    }();
    return *saver;
}

JL_COMPONENT_END
