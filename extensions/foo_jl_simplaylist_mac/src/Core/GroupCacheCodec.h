//
//  GroupCacheCodec.h
//  foo_simplaylist_mac
//
//  core/simplaylist/LayoutFile.h, which has the format of a cached layout's file, for a GroupLayout. Any thread.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/GroupLayout.h"
#include "CoreNames.h"

namespace simplaylist {

// Nil if the layout isn't full, its arrays aren't parallel, or a string in it can't be written.
JL_HIDDEN NSData *encodeGroupCache(const GroupLayout &layout);
JL_HIDDEN std::optional<std::string> groupCacheText(const GroupLayout &layout);

// Null for anything but a whole, valid version 2 document, which then meets every precondition
// in PlaylistLayoutModel.h.
JL_HIDDEN GroupLayoutPtr decodeGroupCache(NSData *data);
JL_HIDDEN GroupLayoutPtr decodeGroupCache(std::string_view text);

}  // namespace simplaylist
