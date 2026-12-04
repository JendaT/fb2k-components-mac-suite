//
//  BCAlbumArt.mm
//  Album art for bandcamp:// paths. Covers are cached on disk in
//  ~/Library/Caches/foo_jl_bandcamp/covers/, one file per cover id (its digits only).
//  A cover that could not be loaded is never saved as missing.
//

#include "../fb2k_sdk.h"
#include "BCInputGUID.h"
#include <atomic>
#import "../API/BCClient.h"
#import "../Core/LinkCore.h"
#include "../Core/WishlistCore.h"
#import "../Services/BCCatalogue.h"
#import "../Services/BCWishlist.h"

namespace bandcamp {

static const uint64_t kMaxCoverBytes = 32 * 1024 * 1024;

// "a123" -> "123". Empty when there are no digits (or too many to be an id).
static NSString *CoverDigits(NSString *coverArt) {
    NSMutableString *digits = [NSMutableString string];
    for (NSUInteger i = 0; i < coverArt.length; i++) {
        unichar c = [coverArt characterAtIndex:i];
        if (c >= '0' && c <= '9') [digits appendFormat:@"%C", c];
    }
    return digits.length > 0 && digits.length <= 20 ? digits : @"";
}

static NSString *CoverDirectory() {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [[[base URLByAppendingPathComponent:@"foo_jl_bandcamp" isDirectory:YES]
             URLByAppendingPathComponent:@"covers" isDirectory:YES] path];
}

static BOOL LooksLikeImage(NSData *d) {
    if (d.length < 8) return NO;
    const uint8_t *b = (const uint8_t *)d.bytes;
    return (b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) || (b[0] == 0x89 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G');
}

// Covers being downloaded, so the songs of one album share one download.
static NSCondition *Busy() { static NSCondition *c = [NSCondition new]; return c; }
static NSMutableSet<NSString *> *BusySet() { static NSMutableSet *s = [NSMutableSet set]; return s; }

// nil when the cover could not be loaded. Throws exception_aborted when aborted. `digits` is the file name and
// the key of the download; a wishlist cover (`coverArt` is its art id) uses "w<digits>" so it can never be
// mistaken for a purchase's cover, and is fetched from the public image address without any login call.
static NSData *LoadCover(NSString *coverArt, NSString *digits, BOOL wishlist, abort_callback &abort) {
    NSString *file = [CoverDirectory() stringByAppendingPathComponent:digits];
    abort_callback *a = &abort;
    BOOL (^cancelled)(void) = ^BOOL { return a->is_aborting(); };

    NSCondition *busy = Busy();
    [busy lock];
    while ([BusySet() containsObject:digits]) {
        [busy waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        if (abort.is_aborting()) { [busy unlock]; throw exception_aborted(); }
    }
    NSData *cached = [NSData dataWithContentsOfFile:file];
    if (LooksLikeImage(cached)) { [busy unlock]; return cached; }
    [BusySet() addObject:digits];
    [busy unlock];

    NSData *image = nil;
    NSString *url = nil;
    const char *problem = "Bandcamp gave no image link";
    BOOL haveLink = NO;
    if (wishlist) {
        const std::string link = bcwish::coverUrl(coverArt.UTF8String ?: "");
        if (!link.empty()) { url = [NSString stringWithUTF8String:link.c_str()]; haveLink = YES; }
    } else {
        haveLink = [BCClient.shared resolveRedirect:@"getCoverArt" songOrCoverId:coverArt url:&url isCancelled:cancelled] == BCResultOK;
    }
    if (haveLink) {
        NSData *bytes = nil;
        uint64_t total = 0;
        NSInteger status = 0;
        problem = "the image could not be downloaded";
        if ([BCClient.shared fetchURL:url first:0 last:kMaxCoverBytes - 1 data:&bytes totalSize:&total
                           httpStatus:&status isCancelled:cancelled] == BCResultOK && LooksLikeImage(bytes) &&
            !(total > bytes.length))   // a cover that is still incomplete is never saved
            image = bytes;
    }
    if (image) {
        [NSFileManager.defaultManager createDirectoryAtPath:CoverDirectory() withIntermediateDirectories:YES
                                                 attributes:nil error:nil];
        [image writeToFile:file atomically:YES];
    }
    [busy lock];
    [BusySet() removeObject:digits];
    [busy broadcast];
    [busy unlock];
    if (!image && abort.is_aborting()) throw exception_aborted();
    static std::atomic_flag reported = ATOMIC_FLAG_INIT;
    if (!image && !reported.test_and_set())   // once per session: offline, every cover fails
        console::print((std::string("Bandcamp: a cover is missing: ") + problem).c_str());
    return image;
}

class BCAlbumArtInstance : public album_art_extractor_instance {
public:
    BCAlbumArtInstance(const char *path, abort_callback &abort) {
        @autoreleasepool {
            NSString *p = [NSString stringWithUTF8String:path];
            BCSong *song = [BCCatalogue.shared songForPath:p];
            const BOOL wishlist = song == nil;   // not a purchase: a wishlist song, its cover is an art id
            if (!song) song = [BCWishlist.shared songForPath:p];
            NSString *digits = song ? CoverDigits(song.coverArt) : @"";
            if (digits.length == 0) throw exception_album_art_not_found();
            NSString *coverArt = wishlist ? digits : song.coverArt;
            NSData *image = LoadCover(coverArt, wishlist ? [@"w" stringByAppendingString:digits] : digits, wishlist, abort);
            if (image.length == 0) throw exception_album_art_not_found();
            m_cover = album_art_data_impl::g_create(image.bytes, (t_size)image.length);
        }
    }

    album_art_data_ptr query(const GUID &what, abort_callback &abort) override {
        abort.check();
        if (what != album_art_ids::cover_front) throw exception_album_art_not_found();
        return m_cover;
    }

private:
    album_art_data_ptr m_cover;
};

class BCAlbumArtExtractor : public album_art_extractor_v2 {
public:
    bool is_our_path(const char *path, const char *) override {
        return path && !bclink::songIdFromPath(path).empty();
    }
    album_art_extractor_instance_ptr open(file_ptr, const char *path, abort_callback &abort) override {
        return new service_impl_t<BCAlbumArtInstance>(path, abort);
    }
    GUID get_guid() override { return g_inputGUID; }
};

namespace {
FB2K_SERVICE_FACTORY(BCAlbumArtExtractor);
}

}  // namespace bandcamp
