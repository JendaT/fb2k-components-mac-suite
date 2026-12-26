//
//  TidalMenuActions.h
//
//  What the menu commands need of the platform and of the sync. Each platform
//  defines these functions. Call them on the main thread.
//

#pragma once

#include "tidal/MenuText.h"

JL_COMPONENT_BEGIN(tidal)

void copyTextToClipboard(const std::string &text);

/// Signed in, and no sync runs.
bool canStartSync();

/// Starts the preview. The text says why it could not.
std::optional<std::string> startSync(SyncDirection direction);

/// A message with an OK button. Returns when it is closed.
void showMessage(std::string_view title, const std::string &text);

JL_COMPONENT_END
