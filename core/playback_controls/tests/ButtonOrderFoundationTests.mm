#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "playback_controls/ButtonOrder.h"
#include <random>

// The saved order against what NSJSONSerialization reads and writes, which earlier versions used.

using namespace jl::playback_controls;

namespace {
void compare(const std::string& json) {
    NSData* data = [NSData dataWithBytes:json.data() length:json.size()];
    NSArray* list = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    bool usable = [list isKindOfClass:NSArray.class];
    if (usable) for (id item in list) usable = usable && [item respondsToSelector:@selector(integerValue)];

    ButtonOrder order(false);
    CHECK_EQ(order.read(json), usable);
    if (!usable) return;
    std::vector<std::int64_t> numbers;
    for (id item in list) numbers.push_back([item integerValue]);
    CHECK(order.saved() == numbers);
    NSData* written = [NSJSONSerialization dataWithJSONObject:list options:0 error:nil];
    CHECK_EQ(order.json(), std::string(static_cast<const char*>(written.bytes), written.length));
}
}

TEST(asFoundation) {
    @autoreleasepool {
        for (const char* json : {"", "[]", "{}", "[0,1,2,3,4,5]", "[0,1,2,", "[0,1,2,]", " [ 1 , 2 ]\n", "[1.7,\"2\",true,false,4]", "7",
                                 "\"a\"", "[1.0,-0.5,1e2,2.5e-3]", "[\" 3\",\"3x\",\"x3\",\"+4\",\"-1\",\"\",\"1/2\",\"\\u00e9\"]",
                                 "[9223372036854775807,-9223372036854775808]", "[1] x", "[01]", "[null]", "[[1]]", "[{\"a\":1}]"}) compare(json);
        const char* const parts[] = {"0", "1", "2", "3", "4", "5", "6", "-1", "1.5", "4.999", "\"2\"", "\" 5 \"", "true", "false", "null", "[]", "1e1", "100000"};
        std::mt19937 random(7);
        for (int i = 0; i < 2000; i++) {
            std::string json = "[";
            for (unsigned n = random() % 7; n > 0; n--) {
                const char* const part = parts[random() % std::size(parts)];
                json += (json.size() > 1 ? "," : "") + std::string(part);
            }
            compare(json + "]");
        }
    }
}
