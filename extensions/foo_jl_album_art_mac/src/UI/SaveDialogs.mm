//
//  SaveDialogs.mm
//  foo_jl_album_art_mac
//

#import "SaveDialogs.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "Bridge.h"
#include "MacPrompts.h"
#include "album_art/fb2k/ArtworkEmbed.h"

using namespace jl::album_art;

namespace {

NSURL *FileURL(const std::string &path) { return [NSURL fileURLWithPath:jl::ns(path)]; }
std::optional<std::string> PathOf(NSURL *url) { return jl::optStr(url.path); }

// Its first bitmap as it is, or else drawn once
NSBitmapImageRep *BitmapOf(NSImage *image) {
    for (NSImageRep *rep in image.representations) {
        if ([rep isKindOfClass:[NSBitmapImageRep class]]) return (NSBitmapImageRep *)rep;
    }
    const NSSize size = image.size;
    if (size.width <= 0 || size.height <= 0) return nil;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                    pixelsWide:(NSInteger)size.width
                                                                    pixelsHigh:(NSInteger)size.height
                                                                 bitsPerSample:8
                                                               samplesPerPixel:4
                                                                      hasAlpha:YES
                                                                      isPlanar:NO
                                                                colorSpaceName:NSCalibratedRGBColorSpace
                                                                   bytesPerRow:0
                                                                  bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
    [image drawInRect:NSMakeRect(0, 0, size.width, size.height)
             fromRect:NSZeroRect
            operation:NSCompositingOperationCopy
             fraction:1.0];
    [NSGraphicsContext restoreGraphicsState];
    return rep;
}

NSView *TicksView(const std::vector<SaveQuestion::Tick> &ticks) {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, SaveQuestion::kTicksSize.w, SaveQuestion::kTicksSize.h)];
    for (const auto &tick : ticks) {
        NSButton *button = [NSButton checkboxWithTitle:jl::ns(tick.title) target:nil action:nil];
        button.frame = NSMakeRect(tick.box.x, SaveQuestion::kTicksSize.h - tick.box.bottom(), tick.box.w, tick.box.h);
        button.state = tick.on ? NSControlStateValueOn : NSControlStateValueOff;
        button.enabled = tick.enabled;
        button.tag = (NSInteger)tick.option;
        [view addSubview:button];
    }
    return view;
}

class MacSaveHost final : public SaveHost {
public:
    explicit MacSaveHost(NSWindow *window) : _window(window) {}

    void ask(SaveQuestion question, std::function<void(std::optional<std::uint64_t>)> answered) override {
        NSAlert *alert = jl::alertFor(question.prompt);
        NSView *ticks = TicksView(question.ticks);
        alert.accessoryView = ticks;
        const auto ended = [ticks, prompt = question.prompt, answered = std::move(answered)](NSModalResponse response) {
            if (jl::answerOf(prompt, response) != 0) {
                answered(std::nullopt);
                return;
            }
            std::uint64_t options = 0;
            for (NSButton *button in ticks.subviews) if (button.state == NSControlStateValueOn) options |= (std::uint64_t)button.tag;
            answered(options);
        };
        if (_window) [alert beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) { ended(response); }];
        else ended([alert runModal]);
    }

    void askFile(SavePlace place, bool onWindow, std::function<void(std::optional<std::string>)> answered) override {
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.title = jl::ns(place.title);
        panel.nameFieldStringValue = jl::ns(place.name);
        panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"jpg"] ];
        if (place.folder) panel.directoryURL = FileURL(*place.folder);
        const auto ended = [panel, answered = std::move(answered)](NSModalResponse response) {
            answered(response == NSModalResponseOK ? PathOf(panel.URL) : std::nullopt);
        };
        if (onWindow && _window) [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse response) { ended(response); }];
        else ended([panel runModal]);
    }

    std::optional<std::string> askFolder(SavePlace place) override {
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.title = jl::ns(place.title);
        panel.canChooseFiles = NO;
        panel.canChooseDirectories = YES;
        panel.canCreateDirectories = YES;
        if (place.folder) panel.directoryURL = FileURL(*place.folder);
        return [panel runModal] == NSModalResponseOK ? PathOf(panel.URL) : std::nullopt;
    }

    int askAndWait(const jl::Prompt &prompt) override { return jl::answerOf(prompt, [jl::alertFor(prompt) runModal]); }

    bool exists(const std::string &file) override { return [NSFileManager.defaultManager fileExistsAtPath:jl::ns(file)]; }
    bool writable(const std::string &file) override { return [NSFileManager.defaultManager isWritableFileAtPath:jl::ns(file)]; }

    jl::Bytes jpeg(const AnyPicture &picture, double quality) override {
        NSBitmapImageRep *rep = BitmapOf((__bridge NSImage *)picture.get());
        return jl::bytes([rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor : @(quality)}]);
    }

    std::optional<std::string> write(const std::string &file, jl::ByteView data) override {
        NSError *error = nil;
        NSData *whole = [NSData dataWithBytesNoCopy:(void *)data.data() length:data.size() freeWhenDone:NO];
        if ([whole writeToURL:FileURL(file) options:NSDataWritingAtomic error:&error]) return std::nullopt;
        return jl::str(error.localizedDescription);
    }

    // The path as NSURL writes it, which decomposes the characters
    EmbedReport embed(const std::string &file, RemoteType type, jl::ByteView jpeg) override {
        return embedArtwork(PathOf(FileURL(file)).value_or(""), type, jpeg);
    }

private:
    NSWindow *const _window;
};

struct StoredChoice final : SaveChoice {
    bool asks() override { return ![defaults() objectForKey:@(kAskKey)] || [defaults() boolForKey:@(kAskKey)]; }
    std::uint64_t options() override { return (std::uint64_t)[defaults() integerForKey:@(kOptionsKey)]; }
    void remember(std::uint64_t options) override {
        [defaults() setInteger:(NSInteger)options forKey:@(kOptionsKey)];
        [defaults() setBool:NO forKey:@(kAskKey)];
    }
    void reset() override {
        [defaults() setBool:YES forKey:@(kAskKey)];
        [defaults() removeObjectForKey:@(kOptionsKey)];
    }
    static NSUserDefaults *defaults() { return NSUserDefaults.standardUserDefaults; }
};

}  // namespace

std::shared_ptr<SaveHost> AlbumArtSaveHost(NSWindow *window) { return std::make_shared<MacSaveHost>(window); }
std::shared_ptr<SaveChoice> AlbumArtSaveChoice(void) { return std::make_shared<StoredChoice>(); }
