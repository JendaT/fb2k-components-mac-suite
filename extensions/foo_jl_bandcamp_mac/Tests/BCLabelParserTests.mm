#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include "../src/Core/BCLabelParser.h"

using bclabel::Answer;

static NSData *D(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static Answer A(NSString *json, NSString *host) { return [BCLabelParser answerFromData:D(json) host:host]; }

int main() {
    @autoreleasepool {
        g_context = "match by host";
        NSString *two = @"{\"auto\":{\"results\":["
            "{\"name\":\"Same Name\",\"is_label\":false,\"item_url_root\":\"https://other.example.com\"},"
            "{\"name\":\"Same Name\",\"is_label\":true,\"item_url_root\":\"https://Wanted.example.com\"}]}}";
        CHECK(A(two, @"wanted.example.com") == Answer::Label, "label found by host, not by name");
        CHECK(A(two, @"other.example.com") == Answer::NotLabel, "not a label");
        CHECK(A(two, @"third.example.com") == Answer::NotFound, "no such host");
        CHECK(A(two, @"example.com") == Answer::NotFound, "a parent domain is not a match");
        CHECK(A(@"{\"auto\":{\"results\":[]}}", @"a.example") == Answer::NotFound, "empty results");

        g_context = "unreadable";
        CHECK(A(@"nope", @"a.example") == Answer::Unreadable, "not JSON");
        CHECK([BCLabelParser answerFromData:[NSData data] host:@"a.example"] == Answer::Unreadable, "empty data");
        CHECK(A(@"[]", @"a.example") == Answer::Unreadable, "array root");
        CHECK(A(@"{\"auto\":[]}", @"a.example") == Answer::Unreadable, "auto not an object");
        CHECK(A(@"{\"auto\":{\"results\":{}}}", @"a.example") == Answer::Unreadable, "results not an array");
        CHECK(A(@"{\"auto\":{}}", @"a.example") == Answer::Unreadable, "no results");
        CHECK(A(@"{\"error\":true}", @"a.example") == Answer::Unreadable, "no auto");
        CHECK(A(two, @"") == Answer::Unreadable, "no host");

        g_context = "wrong types";
        CHECK(A(@"{\"auto\":{\"results\":[7,null,\"x\",[],{\"item_url_root\":5},{\"item_url_root\":null},"
                 "{\"item_url_root\":\"https://a.example\",\"is_label\":true}]}}", @"a.example") == Answer::Label, "odd entries skipped");
        CHECK(A(@"{\"auto\":{\"results\":[{\"item_url_root\":\"https://a.example\",\"is_label\":\"true\"}]}}", @"a.example") == Answer::Unreadable, "is_label as text");
        CHECK(A(@"{\"auto\":{\"results\":[{\"item_url_root\":\"https://a.example\",\"is_label\":1}]}}", @"a.example") == Answer::Unreadable, "is_label as number");
        CHECK(A(@"{\"auto\":{\"results\":[{\"item_url_root\":\"https://a.example\"}]}}", @"a.example") == Answer::Unreadable, "no is_label");
        CHECK(A(@"{\"auto\":{\"results\":[{\"item_url_root\":\"http://a.example\",\"is_label\":true}]}}", @"a.example") == Answer::NotFound, "not https");
    }
    TEST_MAIN_END();
}
