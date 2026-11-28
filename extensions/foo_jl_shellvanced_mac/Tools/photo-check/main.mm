//
//  photo-check: runs the plug-in's artist photo decisions (SVArtistPhotoResolver) from the command line
//  against the library evidence exported by the plug-in. Writes nothing to the plug-in's artist cache except the
//  shared rate-limit state (spotify-budget.json, spotify-block.json, soundcloud-block.json, soundcloud-client.json);
//  the SoundCloud followings are cached under --out.
//
//  Usage: photo-check [--evidence PATH] [--out DIR] [--soundcloud-only|--spotify-only|--deezer-only]
//                     [--profile URL] [--max-requests N] [--all | NAME...]
//

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import "SVArtistPhotoResolver.h"
#import "SVSpotifyClient.h"
#import "SVSoundCloudClient.h"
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
    puts("usage: photo-check [--evidence PATH] [--out DIR] [--soundcloud-only|--spotify-only|--deezer-only]\n"
         "                   [--profile URL] [--max-requests N] [--all | NAME...]\n"
         "  --evidence PATH   library-evidence.json (default ~/Library/Caches/foo_jl_shellvanced/artists/library-evidence.json)\n"
         "  --out DIR         where photos are saved as <name>.soundcloud.jpg / .soundcloud-banner.jpg / .spotify.jpg / .deezer.jpg (default Tools/photo-check/build/out)\n"
         "  --soundcloud-only / --spotify-only / --deezer-only   run just that source (default: all three)\n"
         "  --profile URL     your SoundCloud profile (followed accounts are matched first); default: the saved preference\n"
         "                    (soundcloud-profile.txt next to the evidence file), else none\n"
         "  --max-requests N  cap on Spotify Web API requests for this run (default 40; also bound by the shared 24 h budget)\n"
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
        BOOL doSoundCloud = YES, doSpotify = YES, doDeezer = YES, all = NO;
        NSString *profile = nil;
        NSInteger maxRequests = 40;
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            NSString *a = [NSString stringWithUTF8String:argv[i]];
            if ([a isEqualToString:@"--help"] || [a isEqualToString:@"-h"]) { Usage(); return 0; }
            else if ([a isEqualToString:@"--evidence"] && i + 1 < argc) evidencePath = [NSString stringWithUTF8String:argv[++i]];
            else if ([a isEqualToString:@"--out"] && i + 1 < argc) outDir = [NSString stringWithUTF8String:argv[++i]];
            else if ([a isEqualToString:@"--max-requests"] && i + 1 < argc) maxRequests = atol(argv[++i]);
            else if ([a isEqualToString:@"--profile"] && i + 1 < argc) profile = [NSString stringWithUTF8String:argv[++i]];
            else if ([a isEqualToString:@"--soundcloud-only"]) { doSpotify = NO; doDeezer = NO; }
            else if ([a isEqualToString:@"--spotify-only"]) { doSoundCloud = NO; doDeezer = NO; }
            else if ([a isEqualToString:@"--deezer-only"]) { doSoundCloud = NO; doSpotify = NO; }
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

        if (!profile) {
            NSString *saved = [NSString stringWithContentsOfFile:[[evidencePath stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"soundcloud-profile.txt"]
                                                        encoding:NSUTF8StringEncoding error:nil];
            profile = [saved stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
        if (doSoundCloud) {
            SVSoundCloudClient *scc = [SVSoundCloudClient shared];
            scc.logger = ^(NSString *line) { fprintf(stderr, "%s\n", line.UTF8String); };
            scc.followsCacheURL = [NSURL fileURLWithPath:[outDir stringByAppendingPathComponent:@"soundcloud-follows.json"]];
            [SVArtistPhotoResolver shared].soundCloudProfileURL = profile;
            printf("soundcloud profile: %s\n", profile.length ? profile.UTF8String : "(none: followed-accounts step skipped)");
            NSTimeInterval until = scc.blockedUntil;
            if (until > 0) printf("soundcloud BLOCKED (soundcloud-block.json) until %s\n", [NSDate dateWithTimeIntervalSince1970:until].description.UTF8String);
        }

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
                printf("\n%-28s | %-30s | %-18s | %-10s | %s\n", "name", "soundcloud", "spotify", "deezer", "chosen");
                for (NSArray<NSString *> *r in rows)
                    printf("%-28s | %-30s | %-18s | %-10s | %s\n", [r[0] UTF8String], [r[1] UTF8String], [r[2] UTF8String], [r[3] UTF8String], [r[4] UTF8String]);
                if (doSoundCloud) printf("soundcloud requests this run: %ld%s\n", (long)SVSoundCloudClient.shared.requestCount,
                                          SVSoundCloudClient.shared.isBlocked ? " (BLOCKED by a 429)" : "");
                if (doSpotify) PrintBudget("at end");
                CFRunLoopStop(CFRunLoopGetMain());
                return;
            }
            NSString *name = names[index++];
            SVArtistEvidence *ev = byKey[KeyOf(name)];
            printf("\n== %s\n", name.UTF8String);
            if (!ev) {
                printf("  no evidence for this artist in %s\n", evidencePath.UTF8String);
                [rows addObject:@[name, @"-", @"-", @"-", @"(no evidence)"]];
                next();
                return;
            }
            void (^dump)(NSString *, SVPhotoOutcome *) = ^(NSString *label, SVPhotoOutcome *o) {
                printf("[%s]\n", label.UTF8String);
                for (NSString *l in o.trace) printf("  %s\n", l.UTF8String);
            };
            void (^save)(NSData *, NSString *) = ^(NSData *d, NSString *suffix) {
                if (d.length) [d writeToFile:[outDir stringByAppendingPathComponent:[FileSafe(ev.name) stringByAppendingString:suffix]] atomically:YES];
            };
            void (^runDeezer)(SVPhotoOutcome *, SVPhotoOutcome *, NSString *) = ^(SVPhotoOutcome *sco, SVPhotoOutcome *spo, NSString *spText) {
                NSString *scText = !doSoundCloud ? @"-"
                    : sco.scStatus ? [NSString stringWithFormat:@"%@%@%@", sco.scStatus, sco.scSlug ? [@" " stringByAppendingString:sco.scSlug] : @"",
                                      sco.kind == SVPhotoReal ? @"" : @" (no photo)"]
                    : [NSString stringWithFormat:@"failed:%@", StatusText(sco.status)];
                if (sco.kind == SVPhotoReal) save(sco.data, @".soundcloud.jpg");
                save(sco.bannerData, @".soundcloud-banner.jpg");
                if (spo.kind == SVPhotoReal) save(spo.data, @".spotify.jpg");
                void (^finish)(SVPhotoOutcome *) = ^(SVPhotoOutcome *dzo) {
                    NSString *dzText = !doDeezer ? @"-"
                        : dzo.kind == SVPhotoReal ? @"real" : dzo.kind == SVPhotoCoverLike ? @"coverlike"
                        : dzo.verifiedMiss ? @"miss" : @"failed";
                    if (doDeezer && dzo.kind != SVPhotoNone) save(dzo.data, @".deezer.jpg");
                    const BOOL scReal = sco.kind == SVPhotoReal;
                    const BOOL scStrong = scReal && ([sco.scStatus isEqualToString:@"Followed"] || [sco.scStatus isEqualToString:@"Confirmed"]);
                    NSString *chosen = scStrong ? @"soundcloud"
                        : spo.kind == SVPhotoReal ? @"spotify"
                        : dzo.kind == SVPhotoReal ? @"deezer"
                        : scReal ? @"soundcloud-probable"
                        : dzo.kind == SVPhotoCoverLike ? @"deezer-coverlike" : @"cover-fallback";
                    printf("RESULT soundcloud=%s spotify=%s deezer=%s  chosen=%s  banner=%s\n", scText.UTF8String, spText.UTF8String, dzText.UTF8String, chosen.UTF8String,
                           sco.scBannerURL.length ? sco.scBannerURL.UTF8String : "-");
                    [rows addObject:@[ev.name, scText, spText, dzText, chosen]];
                    next();
                };
                if (!doDeezer) { finish(nil); return; }
                [[SVArtistPhotoResolver shared] resolveDeezer:ev completion:^(SVPhotoOutcome *dzo) {
                    dump(@"deezer", dzo);
                    finish(dzo);
                }];
            };
            void (^runSpotify)(SVPhotoOutcome *) = ^(SVPhotoOutcome *sco) {
                if (!doSpotify) {
                    // The confirmed SoundCloud bio's Spotify id: public oEmbed, no Web API request.
                    if (doSoundCloud && sco.spotifyId.length) {
                        [[SVArtistPhotoResolver shared] resolveSpotifyOEmbed:sco.spotifyId completion:^(SVPhotoOutcome *eo) {
                            dump(@"spotify-oembed", eo);
                            runDeezer(sco, eo, eo.kind == SVPhotoReal ? @"oembed" : @"oembed-failed");
                        }];
                        return;
                    }
                    runDeezer(sco, nil, @"-");
                    return;
                }
                [[SVArtistPhotoResolver shared] resolveSpotify:ev urgent:NO completion:^(SVPhotoOutcome *spo) {
                    dump(@"spotify", spo);
                    NSString *spText = spo.kind == SVPhotoReal ? @"real" : spo.verifiedMiss ? @"miss"
                        : [NSString stringWithFormat:@"failed:%@", StatusText(spo.status)];
                    runDeezer(sco, spo, spText);
                }];
            };
            if (!doSoundCloud) { runSpotify(nil); return; }
            [[SVArtistPhotoResolver shared] resolveSoundCloud:ev completion:^(SVPhotoOutcome *sco) {
                dump(@"soundcloud", sco);
                runSpotify(sco);
            }];
        };
        dispatch_async(dispatch_get_main_queue(), next);
        CFRunLoopRun();
        next = nil;
    }
    return 0;
}
