//
//  GroupLists.mm
//  foo_simplaylist_mac
//

#import "GroupLists.h"

#include "Bridge.h"

#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace {

id objectOf(int64_t value) { return @(value); }
id objectOf(double value) { return @(value); }
id objectOf(const std::string &value) {
    // Foundation takes one byte order mark in front as no part of the text. The list's text has one only if it's meant.
    constexpr std::string_view kMark = "\xEF\xBB\xBF";
    return value.starts_with(kMark) ? jl::ns(std::string(kMark) + value) : jl::ns(value);
}

}  // namespace

// The three kinds of list behind one class: only one of them has anything in it.
@interface SimPlaylistListArray : NSArray {
@public
    simplaylist::SharedList<int64_t> _indexes;
    simplaylist::SharedList<double> _seconds;
    simplaylist::SharedList<std::string> _texts;
}
@end

@implementation SimPlaylistListArray

- (NSUInteger)count {
    return _indexes.size() + _seconds.size() + _texts.size();
}

- (id)objectAtIndex:(NSUInteger)index {
    if (index < _indexes.size()) return objectOf(_indexes[index]);
    if (index < _seconds.size()) return objectOf(_seconds[index]);
    if (index < _texts.size()) return objectOf(_texts[index]);
    [NSException raise:NSRangeException format:@"index %lu beyond %lu", (unsigned long)index, (unsigned long)self.count];
    return nil;
}

// Nobody changes it, so a copy is itself.
- (id)copyWithZone:(NSZone *)zone {
    return self;
}

@end

namespace simplaylist {

NSArray<NSNumber *> *arrayOf(const SharedList<int64_t> &list) {
    SimPlaylistListArray *array = [[SimPlaylistListArray alloc] init];
    array->_indexes = list;
    return array;
}

NSArray<NSNumber *> *arrayOf(const SharedList<double> &list) {
    SimPlaylistListArray *array = [[SimPlaylistListArray alloc] init];
    array->_seconds = list;
    return array;
}

NSArray<NSString *> *arrayOf(const SharedList<std::string> &list) {
    SimPlaylistListArray *array = [[SimPlaylistListArray alloc] init];
    array->_texts = list;
    return array;
}

SharedList<int64_t> indexList(NSArray<NSNumber *> *array) {
    std::vector<int64_t> values;
    values.reserve(array.count);
    for (NSNumber *number in array) values.push_back(number.integerValue);
    return values;
}

SharedList<double> secondsList(NSArray<NSNumber *> *array) {
    std::vector<double> values;
    values.reserve(array.count);
    for (NSNumber *number in array) values.push_back(number.doubleValue);
    return values;
}

SharedList<std::string> textList(NSArray<NSString *> *array) {
    return jl::strs(array);
}

}  // namespace simplaylist
