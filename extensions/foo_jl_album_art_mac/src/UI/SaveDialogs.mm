//
//  SaveDialogs.mm
//  foo_jl_album_art_mac
//

#import "SaveDialogs.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../Integration/FileTrash.h"
#import "../Integration/OnlineSearch.h"
#include "Bridge.h"
#include "MacPrompts.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/fb2k/HostArt.h"
#include "album_art/fb2k/HostCovers.h"
#include "album_art/fb2k/HostExecutor.h"
#include "fb2k/SdkServices.h"

using namespace jl::album_art;

namespace {

NSURL *FileURL(const std::string &path) { return [NSURL fileURLWithPath:jl::ns(path)]; }
std::optional<std::string> PathOf(NSURL *url) { return jl::optStr(url.path); }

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
        if (!question.ticks.empty()) alert.accessoryView = ticks;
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
        panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:jl::ns(place.name).pathExtension] ];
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

    void tell(const jl::Prompt &prompt) override {
        NSAlert *alert = jl::alertFor(prompt);
        if (_window) [alert beginSheetModalForWindow:_window completionHandler:nil];
        else [alert runModal];
    }

private:
    NSWindow *const _window;
};

struct MacWriteHost final : WriteHost {
    bool hasTrash(const std::string &folder) override { return AlbumArtHasTrash(folder); }
    jl::Result<std::string> moveToTrash(const std::string &file) override { return AlbumArtMoveToTrash(file); }
    bool writable(const std::string &file) override { return [NSFileManager.defaultManager isWritableFileAtPath:jl::ns(file)]; }
    bool tagsTakePictures(const std::string &location) override { return jl::album_art::tagsTakePictures(location); }
    EmbedReport embed(const std::string &location, RemoteType type, jl::ByteView picture, WriteGate::Turn &turn) override { return embedArtwork(location, type, picture, turn); }
};

}  // namespace

std::shared_ptr<WriteHost> AlbumArtWriteHost(void) { return std::make_shared<MacWriteHost>(); }

std::shared_ptr<jl::SettingsStore> AlbumArtSettings(void) {
    const std::shared_ptr<jl::SettingsStore> store = jl::fb2kx::makeSettingsStore();
    importSaveChoice(*store, [] {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        OldSaveChoice old{.options = [defaults integerForKey:@(OldSaveChoice::kOptionsKey)]};
        if ([defaults objectForKey:@(OldSaveChoice::kAskKey)]) old.asks = [defaults boolForKey:@(OldSaveChoice::kAskKey)];
        return old;
    });
    return store;
}

void AlbumArtSave(std::vector<ChosenPicture> pictures, const TrackInfo &track, std::uint64_t search, std::shared_ptr<SavePanel> panel, NSWindow *window) {
    const std::shared_ptr<jl::Files> files = jl::decomposing(jl::makeFiles());
    savePictures(std::move(pictures), track, search, {
        .panel = std::move(panel),
        .host = std::make_shared<MacSaveHost>(window),
        .writer = AlbumArtWriteHost(),
        .art = makeArtHost(files),
        .files = files,
        .covers = coverLog(),
        .codec = jl::makeImageCodec(),
        .settings = AlbumArtSettings(),
        .executor = {std::shared_ptr<void>(), &hostExecutor()},     // never destroyed
        .clock = jl::makeClock(),
        .log = AlbumArtLog(),
        .gate = artWrites(),
    });
}
