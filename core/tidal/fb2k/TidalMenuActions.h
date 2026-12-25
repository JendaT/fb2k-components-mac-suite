//
//  TidalMenuActions.h
//
//  What the menu commands and the sync need of the platform, which defines the
//  first three. Call them on the main thread.
//

#pragma once

#include "tidal/MenuText.h"

JL_COMPONENT_BEGIN(tidal)

void copyTextToClipboard(const std::string &text);

/// A message with an OK button. Returns when it is closed.
void showMessage(std::string_view title, const std::string &text);

/// The preview with "Apply" and "Cancel". Whether it was Apply.
bool confirmSync(std::string_view title, const std::string &text);

// MARK: Of TidalSync.cpp

/// Signed in, and no sync runs.
bool canStartSync();

/// Starts the preview. The text says why it could not.
std::optional<std::string> startSync(SyncDirection direction);

JL_COMPONENT_END
