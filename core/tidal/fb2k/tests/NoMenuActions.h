#pragma once
//
//  NoMenuActions.h
//
//  tidal/fb2k/TidalMenuActions.h for a program whose tests ask nobody. Include
//  it once.
//

#include "tidal/fb2k/TidalMenuActions.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

inline std::logic_error notAskedFor() { return std::logic_error("not asked for"); }

#ifndef JL_TEST_SYNC_ACTIONS
void copyTextToClipboard(const std::string &) { throw notAskedFor(); }
void showMessage(std::string_view, const std::string &) { throw notAskedFor(); }
bool confirmSync(std::string_view, const std::string &) { throw notAskedFor(); }
#endif
#ifndef JL_TEST_SAVE_ACTIONS
FolderPick pickSaveFolder(std::size_t, bool, const std::string &) { throw notAskedFor(); }
GenreAnswer askForCollection(const GenreQuestion &) { throw notAskedFor(); }
#endif

JL_COMPONENT_END
