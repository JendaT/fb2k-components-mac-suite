//
//  IntakeReplyFixtureTests.mm
//  foo_jl_intake_mac
//
//  The output of a detached run, against results recorded from its parser
//  (core/intake/tests/fixtures/replies); IntakeReplyTests has the other
//  parsers.
//
// TEST_DEPS: src/Core/IntakeCliMac.mm
// TEST_DEPS: src/Core/IntakeExecuteTracker.mm
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeLinkReader.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: ../../shared/mac/MacCalendar.mm ../../shared/mac/MacBridge.mm
// TEST_FRAMEWORKS: Cocoa
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeExecuteTracker.h"
#include "TestHarness.h"
#include "intake/tests/RecordedCases.h"
#include "intake/tests/ReplyDumps.h"

using namespace intake;
using namespace reply_dumps;

static std::string folder() {
    const std::string here = __FILE__;
    return here.substr(0, here.rfind("/extensions/")) + "/core/intake/tests/fixtures/replies/";
}

static void same(const std::string &what, bool ok) {
    CHECK(ok, what.c_str());
}

static const std::vector<Reply> kReplies = {
    {"detached", [](std::string_view text) { return envelope(parseDetachedOutput(text)); }},
};

static void testReplies() {
    for (const Reply &reply : kReplies) {
        g_context = reply.name;
        const std::string path = folder() + reply.name;
        const std::string text = recorded::readFile(path + ".json");
        CHECK(!text.empty(), "its file is there");
        if (text.empty()) continue;
        recorded::compare(path + ".txt", recorded::blocks(text, reply.dump), same);
    }
}

static void testDetached() {
    g_context = "detached";
    const char *texts[] = {
        "", " \n", "null", "[]", "{", "{}", "\xEF\xBB\xBF{\"ok\":true,\"data\":1,\"errors\":[]}",
        " {\"ok\":true,\"data\":[],\"errors\":[]}\n", "{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"errors\":[]}", "{\"ok\":1,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"data\":{\"id\":\"itk_00000001\"},\"errors\":[]} warning",
        "warning\n{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":false,\"data\":null,\"errors\":[]}", "{\"ok\":false,\"data\":[],\"errors\":[{\"code\":\"E_A\"}]}",
        "{\"ok\":true,\"data\":[],\"errors\":[{\"code\":\"E_A\",\"msg\":\"\xC3\xA9 \\ud83d\",\"path\":null}]}",
        "{\"ok\":false,\"data\":[{\"id\":\"a\"},{\"id\":2},3,{\"id\":\"b\"}],\"errors\":[{\"code\":\"E_A\",\"path\":\"\"}]}",
        "{\"ok\":false,\"data\":{},\"errors\":[{\"code\":\"E_A\"},{\"code\":\"E_B\",\"path_exists\":true,\"found\":[]}]}",
    };
    std::string out;
    for (const char *text : texts) {
        out += "# detached [" + escaped(text) + "]\n";
        for (const std::string &line : envelope(parseDetachedOutput(text))) out += line + "\n";
    }
    recorded::compare(folder() + "exit-codes.txt", out, same, "# detached ");
}

int main() {
    @autoreleasepool {
        testReplies();
        testDetached();
    }
    CHECK(!recorded::recording(), "a run that records checks nothing");
    TEST_MAIN_END();
}
