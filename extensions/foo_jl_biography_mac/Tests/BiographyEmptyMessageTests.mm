//
//  BiographyEmptyMessageTests.mm
//  foo_jl_biography_mac
//
//  Unit tests for the empty state's text: an artist without a biography
//  must not read as "No track playing". Gating phase of Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#import "../src/Core/BiographyEmptyMessage.h"

#include <string>

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what) do { \
    g_checks++; \
    if (!(cond)) { \
        g_failures++; \
        printf("FAIL [%s] %s\n", g_context.c_str(), what); \
    } \
} while (0)

int main() {
    @autoreleasepool {
        NSString *const noTrack = @"No track playing";

        {
            g_context = "no artist";
            CHECK([[BiographyEmptyMessage messageForArtist:nil] isEqualToString:noTrack],
                  "nil artist reads as no track");
            CHECK([[BiographyEmptyMessage messageForArtist:@""] isEqualToString:noTrack],
                  "empty artist reads as no track");
        }

        {
            g_context = "artist without biography";
            NSString *message = [BiographyEmptyMessage messageForArtist:@"Hakan Polat"];
            CHECK(![message isEqualToString:noTrack],
                  "an artist without a biography does not read as no track");
            CHECK([message isEqualToString:@"No biography found for Hakan Polat"],
                  "names the artist");
        }

        {
            g_context = "non-ASCII artist";
            NSString *message = [BiographyEmptyMessage messageForArtist:@"Şevval Sam"];
            CHECK([message isEqualToString:@"No biography found for Şevval Sam"],
                  "keeps the artist name as given");
        }

        printf("%s: %d checks, %d failures\n",
               g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
