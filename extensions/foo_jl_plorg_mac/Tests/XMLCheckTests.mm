//
//  XMLCheckTests.mm
//  foo_plorg_mac
//
//  NSXMLParser as the second parser of an edited collection. Made-up content.
//

#import <Foundation/Foundation.h>

#include "../src/Core/MacDisk.h"
#include "../src/Core/XMLCheck.h"
#include "plorg/TraktorNml.h"

#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <string>

using namespace plorg_link;

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL %s\n", std::string(what).c_str());                      \
        }                                                                        \
    } while (0)

static const char kList[] = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";

static std::string collection(int tracks, const std::string &comment) {
    std::string xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n<NML VERSION=\"20\"><COLLECTION ENTRIES=\"" +
                      std::to_string(tracks) + "\">";
    for (int i = 0; i < tracks; i++) {
        xml += "<ENTRY TITLE=\"T\xC5\x99i &amp; &#x159;\"><LOCATION DIR=\"/:a/:\" FILE=\"" + std::to_string(i) +
               "\" VOLUME=\"Disk\" VOLUMEID=\"Disk\"></LOCATION>\n<INFO COMMENT=\"" + comment + "\"></INFO>\n</ENTRY>\n";
    }
    return xml + "</COLLECTION>\n<PLAYLISTS><NODE TYPE=\"FOLDER\" NAME=\"$ROOT\"><SUBNODES COUNT=\"1\">"
                 "<NODE TYPE=\"PLAYLIST\" NAME=\"A\"><PLAYLIST ENTRIES=\"0\" TYPE=\"LIST\" UUID=\"" + kList +
           "\"></PLAYLIST>\n</NODE>\n</SUBNODES>\n</NODE>\n</PLAYLISTS>\n</NML>\n";
}

static bool verified(const std::string &xml, std::string &err) {
    auto doc = NmlDocument::parse(NmlBytes::fromString(xml), err);
    if (!doc) return false;
    NmlEdit edit;
    edit.playlistKeys[kList] = {"Disk/:a/:1", "Disk/:a/:0"};
    std::string out;
    return applyEdit(*doc, edit, out, err) && verifyEdit(*doc, edit, NmlBytes::fromString(out), acceptedByXMLParser, err);
}

int main(void) {
    @autoreleasepool {
        CHECK(acceptedByXMLParser("<x><a b=\"1\"></a>\n</x>"), "well-formed");
        CHECK(acceptedByXMLParser("<x>\xC5\x99 &#x159; &amp; ></x>"), "text and entities");
        for (const char *bad : {"", "x", "<x>", "<x></y>", "<x><a></x></a>", "<x a=\"1\" a=\"2\"></x>", "<x>&nope;</x>", "<x>\x01</x>",
                                "<x>\xFF</x>", "<x a=\"<\"></x>", "<x></x><x></x>", "<?xml encoding=\"UTF-8\"?><x></x>"}) {
            CHECK(!acceptedByXMLParser(bad), std::string("refused: ") + bad);
        }

        std::string err;
        CHECK(verified(collection(2, "-> x &#xA;"), err), "an edit: " + err);
        // Several megabytes, so in several pieces.
        CHECK(verified(collection(9000, std::string(1000, 'x')), err), "a large collection: " + err);

        // Read by us, refused by this parser.
        std::string loose = collection(2, "x");
        loose.replace(0, 19, "<?xml");
        CHECK(!verified(loose, err) && err.find("not valid XML") != std::string::npos, "no version in the declaration: " + err);

        // From the disk, through the component's own Files.
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"plorg_nml_test.%@", NSUUID.UUID.UUIDString]];
        const std::string sample = collection(3, "y");
        CHECK([[NSData dataWithBytes:sample.data() length:sample.size()] writeToFile:path atomically:NO], "test file written");
        auto bytes = NmlBytes::read(macFiles(), path.fileSystemRepresentation, err);
        CHECK(bytes && std::string(bytes->data(), bytes->size()) == sample, "file read");
        chmod(path.fileSystemRepresentation, 0);
        CHECK(geteuid() == 0 || (!NmlBytes::read(macFiles(), path.fileSystemRepresentation, err) &&
                                 err == "cannot open the collection: Permission denied"), "not allowed: " + err);
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        CHECK(!NmlBytes::read(macFiles(), path.fileSystemRepresentation, err) &&
              err == "cannot open the collection: No such file or directory", "missing file: " + err);
        CHECK(!NmlBytes::read(macFiles(), "/", err) && err == "the collection is not a file", "folder: " + err);

        printf("XMLCheck tests: %d checks, %d failures\n", g_checks, g_failures);
        return g_failures > 0 ? 1 : 0;
    }
}
