//
//  ArtistGalleryDataTests.mm
//  foo_jl_biography_mac
//
//  The files of saved galleries: fixtures/gallery.plist was written by version 1.1.0
//

#import "../src/Core/ArtistGalleryData.h"

using jl::biography::ArtistGallery, jl::biography::ArtistImageType, jl::biography::BiographySource;

static int g_failures = 0;
static int g_checks = 0;

static void check(BOOL ok, NSString *what) {
    g_checks++;
    if (ok) return;
    g_failures++;
    printf("FAIL %s\n", what.UTF8String);
}

static ArtistGallery expected() {
    ArtistGallery g{.artistName = "Ørjan Sånn", .mbid = "0a1b2c3d-1111-2222-3333-444455556666"};
    g.images = {
        {.url = "https://img.example/%C3%BC%201.jpg", .thumbnailUrl = "https://img.example/%C3%BC%201.jpg/preview",
         .type = ArtistImageType::Background, .source = BiographySource::AudioDb, .originalSize = {}},
        {.url = "https://img.example/b.png", .thumbnailUrl = {}, .type = ArtistImageType::Banner, .source = BiographySource::FanartTv,
         .likes = 42, .originalSize = {}},
        {.url = "https://img.example/xl.jpg", .thumbnailUrl = "https://img.example/big.jpg", .type = ArtistImageType::Thumbnail,
         .source = BiographySource::Deezer, .originalSize = {1000, 1000}},
    };
    g.fetchedAt = jl::fromUnixSeconds(1600000000.25);
    return g;
}

/// As ArtistImageCache reads its files.
static ArtistGalleryData *decoded(NSData *data) {
    NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:nil];
    unarchiver.requiresSecureCoding = YES;
    return [unarchiver decodeObjectOfClass:[ArtistGalleryData class] forKey:NSKeyedArchiveRootObjectKey];
}

static NSData *encoded(ArtistGalleryData *gallery) {
    NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
    [archiver encodeObject:gallery forKey:NSKeyedArchiveRootObjectKey];
    return archiver.encodedData;
}

static void compare(ArtistGalleryData *data, NSString *what) {
    check(data != nil, what);
    if (!data) return;
    const ArtistGallery &got = data.core, want = expected();
    check(got.artistName == want.artistName, [what stringByAppendingString:@": name"]);
    check(got.mbid == want.mbid, [what stringByAppendingString:@": id"]);
    check(got.images.size() == want.images.size(), [what stringByAppendingString:@": number of images"]);
    for (std::size_t i = 0; i < want.images.size(); i++) check(i < got.images.size() && got.images[i] == want.images[i], [what stringByAppendingFormat:@": image %zu", i]);
    check(got.fetchedAt == want.fetchedAt, [what stringByAppendingString:@": time"]);
    check(!got.fromCache && !got.stale, [what stringByAppendingString:@": flags"]);
}

/// Archives number their objects in the order of writing, so two of the same contents read the same but for addresses in memory.
static NSString *contents(NSData *archive) {
    NSString *text = [[NSPropertyListSerialization propertyListWithData:archive options:0 format:nil error:nil] description];
    return [text stringByReplacingOccurrencesOfString:@"0x[0-9a-f]+" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
}

int main() {
    @autoreleasepool {
        NSData *old = [NSData dataWithContentsOfFile:@JL_FIXTURES "/gallery.plist"];
        ArtistGalleryData *mine = [[ArtistGalleryData alloc] initWithCore:expected()];
        compare(decoded(old), @"a file of 1.1.0");
        compare(decoded(encoded(mine)), @"a file of today");
        check(old && [contents(encoded(mine)) isEqual:contents(old)], @"both are written alike");

        check(mine.imageCount == 3 && !mine.isEmpty && [mine.artistName isEqual:@"Ørjan Sånn"], @"properties");
        check([mine.images[0].url.absoluteString isEqual:@"https://img.example/%C3%BC%201.jpg"], @"address of an image");
        check([mine.images[0].bestThumbnailURL.absoluteString isEqual:@"https://img.example/%C3%BC%201.jpg/preview"], @"address of its thumbnail");
        check([mine.images[1].bestThumbnailURL isEqual:mine.images[1].url], @"without a thumbnail, the image itself");
        check([[ArtistGalleryData alloc] initWithCore:{.artistName = "x"}].isEmpty, @"no images");

        ArtistGallery twice = expected();
        twice.images.push_back(twice.images[0]);
        check(decoded(encoded([[ArtistGalleryData alloc] initWithCore:twice])).imageCount == 3, @"an image that a file has twice is read once");

        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
