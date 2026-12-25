//
//  GroupLists.h
//  foo_simplaylist_mac
//
//  A layout's lists as AppKit code reads them, and back.
//

#pragma once

#import <Foundation/Foundation.h>

#include "simplaylist/PlaylistHost.h"
#include "simplaylist/SharedList.h"
#include "CoreNames.h"

#include <cstdint>
#include <string>

namespace simplaylist {

// The list as an array, at no cost that goes by its length: an element is made when it's asked for, so a push of 50,000
// groups boxes the few in view (E1).
NSArray<NSNumber *> *arrayOf(const SharedList<int64_t> &list);
NSArray<NSNumber *> *arrayOf(const SharedList<double> &list);
NSArray<NSString *> *arrayOf(const SharedList<std::string> &list);

// An array's contents as a list. Nil gives an empty one.
SharedList<int64_t> indexList(NSArray<NSNumber *> *array);
SharedList<double> secondsList(NSArray<NSNumber *> *array);
SharedList<std::string> textList(NSArray<NSString *> *array);

inline NSRange nsRange(IndexRange range) { return NSMakeRange(range.begin, range.end - range.begin); }
inline IndexRange indexRange(NSRange range) { return {range.location, NSMaxRange(range)}; }

}  // namespace simplaylist
