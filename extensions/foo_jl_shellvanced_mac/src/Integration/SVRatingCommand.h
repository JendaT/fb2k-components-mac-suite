//
//  SVRatingCommand.h
//  foo_jl_shellvanced_mac
//
//  Rating via foobar2000's context-menu commands (port of AlbumViewVanced's
//  rating command). Main thread only.
//

#pragma once

#import <Foundation/Foundation.h>
#include "../fb2k_sdk.h"

/// YES when the track context menu (built for `sample`) has rating commands.
/// Positive result cached for the session; negative rechecked at most every 5 s.
BOOL SVRatingAvailable(metadb_handle_list_cref sample);

/// Runs the context-menu rating command for `rating` (0-5, 0 = clear) on items.
/// Returns NO if not found / not run.
BOOL SVSetRating(metadb_handle_list_cref items, NSInteger rating);
