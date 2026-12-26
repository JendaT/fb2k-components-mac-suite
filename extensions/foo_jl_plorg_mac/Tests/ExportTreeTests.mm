//
//  ExportTreeTests.mm
//  foo_plorg_mac
//
//  The name on the disk of a tree that is exported, for a name with an accented
//  letter in either form, as NSString writes it.
//

#import <Foundation/Foundation.h>
#include "../src/Core/OrganizerFiles.h"
#include "../../../shared/mac/Bridge.h"
#include "../../../shared/mac/Services.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/tests/OrganizerFakes.h"

using namespace jl::plorg;
using jl::ns, jl::str;

static std::string onlyNameIn(NSString *folder) {
    const auto list = jl::makeFiles()->list(str(folder));
    return list && list.value().size() == 1 ? list.value().front().name : "not one file";
}

TEST(exportedNames) {
    const NSStringEncoding utf8 = NSUTF8StringEncoding;
    NSFileManager *const files = NSFileManager.defaultManager;
    for (const std::string name : {"P\u0159ehled.yaml", "Pr\u030cehled.yaml"}) {
        NSString *const folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"jl-plorg-export-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *const theirs = [folder stringByAppendingPathComponent:@"theirs"], *const ours = [folder stringByAppendingPathComponent:@"ours"];
        for (NSString *each in @[theirs, ours]) CHECK([files createDirectoryAtPath:each withIntermediateDirectories:YES attributes:nil error:nil]);
        // As a panel may give it: unlike fileURLWithPath:, this keeps the form.
        NSURL *const url = [NSURL fileURLWithFileSystemRepresentation:(str(theirs) + "/" + name).c_str() isDirectory:NO relativeToURL:nil];
        CHECK([@"tree" writeToURL:url atomically:YES encoding:utf8 error:nil]);

        organizer_cases::World world;
        organizer_cases::FakePanel panel(world);
        panel.organizer.files = organizerFiles();
        panel.tree.appendRoot(makeNode(PlaylistNode::Kind::Playlist, "A"));
        for (int turn = 0; turn < 2; ++turn) {  // the second over the first
            panel.commands.exportTree(str(ours) + "/" + name);
            CHECK_EQ(onlyNameIn(ours), onlyNameIn(theirs));
        }
        CHECK_EQ(str([NSString stringWithContentsOfFile:[ours stringByAppendingPathComponent:ns(name)] encoding:utf8 error:nil]), panel.tree.text());
        [files removeItemAtPath:folder error:nil];
    }
}
