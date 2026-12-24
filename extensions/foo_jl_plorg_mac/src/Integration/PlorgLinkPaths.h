//
//  PlorgLinkPaths.h
//  foo_plorg_mac
//
//  "Store share tracks through the link" (shared/jl_link_paths.h) for plorg's adds: Finder drops onto a playlist,
//  the Strawberry / DeaDBeeF / Vox imports and Import from Old foo_plorg. Off by default; the setting, the link
//  folder and the sync with other JL components live in the shared header.
//
//  Main thread.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// plorg's configStore prefix, for its own link_paths keys ("foo_plorg.link_paths.enabled" / ".sync").
extern const char *const PlorgLinkPathsPrefix;

// Each path through the link when the option is on for plorg and the link folder points somewhere; otherwise the
// paths unchanged. In: POSIX, file:// or mac-volume:// paths. A path that changes comes back as a POSIX path under
// the link folder (process_locations_async takes it as is; handle_create needs "file://" in front). A mac-volume://
// path whose volume isn't resolved yet stays as it is and is resolved in the background for the next add.
NSArray<NSString *> *PlorgLinkPathsTranslate(NSArray<NSString *> *paths);

NS_ASSUME_NONNULL_END
