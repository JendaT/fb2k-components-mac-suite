//
//  ArtPlatform.mm
//  foo_simplaylist_mac
//
//  See ArtPlatform.h.
//

#import "ArtPlatform.h"

#import "ArtImage.h"
#import "Bridge.h"
#include "simplaylist/ArtImageRules.h"

namespace simplaylist::art {

namespace {

struct Picture final : ArtPicture {
    NSImage *const image;
    explicit Picture(NSImage *i) : image(i) {}

    size_t bytes() const override {
        NSInteger widest = 0;
        NSInteger tallest = 0;
        for (NSImageRep *rep in image.representations) {
            widest = MAX(widest, rep.pixelsWide);
            tallest = MAX(tallest, rep.pixelsHigh);
        }
        if (widest == 0 || tallest == 0) {
            // Vector or size-only representation: fall back to the logical size.
            widest = (NSInteger)MAX(image.size.width, 1.0);
            tallest = (NSInteger)MAX(image.size.height, 1.0);
        }
        return artImageBytes((size_t)widest, (size_t)tallest);
    }
};

ArtPicturePtr picture(NSImage *image) {
    return image ? std::make_shared<const Picture>(image) : nullptr;
}

struct Pictures final : ArtPictures {
    ArtPicturePtr open(const jl::SharedBytes &file, bool &tooLarge) override { return picture(artFromBytes(jl::data(file), &tooLarge)); }
    ArtPicturePtr forStore(const ArtPicture &source) override {
        return picture(artForStore(static_cast<const Picture &>(source).image));
    }
    std::optional<Encoded> encode(const ArtPicture &sized) override {
        ArtKind kind = ArtKind::NoArt;
        NSData *encoded = artEncode(static_cast<const Picture &>(sized).image, &kind);
        if (!encoded) return std::nullopt;
        return Encoded{std::make_shared<const jl::Bytes>(jl::bytes(encoded)), kind};
    }
    ArtPicturePtr decode(const jl::SharedBytes &stored, int pixels) override {
        return picture(artDecode(jl::data(stored), pixels));
    }
};

struct Folders final : ArtFolders {
    std::optional<std::string> resolve(const std::string &folder) override {
        // nil on invalid UTF-8, and that expands a ~.
        NSString *there = [[NSString stringWithUTF8String:folder.c_str()] stringByResolvingSymlinksInPath];
        BOOL isDirectory = NO;
        if (there.length == 0 || ![[NSFileManager defaultManager] fileExistsAtPath:there isDirectory:&isDirectory] || !isDirectory) {
            return std::nullopt;
        }
        return std::string(there.UTF8String);
    }
    std::optional<File> file(const std::string &folder, const std::string &name) override {
        // nil on invalid UTF-8 in a tag
        NSString *tag = [NSString stringWithUTF8String:name.c_str()];
        if (!tag) return std::nullopt;
        NSString *path = [@(folder.c_str()) stringByAppendingPathComponent:tag];
        return File{path.fileSystemRepresentation, path.UTF8String};
    }
};

}  // namespace

std::shared_ptr<ArtPictures> makeArtPictures() { return std::make_shared<Pictures>(); }
std::shared_ptr<ArtFolders> makeArtFolders() { return std::make_shared<Folders>(); }

NSImage *imageOf(const ArtPicturePtr &picture) {
    return picture ? static_cast<const Picture &>(*picture).image : nil;
}

}  // namespace simplaylist::art
