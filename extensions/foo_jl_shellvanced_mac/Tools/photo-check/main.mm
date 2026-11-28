//
//  photo-check: runs the plug-in's artist photo decisions (SVArtistPhotoResolver) from the command line
//  against the library evidence exported by the plug-in. Writes nothing to the plug-in cache (the only
//  shared file is spotify-budget.json, which keeps the Spotify request budget honest for both).
//
//  Usage: photo-check [--evidence PATH] [--out DIR] [--spotify-only|--deezer-only] [--max-requests N]
//                     [--all | NAME...]
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "SVArtistPhotoResolver.h"
#import "SVSpotifyClient.h"
#import "SVSpotifyCredentials.h"
#include "../../../../shared/ArtistNames.h"

static NSString *KeyOf(NSString *name) {
    return [NSString stringWithUTF8String:artistnames::artistKey(name.UTF8String ?: "").c_str()] ?: @"";
}

static NSString *StatusText(SVSpotifyStatus st) {
    switch (st) {
        case SVSpotifyStatusOK: return @"ok";
        case SVSpotifyStatusFailed: return @"failed";
        case SVSpotifyStatusBlocked: return @"blocked";
        case SVSpotifyStatusAuthFailed: return @"authfailed";
        case SVSpotifyStatusUnavailable: return @"unavailable";
        case SVSpotifyStatusBudget: return @"budget";
    }
    return @"?";
}

static void Usage(void) {
    puts("usage: photo-check [--evidence PATH] [--out DIR] [--spotify-only|--deezer-only] [--max-requests N]\n"
         "                   [--all | NAME...]\n"
         "  --evidence PATH   library-evidence.json (default ~/Library/Caches/foo_jl_shellvanced/artists/library-evidence.json)\n"
         "  --out DIR         where photos are saved as <name>.spotify.jpg / <name>.deezer.jpg (default Tools/photo-check/build/out)\n"
         "  --spotify-only    skip Deezer;  --deezer-only  skip Spotify\n"
         "  --max-requests N  cap on Spotify API requests for this run (default 40; also bound by the shared 24 h budget)\n"
         "  --all             check every artist in the evidence file\n"
         "Prints a decision trace per artist and a summary table. Credentials come from the Keychain and are never printed.");
}

static NSString *FileSafe(NSString *s) {
    return [[s stringByReplacingOccurrencesOfString:@"/" withString:@"_"] stringByReplacingOccurrencesOfString:@":" withString:@"_"];
}

static void PrintBudget(const char *when) {
    SVSpotifyClient *sp = [SVSpotifyClient shared];
    printf("spotify budget %s: %ld of 120 requests left (rolling 24 h); this run: %ld/%ld used\n", when,
           (long)sp.budgetRemaining, (long)sp.sessionRequestCount, (long)sp.sessionRequestCap);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *home = NSHomeDirectory();
        NSString *evidencePath = [home stringByAppendingPathComponent:@"Library/Caches/foo_jl_shellvanced/artists/library-evidence.json"];
        NSString *outDir = @"Tools/photo-check/build/out";
        BOOL doSpotify = YES, doDeezer = YES, all = NO;
        NSInteger maxRequests = 40;
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            NSString *a = [NSString stringWithUTF8String:argv[i]];
            if ([a isEqualToString:@"--help"] || [a isEqualToString:@"-h"]) { Usage(); return 0; }
            else if ([a isEqualToString:@"--evidence"] && i + 1 < argc) evidencePath = [NSString stringWithUTF8String:argv[++i]];
            else if ([a isEqualToString:@"--out"] && i + 1 < argc) outDir = [NSString stringWithUTF8String:argv[++i]];
            else if ([a isEqualToString:@"--max-requests"] && i + 1 < argc) maxRequests = atol(argv[++i]);
            else if ([a isEqualToString:@"--spotify-only"]) doDeezer = NO;
            else if ([a isEqualToString:@"--deezer-only"]) doSpotify = NO;
            else if ([a isEqualToString:@"--all"]) all = YES;
            else if ([a hasPrefix:@"--"]) { fprintf(stderr, "unknown option %s\n", argv[i]); Usage(); return 2; }
            else [names addObject:a];
        }
        if (names.count == 0 && !all) { Usage(); return 2; }

        NSData *data = [NSData dataWithContentsOfFile:evidencePath];
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSArray *arr = [json isKindOfClass:[NSDictionary class]] ? json[@"artists"] : nil;
        if (![arr isKindOfClass:[NSArray class]]) {
            fprintf(stderr, "cannot read evidence file %s (start foobar2000 with the plug-in so it is exported)\n", evidencePath.UTF8String);
            return 1;
        }
        NSMutableDictionary<NSString *, SVArtistEvidence *> *byKey = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *allNames = [NSMutableArray array];
        for (id d in arr) {
            SVArtistEvidence *e = [SVArtistEvidence evidenceFromDictionary:d];
            if (!e) continue;
            byKey[KeyOf(e.name)] = e;
            [allNames addObject:e.name];
        }
        if (all) names = allNames;

        [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

        SVSpotifyClient *sp = [SVSpotifyClient shared];
        sp.sessionRequestCap = maxRequests;
        sp.rateLimitLogger = ^(NSString *line) { fprintf(stderr, "%s\n", line.UTF8String); };
        if (doSpotify) {
            printf("spotify credentials: %s\n", [SVSpotifyCredentials isConfigured] ? "present in Keychain" : "NOT configured");
            NSTimeInterval until = sp.blockedUntil;
            if (until > 0) {
                NSDateFormatter *f = [[NSDateFormatter alloc] init];
                f.dateFormat = @"yyyy-MM-dd HH:mm:ss Z";
                printf("spotify BLOCKED (spotify-block.json) until %s\n", [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:until]].UTF8String);
            }
            PrintBudget("at start");
        }

        NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
        __block NSUInteger index = 0;
        __block void (^next)(void);
        next = ^{
            if (index >= names.count) {
                printf("\n%-32s | %-22s | %-10s | %s\n", "name", "spotify", "deezer", "chosen");
                for (NSArray<NSString *> *r in rows) printf("%-32s | %-22s | %-10s | %s\n", [r[0] UTF8String], [r[1] UTF8String], [r[2] UTF8String], [r[3] UTF8String]);
                if (doSpotify) PrintBudget("at end");
                CFRunLoopStop(CFRunLoopGetMain());
                return;
            }
            NSString *name = names[index++];
            SVArtistEvidence *ev = byKey[KeyOf(name)];
            printf("\n== %s\n", name.UTF8String);
            if (!ev) {
                printf("  no evidence for this artist in %s\n", evidencePath.UTF8String);
                [rows addObject:@[name, @"-", @"-", @"(no evidence)"]];
                next();
                return;
            }
            void (^dump)(NSString *, SVPhotoOutcome *) = ^(NSString *label, SVPhotoOutcome *o) {
                printf("[%s]\n", label.UTF8String);
                for (NSString *l in o.trace) printf("  %s\n", l.UTF8String);
            };
            void (^runDeezer)(SVPhotoOutcome *) = ^(SVPhotoOutcome *spo) {
                NSString *spText = !doSpotify ? @"-"
                    : spo.kind == SVPhotoReal ? @"real" : spo.verifiedMiss ? @"miss"
                    : [NSString stringWithFormat:@"failed:%@", StatusText(spo.status)];
                if (spo.kind == SVPhotoReal && spo.data)
                    [spo.data writeToFile:[outDir stringByAppendingPathComponent:[FileSafe(ev.name) stringByAppendingString:@".spotify.jpg"]] atomically:YES];
                void (^finish)(SVPhotoOutcome *) = ^(SVPhotoOutcome *dzo) {
                    NSString *dzText = !doDeezer ? @"-"
                        : dzo.kind == SVPhotoReal ? @"real" : dzo.kind == SVPhotoCoverLike ? @"coverlike"
                        : dzo.verifiedMiss ? @"miss" : @"failed";
                    if (doDeezer && dzo.data && dzo.kind != SVPhotoNone)
                        [dzo.data writeToFile:[outDir stringByAppendingPathComponent:[FileSafe(ev.name) stringByAppendingString:@".deezer.jpg"]] atomically:YES];
                    NSString *chosen = spo.kind == SVPhotoReal ? @"spotify"
                        : dzo.kind == SVPhotoReal ? @"deezer"
                        : dzo.kind == SVPhotoCoverLike ? @"deezer-coverlike" : @"cover-fallback";
                    printf("RESULT spotify=%s deezer=%s  chosen=%s\n", spText.UTF8String, dzText.UTF8String, chosen.UTF8String);
                    [rows addObject:@[ev.name, spText, dzText, chosen]];
                    next();
                };
                if (!doDeezer) { finish(nil); return; }
                [[SVArtistPhotoResolver shared] resolveDeezer:ev completion:^(SVPhotoOutcome *dzo) {
                    dump(@"deezer", dzo);
                    finish(dzo);
                }];
            };
            if (!doSpotify) { runDeezer(nil); return; }
            [[SVArtistPhotoResolver shared] resolveSpotify:ev urgent:NO completion:^(SVPhotoOutcome *spo) {
                dump(@"spotify", spo);
                runDeezer(spo);
            }];
        };
        dispatch_async(dispatch_get_main_queue(), next);
        CFRunLoopRun();
        next = nil;
    }
    return 0;
}
