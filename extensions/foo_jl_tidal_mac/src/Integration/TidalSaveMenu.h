//
//  TidalSaveMenu.h
//  foo_jl_tidal_mac
//
//  Selection helpers of the "Save to ..." context-menu commands, shared
//  with anything that starts a save the same way.
//

#pragma once

#include "../fb2k_sdk.h"
#import "TidalLibrarySaver.h"

NS_ASSUME_NONNULL_BEGIN

/// The selection as save keys, "<trackID>" or "<trackID>|<QUALITY>", in
/// selection order. Dedupe is on the key: the same track pinned twice is two
/// different files, and collapsing them would export one and silently drop
/// the other.
NSArray<NSString *> *JLTidalSaveKeysFromHandles(metadb_handle_list_cref data);

/// Main thread. Where the saved files go back: the active playlist and, per
/// save key, every selected path of that track that is in it. nil when none
/// of the selected TIDAL tracks is in the active playlist (for example a
/// selection made somewhere else), so nothing is swapped.
JLTidalSwapContext *_Nullable JLTidalCaptureSwapContext(metadb_handle_list_cref data);

NS_ASSUME_NONNULL_END
