//
//  TidalMenuActions.h
//
//  What the menu commands, the sync and the saver need of the platform, which
//  defines all but the last two. Call them on the main thread.
//

#pragma once

#include "tidal/LibrarySaver.h"
#include "tidal/MenuText.h"

JL_COMPONENT_BEGIN(tidal)

void copyTextToClipboard(const std::string &text);

/// A message with an OK button. Returns when it is closed.
void showMessage(std::string_view title, const std::string &text);

/// The preview with "Apply" and "Cancel". Whether it was Apply.
bool confirmSync(std::string_view title, const std::string &text);

struct FolderPick {
    /// Nothing: cancelled.
    std::optional<std::string> folder = {};
    /// The box, whose change counts even when the panel was cancelled.
    bool isFlat = false;
};
/// The panel for "Save to folder...", with the texts of MenuText.h. `start` may
/// be empty.
FolderPick pickSaveFolder(std::size_t count, bool isFlat, const std::string &start);

/// An editable list with the question's buttons.
GenreAnswer askForCollection(const GenreQuestion &question);

// MARK: Of TidalSync.cpp

/// Signed in, and no sync runs.
bool canStartSync();

/// Starts the preview. The text says why it could not.
std::optional<std::string> startSync(SyncDirection direction);

JL_COMPONENT_END
