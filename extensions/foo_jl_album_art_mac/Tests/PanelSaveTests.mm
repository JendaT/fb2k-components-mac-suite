//
//  PanelSaveTests.mm
//  foo_jl_album_art_mac
//
//  From a click on a small picture to the files: the lightbox, the questions,
//  what is written beside the track and into its tags, and what the panel says
//  after it. Controller, lightbox and save are the real ones, and so are the
//  files. The whole must be Reference/save.txt, which was recorded from the
//  classes as they were before their logic moved to core. What has been fixed
//  since was changed in it by hand; it is never recorded again.
//

#pragma clang diagnostic ignored "-Wnullability-completeness"

#define PANEL_WITH_ITS_SAVE
#include "DialogFakes.h"
#include "Downloads.h"
#include "album_art/fb2k/ArtworkEmbed.h"
#include "common/Path.h"
#include "../src/UI/AlbumArtRowView.mm"
#include "../src/UI/ArtworkLightboxController.mm"
#include "../src/UI/SaveDialogs.mm"

#pragma clang diagnostic ignored "-Wnonnull"

using namespace fakes;
using dialogs::answers;
using dialogs::places;
using jl::album_art::EmbedOutcome;
using jl::album_art::EmbedReport;
using jl::album_art::RemoteArtwork;
using jl::album_art::RemoteType;

namespace {

NSString *homePath;
std::deque<EmbedReport> embedAnswers;                              // none left: it works
const char *const kManual = "foo_jl_album_art.save.manual";
bool trash = true;
jl::Bytes embedded;                                                // the last one

// What a service sends. It is told by its width.
jl::SharedBytes jpegOf(int width) {
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:jl::data(picture(width))];
    return std::make_shared<const jl::Bytes>(jl::bytes([rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor : @0.8}]));
}
// It must be just what was downloaded.
std::string written(NSData *file) {
    const int width = (int)[NSBitmapImageRep imageRepWithData:file].pixelsWide;
    return std::to_string(width) + ([file isEqual:jl::data(jpegOf(width))] ? "" : ", but with other bytes");
}

NSString *at(NSString *name) { return [homePath stringByAppendingPathComponent:name]; }
void makeFolder(NSString *name) { [NSFileManager.defaultManager createDirectoryAtPath:at(name) withIntermediateDirectories:YES attributes:nil error:nil]; }
void makeFile(NSString *name) { [[@"x" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:at(name) atomically:NO]; }
void setWritable(NSString *name, bool on) { [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions : on ? @0755 : @0555} ofItemAtPath:at(name) error:nil]; }

// The files that weren't there at the last look, or are others.
void writeFiles() {
    static NSMutableDictionary<NSString *, NSData *> *const known = [NSMutableDictionary dictionary];
    for (NSString *name in [[NSFileManager.defaultManager subpathsAtPath:homePath] sortedArrayUsingSelector:@selector(compare:)]) {
        NSData *data = [NSData dataWithContentsOfFile:at(name)];
        if (![name hasSuffix:@".jpg"] || !data || [known[name] isEqual:data]) continue;
        known[name] = data;
        note("file " + jl::str(name) + ": " + (data.length == 1 ? "x" : written(data)));
    }
}

const std::map<std::string, RemoteArtwork> kPictures = [] {
    std::map<std::string, RemoteArtwork> all;
    const auto add = [&](const std::string &name, RemoteType type, const std::string &source, jl::Size size, std::vector<std::string> variants = {}) {
        all[name] = {.sourceId = "s", .sourceName = source, .thumbnailUrl = "https://a.example/small/" + name, .fullUrl = "https://a.example/full/" + name,
                     .resolution = size, .type = type, .imageHash = {}, .variants = std::move(variants)};
    };
    add("front", RemoteType::Front, "Service A", {1200, 1200});
    add("front2", RemoteType::Front, "Service B", {600, 599.5}, {"Vinyl", "Limited Edition"});
    add("back", RemoteType::Back, "Service A", {});
    add("disc", RemoteType::Disc, "Service A", {500, 500});
    add("icon", RemoteType::Icon, "Service A", {32, 32});
    add("booklet", RemoteType::Booklet, "Service A", {0, 700});
    add("other", RemoteType::Other, "Service B", {1, 1});
    add("small only", RemoteType::Artist, "Service A", {});
    all["small only"].fullUrl = std::nullopt;
    all["small only"].thumbnailUrl = "https://a.example/small/only";
    add("full only", RemoteType::Artist, "Service A", {});
    all["full only"].thumbnailUrl = std::nullopt;
    all["full only"].fullUrl = "https://a.example/full/full%20only";   // as the services' links come: encoded
    add("no link", RemoteType::Artist, "Service A", {});
    all["no link"].thumbnailUrl = all["no link"].fullUrl = std::nullopt;
    return all;
}();

class Panel {
public:
    explicit Panel(NSString *file = @"Album/song.mp3", NSDictionary *parameters = nil) {
        playing = track("A");
        playing->path = file ? "file://" + jl::str(at(file)) : "http://radio.example/x";
        window = StoryMakeWindow(NSMakeSize(300, 300));
        controller = [[AlbumArtController alloc] initWithParameters:parameters];
        [window.contentView addSubview:controller.view];
        settle();
        endFetches();
    }
    ~Panel() {
        [controller.view removeFromSuperview];
        endFetches();
        playing.release();
    }

    void find(const std::vector<std::string> &names) const {
        std::string line = "found:";
        std::vector<RemoteArtwork> found;
        for (const std::string &name : names) {
            line += " " + name;
            found.push_back(kPictures.at(name));
        }
        act(line);
        if (searched != playing) {                                 // the story leaves the start of the search out
            const size_t before = fakes::story.size();
            [controller fetchMissingArtwork];
            fakes::story.resize(before);
            searched = playing;
        }
        search.found(found);
        downloads::answerThumbnails(10);
    }
    void open(NSInteger thumbnail) const {
        act("a click on small picture " + std::to_string(thumbnail));
        [(id<AlbumArtViewDelegate>)controller albumArtView:(id)NSNull.null didSelectThumbnailAtIndex:thumbnail];
        downloads::write();
        static StoryParent *const behind = [[StoryParent alloc] init];
        lightbox().nextResponder = behind;
        if (lightbox()) writeLightbox();
    }
    ArtworkLightboxController *lightbox() const { return [controller valueForKey:@"lightboxController"]; }

    void click(NSString *control) const {
        act("a click: " + jl::str(control));
        NSButton *button = [lightbox() valueForKey:control];
        if (!button.enabled) printf("FAIL [%s] it is off\n", fakes::story.back().c_str()), exit(1);
        if (button == (id)[lightbox() valueForKey:@"selectCheckbox"]) button.state = button.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        [NSApp sendAction:button.action to:button.target from:button];
        after();
    }
    void filter(NSUInteger index) const {
        act("filter " + std::to_string(index));
        NSButton *button = filters()[index];
        [NSApp sendAction:button.action to:button.target from:button];
        after();
        writeFilters();
    }
    void key(unichar c) const {
        act("key " + std::to_string(c));
        StoryEvent *event = [[StoryEvent alloc] init];
        event.storyType = NSEventTypeKeyDown;
        event.storyCharacters = [NSString stringWithCharacters:&c length:c ? 1 : 0];
        ::story::lines.clear();
        [lightbox() keyDown:event];
        for (const std::string &line : ::story::lines) fakes::story.push_back(line);   // passed on
        after();
    }
    void arrives(int width, int status = 200) const {
        act(width ? "picture " + std::to_string(width) + " arrives" : "rubbish arrives");
        downloads::answer(width ? jpegOf(width) : rubbish(), status);
        if (lightbox()) writeLightbox();
    }
    void fails() const {
        act("the download fails");
        downloads::answer(nullptr);
        if (lightbox()) writeLightbox();
    }
    void save() const { click(@"confirmButton"); }

    // Downloads, files and the panel's own fetches after something has happened.
    void after() const {
        downloads::write();
        if (lightbox()) writeLightbox();
        writeFiles();
        endFetches();
    }
    static void endFetches() {
        while (!inside.empty()) end();
    }

    void writeFilters() const {
        std::string line = "filters:";
        for (NSButton *b in filters()) line += std::string(b.state == NSControlStateValueOn ? " <" : " [") + jl::str(b.title) + (b.state == NSControlStateValueOn ? ">" : "]");
        note(line);
    }
    void writeLightbox() const {
        ArtworkLightboxController *box = lightbox();
        const auto button = [&](NSString *name) { return (NSButton *)[box valueForKey:name]; };
        const auto label = [&](NSString *name) { return (NSTextField *)[box valueForKey:name]; };
        NSButton *tick = button(@"selectCheckbox"), *confirm = button(@"confirmButton");
        std::string line = "lightbox: picture " + fakes::shown([(NSImageView *)[box valueForKey:@"imageView"] image]);
        if (![(NSView *)[box valueForKey:@"loadingSpinner"] isHidden]) line += ", loading";
        if (!label(@"errorLabel").hidden) line += ", error '" + jl::str(label(@"errorLabel").stringValue) + "'";
        if (!button(@"retryButton").hidden) line += " [Retry]";
        line += ", '" + jl::str(label(@"infoLabel").stringValue) + "'";
        if (!button(@"prevButton").enabled || !button(@"nextButton").enabled) line += ", no arrows";
        line += std::string(tick.state == NSControlStateValueOn ? ", [x]" : ", [ ]") + (tick.enabled ? "" : " (off)");
        line += ", [" + jl::str(confirm.title) + "]" + (confirm.enabled ? "" : " (off)");
        note(line);
    }
    NSArray<NSButton *> *filters() const { return [(NSStackView *)[lightbox() valueForKey:@"typeFilterStack"] arrangedSubviews]; }

    AlbumArtController *controller;
    StoryWindow *window;
    mutable metadb_handle_ptr searched;                            // for this track
};

void reset(const char *name) {
    section(name);
    [dialogs::defaults.kept removeAllObjects];
    fakes::settings->erase(kManual);
    if (!answers.empty() || !places.empty() || !embedAnswers.empty()) printf("FAIL an answer that nobody wanted before [%s]\n", name), exit(1);
    [NSFileManager.defaultManager removeItemAtPath:homePath error:nil];
    makeFolder(@"Album");
    makeFolder(@"Elsewhere");
    makeFolder(@"Other album");
    for (NSString *file in @[ @"Album/song.mp3", @"Album/song.wav", @"Other album/song.mp3" ]) makeFile(file);
}
void remember(int where) { fakes::settings->setInt(kManual, where); }
void writeChoice() { note("kept: " + std::to_string(fakes::settings->getInt(kManual, -1))); }

#pragma mark - The lightbox

void testBrowsing() {
    reset("browsing");
    Panel p;
    p.find({"front", "front2", "back", "booklet", "icon", "other"});
    p.open(1);
    p.writeFilters();
    p.arrives(41);
    act("where things are");
    ArtworkLightboxController *box = p.lightbox();
    [box.view layoutSubtreeIfNeeded];
    for (NSString *name in @[ @"imageView", @"prevButton", @"nextButton", @"infoLabel" ]) {
        const NSRect f = [box.view convertRect:[(NSView *)[box valueForKey:name] alignmentRectForFrame:[(NSView *)[box valueForKey:name] bounds]] fromView:[box valueForKey:name]];
        note(jl::str(name) + ": x " + std::to_string((int)f.origin.x) + ", width " + std::to_string((int)f.size.width));
    }
    for (NSString *name in @[ @"cancelButton", @"confirmButton", @"retryButton", @"selectCheckbox" ]) {
        NSButton *b = [box valueForKey:name];
        note(jl::str(name) + ": " + jl::str(b.title) + (b.keyEquivalent.length ? ", key " + std::to_string([b.keyEquivalent characterAtIndex:0]) : ""));
    }
    p.click(@"prevButton");
    p.arrives(42);
    act("one that is known, the last, and on to the first");
    p.key(NSLeftArrowFunctionKey);
    p.arrives(43, 404);
    p.arrives(43);                                                 // the small one, which isn't kept
    p.key(NSRightArrowFunctionKey);
    p.key(NSRightArrowFunctionKey);
    p.click(@"nextButton");
    p.arrives(44);

    p.key('2');
    p.key('3');
    p.key('1');
    p.filter(3);
    p.arrives(45);
    p.key('5');
    p.key('6');
    p.key('9');
    p.key('0');
    p.key('a');
    p.key(NSUpArrowFunctionKey);
    p.key(0);
    p.filter(0);
    p.click(@"cancelButton");
    p.open(0);
    p.click(@"cancelButton");
}

void testTicks() {
    reset("ticks");
    Panel p;
    p.find({"front", "front2", "back"});
    p.open(0);
    act("space while there is nothing to tick");
    p.key(' ');
    p.arrives(41);
    p.key(' ');
    p.key(' ');
    act("another front takes the first one's place");
    p.click(@"nextButton");
    p.arrives(42);
    p.click(@"selectCheckbox");
    p.click(@"prevButton");
    p.click(@"selectCheckbox");
    p.click(@"selectCheckbox");
    p.click(@"cancelButton");

    reset("a tick while it loads");
    p.open(0);
    p.arrives(41);
    p.click(@"nextButton");
    p.key(NSRightArrowFunctionKey);
    p.key(' ');
    p.arrives(43);
    p.click(@"selectCheckbox");
    p.click(@"selectCheckbox");
    p.key(NSLeftArrowFunctionKey);
    p.key(NSRightArrowFunctionKey);
    p.click(@"cancelButton");
    p.open(0);
    p.arrives(41);
    p.key(NSLeftArrowFunctionKey);
    p.key(' ');
    answers.push_back({});
    p.save();

    reset("the first one never came");
    p.find({"front", "front2", "back"});
    p.open(0);
    p.click(@"prevButton");
    p.arrives(43);
    p.click(@"selectCheckbox");
    answers.push_back({.button = 1});
    p.save();
    reset("nothing came");
    p.open(0);
    p.click(@"nextButton");
    p.arrives(42);
    answers.push_back({.button = 1});
    p.save();
}

void testNoFullLink() {
    reset("only the small link");
    Panel p;
    p.find({"small only", "back"});
    p.open(0);
    p.arrives(41);
    p.click(@"selectCheckbox");
    p.click(@"selectCheckbox");
    p.click(@"nextButton");
    p.arrives(42);
    p.click(@"prevButton");
    answers.push_back({.button = 1});
    p.save();
}

void testLoading() {
    reset("loading");
    Panel p;
    p.find({"front", "small only", "full only"});
    p.open(0);
    p.fails();
    p.fails();
    p.click(@"retryButton");
    p.arrives(0);
    p.arrives(0);
    p.click(@"retryButton");
    p.fails();
    p.arrives(51);
    p.click(@"nextButton");
    p.fails();
    p.click(@"retryButton");
    p.arrives(52);
    p.click(@"nextButton");
    p.fails();
    act("quick steps");
    p.click(@"nextButton");
    p.click(@"nextButton");
    p.click(@"nextButton");
    p.click(@"nextButton");
    p.click(@"nextButton");
    p.click(@"retryButton");
    p.click(@"cancelButton");
    act("without a link");
    p.find({"front", "no link"});
    p.open(0);
    p.arrives(53);
    p.click(@"nextButton");
    p.click(@"retryButton");
    p.click(@"prevButton");
    p.click(@"cancelButton");
    act("and again, in the first picture");
    p.find({"front"});
    p.open(0);
    p.click(@"cancelButton");
}

void testClosing() {
    reset("closing");
    Panel p;
    p.find({"front"});
    __weak ArtworkLightboxController *weak;
    @autoreleasepool {
        p.open(0);
        act("its window is closed");
        weak = p.lightbox();
        [(NSWindow *)[p.lightbox() valueForKey:@"lightboxWindow"] close];
        p.after();
    }
    note(weak ? "it is still there" : "it is gone");

    act("the panel is in no window");
    [p.controller.view removeFromSuperview];
    p.open(0);
    p.click(@"cancelButton");
    p.open(0);
    p.arrives(41);
    answers.push_back({});
    p.save();
    p.find({"front"});
    p.open(0);
    act("its window is closed");
    [(NSWindow *)[p.lightbox() valueForKey:@"lightboxWindow"] close];
    p.after();
}

#pragma mark - One picture

void saveOne(const Panel &p, const char *name = "back", int width = 60) {
    p.find({name});
    p.open(0);
    p.arrives(width);
    p.save();
}

void testOne() {
    reset("one picture");
    {
        Panel p;
        answers.push_back({});
        saveOne(p);
        p.open(0);                                                 // the results are gone
        answers.push_back({.button = 1});
        saveOne(p);
        p.open(0);                                                 // and here they aren't
        p.click(@"cancelButton");
        answers.push_back({.clicks = {"Embed in audio file"}});
        saveOne(p, "front", 61);
        answers.push_back({.clicks = {"Embed in audio file", "Save to album folder"}});
        saveOne(p, "booklet", 62);
        answers.push_back({.clicks = {"Save to album folder"}});
        saveOne(p);
        writeChoice();
    }
    reset("in the classic view");
    {
        Panel p(@"Album/song.mp3", @{@"view" : @"classic"});
        answers.push_back({});
        saveOne(p);
    }
    reset("a format without pictures");
    {
        Panel p(@"Album/song.wav");
        answers.push_back({});
        saveOne(p);
    }
    reset("a file that can't be written");
    {
        setWritable(@"Album/song.mp3", false);
        Panel p;
        answers.push_back({.button = 1});
        saveOne(p);
    }
    // The tags' editor gets what foobar2000 says, byte for byte.
    reset("a folder with an accent");
    {
        makeFolder(@"Caf\u00E9 100% #1");
        makeFile(@"Caf\u00E9 100% #1/song.mp3");
        Panel p(@"Caf\u00E9 100% #1/song.mp3");
        answers.push_back({.clicks = {"Embed in audio file"}});
        saveOne(p);
        note([[NSFileManager defaultManager] fileExistsAtPath:at(@"Caf\u00E9 100% #1/back.jpg")] ? "it is there" : "it isn't there");
    }
    reset("no file");
    {
        Panel p(nil);
        answers.push_back({});
        places.push_back(at(@"Elsewhere/mine.jpg"));
        saveOne(p);
        answers.push_back({.button = 1});
        saveOne(p);
    }
}

void testRemembered() {
    reset("the remembered choice");
    Panel p;
    answers.push_back({.clicks = {"Remember my choice"}});
    saveOne(p);
    writeChoice();
    saveOne(p, "disc", 61);
    act("a folder that can't be written: the file panel is on no window");
    setWritable(@"Album", false);
    places.push_back(nil);
    saveOne(p, "icon", 62);
    setWritable(@"Album", true);
    act("both");
    remember(3);
    saveOne(p, "icon", 62);
    act("something else");
    remember(8);
    answers.push_back({.button = 1});
    saveOne(p, "icon", 62);
    act("reset");
    storeSaveManual(*AlbumArtSettings(), SaveManual::Ask);          // as the preferences do
    writeChoice();

    // Not to ask is remembered only with something to do instead.
    reset("nothing remembered");
    answers.push_back({.clicks = {"Remember my choice", "Save to album folder"}});
    saveOne(p);
    writeChoice();
    answers.push_back({.button = 1});
    saveOne(p);
    p.find({"front", "back"});
    p.open(0);
    p.arrives(71);
    p.click(@"nextButton");
    p.arrives(72);
    p.click(@"selectCheckbox");
    answers.push_back({});
    answers.push_back({});
    p.save();
}

void testFailures() {
    reset("failures");
    Panel p;
    setWritable(@"Album", false);
    answers.push_back({});
    places.push_back(at(@"Elsewhere/mine.jpg"));
    saveOne(p);
    answers.push_back({});
    places.push_back(nil);
    saveOne(p);
    answers.push_back({});
    places.push_back(at(@"Album/mine.jpg"));
    answers.push_back({});                                         // it is told
    saveOne(p);
    act("with the tags");
    answers.push_back({.clicks = {"Embed in audio file"}});
    places.push_back(at(@"Elsewhere/mine.jpg"));
    saveOne(p, "back", 63);
    answers.push_back({.clicks = {"Embed in audio file"}});
    places.push_back(nil);
    saveOne(p);
    setWritable(@"Album", true);
    act("the tags fail");
    for (const EmbedReport &report : {EmbedReport{EmbedOutcome::FileNotWritable, "Reason 1"}, {EmbedOutcome::FormatNotSupported, "Reason 2"}, {EmbedOutcome::SdkError, "Reason 4"}}) {
        embedAnswers.push_back(report);
        answers.push_back({.clicks = {"Embed in audio file"}});
        answers.push_back({});
        saveOne(p, "back", 64);
    }
}

void testTracks() {
    // The picture goes to the album that was searched for.
    reset("another track");
    {
        Panel p;
        p.find({"back"});
        p.open(0);
        act("another track plays");
        playing = track("B");
        playing->path = "file://" + jl::str(at(@"Other album/song.mp3"));
        for (const auto &weak : std::vector(panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
        settle();
        Panel::endFetches();
        p.arrives(60);
        answers.push_back({});
        p.save();
    }
    reset("no track");
    {
        Panel p;
        for (const std::vector<std::string> &names : {std::vector<std::string>{"back"}, {"front", "back"}}) {
            playing = track("A");
            playing->path = "file://" + jl::str(at(@"Album/song.mp3"));
            for (const auto &weak : std::vector(panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
            settle();
            Panel::endFetches();
            p.find(names);
            p.open(0);
            p.arrives(65);
            act("nothing plays");
            playing.release();
            for (const auto &weak : std::vector(panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
            settle();
            answers.push_back({});
            p.save();
        }
    }
    reset("the panel goes while the question is there");
    {
        auto *const p = new Panel;
        answers.push_back({});
        p->find({"back"});
        p->open(0);
        p->arrives(60);
        __weak AlbumArtController *weak = p->controller;
        @autoreleasepool {
            act("save, and gone");
            NSButton *button = [p->lightbox() valueForKey:@"confirmButton"];
            [NSApp sendAction:button.action to:button.target from:button];
            p->window.contentView = [[StoryParent alloc] init];
            delete p;
        }
        settle();
        note(weak ? "still there" : "gone");
        writeFiles();
    }
}

#pragma mark - Several

// They come in the order of their types, which is the order of a dictionary for these.
void tickAll(const Panel &p, const std::vector<std::string> &names, int width = 80) {
    p.find(names);
    p.open(0);
    for (size_t i = 0; i < names.size(); i++) {
        if (i > 0) p.click(@"nextButton");
        p.arrives(width + (int)i);
        if (i > 0) p.click(@"selectCheckbox");
    }
}

void testSeveral() {
    reset("several");
    Panel p;
    tickAll(p, {"front", "back"});
    answers.push_back({.button = 1});
    p.save();
    p.open(0);                                                     // the results are still there
    p.click(@"cancelButton");
    tickAll(p, {"front", "back"});
    answers.push_back({});
    answers.push_back({});
    p.save();
    p.open(0);
    p.click(@"cancelButton");

    act("the folder can't be written");
    setWritable(@"Album", false);
    for (NSString *place : {at(@"Elsewhere"), at(@"Album"), (NSString *)nil}) {
        tickAll(p, {"front", "back"}, 82);
        answers.push_back({});
        places.push_back(place);
        if (place) answers.push_back({});                          // it is told
        if ([place hasSuffix:@"Album"]) answers.push_back({});     // and there asked once more
        p.save();
    }
    setWritable(@"Album", true);

    reset("one of them can't");
    makeFolder(@"Album/back.jpg/x");
    makeFolder(@"Elsewhere/back.jpg/x");
    for (NSString *place : {at(@"Other album"), at(@"Elsewhere"), (NSString *)nil}) {
        tickAll(p, {"front", "back"}, 84);
        answers.push_back({});
        places.push_back(place);
        answers.push_back({});
        p.save();
    }

    reset("the track goes meanwhile");
    const auto nothingPlays = [] {
        act("nothing plays");
        playing.release();
        for (const auto &weak : std::vector(panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
    };
    const auto playsAgain = [] {
        playing = track("A");
        playing->path = "file://" + jl::str(at(@"Album/song.mp3"));
        for (const auto &weak : std::vector(panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
        settle();
        Panel::endFetches();
    };
    tickAll(p, {"front", "back"}, 86);
    answers.push_back({.meanwhile = nothingPlays});
    answers.push_back({});
    p.save();
    playsAgain();
    setWritable(@"Album", false);
    tickAll(p, {"front", "back"}, 88);
    answers.push_back({.meanwhile = nothingPlays});
    places.push_back(nil);
    p.save();
    setWritable(@"Album", true);
    playsAgain();
    [NSFileManager.defaultManager removeItemAtPath:at(@"Album/back.jpg") error:nil];
    makeFolder(@"Album/back.jpg/x");
    tickAll(p, {"front", "back"}, 90);
    answers.push_back({.meanwhile = nothingPlays});
    places.push_back(nil);
    answers.push_back({});
    p.save();
}

void testSeveralInTags() {
    reset("several, in the tags too");
    Panel p;
    remember(3);
    tickAll(p, {"front", "back"});
    embedAnswers.push_back({EmbedOutcome::SdkError, "Reason"});
    answers.push_back({});
    p.save();
    act("only there");
    remember(2);
    tickAll(p, {"front", "back"}, 82);
    answers.push_back({});
    p.save();
    // The tags have no place for the second.
    tickAll(p, {"front", "booklet"}, 84);
    answers.push_back({});
    p.save();
    tickAll(p, {"front", "back"}, 86);
    embedAnswers.push_back({EmbedOutcome::SdkError, "Reason"});
    answers.push_back({});
    p.save();
    tickAll(p, {"front", "back"}, 88);
    embedAnswers.assign(2, {EmbedOutcome::SdkError, "Reason"});
    answers.push_back({});
    p.save();
}

// After the story, which was recorded without it: Option and a digit, which types a sign or, as a dead key, nothing.
void testDigitsWithOption() {
    reset("digits with Option");
    Panel p;
    p.find({"front", "back", "disc"});
    p.open(0);
    for (const auto &[digit, typed] : {std::pair(@"3", @"\u00A3"), std::pair(@"2", @""), std::pair(@"1", @"\u00A1")}) {
        StoryEvent *event = [[StoryEvent alloc] init];
        event.storyType = NSEventTypeKeyDown;
        event.storyModifiers = NSEventModifierFlagOption;
        event.storyCharacters = digit;
        event.storyTyped = typed;
        [p.lightbox() keyDown:event];
        CHECK_TRUE(p.filters()[(NSUInteger)digit.integerValue - 1].state == NSControlStateValueOn, digit.UTF8String);
        downloads::write();
    }
    p.click(@"cancelButton");
}

// From 480 x 420 up, in both appearances. JL_STORY_PICTURES names a folder for pictures of it.
void testWindow() {
    reset("the window");
    Panel p;
    p.find({"front2", "back", "disc", "booklet", "small only", "icon", "other"});
    p.open(0);
    p.arrives(400);
    ArtworkLightboxController *box = p.lightbox();
    NSWindow *window = [box valueForKey:@"lightboxWindow"];
    CHECK_TRUE(window.styleMask & NSWindowStyleMaskResizable, "resizable");
    CHECK_TRUE(NSEqualSizes(window.contentMinSize, NSMakeSize(480, 420)), "not smaller");
    CHECK_STR_EQ([[box valueForKey:@"prevButton"] accessibilityLabel], @"Previous Image", "an arrow's name");
    CHECK_STR_EQ([[box valueForKey:@"nextButton"] accessibilityLabel], @"Next Image", "the other's");
    NSView *image = [box valueForKey:@"imageView"];
    const auto drawn = [&](NSString *name, bool dark) {
        window.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        NSView *all = box.view;
        [all layoutSubtreeIfNeeded];
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:(NSInteger)NSWidth(all.bounds) * 2 pixelsHigh:(NSInteger)NSHeight(all.bounds) * 2 bitsPerSample:8 samplesPerPixel:4
                                                                          hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = all.bounds.size;
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [window.effectiveAppearance performAsCurrentDrawingAppearance:^{ [NSColor.windowBackgroundColor setFill]; NSRectFill(NSMakeRect(0, 0, 5000, 5000)); }];
        [NSGraphicsContext restoreGraphicsState];
        [all cacheDisplayInRect:all.bounds toBitmapImageRep:rep];
        if (NSString *folder = NSProcessInfo.processInfo.environment[@"JL_STORY_PICTURES"]) {
            NSString *file = [NSString stringWithFormat:@"lightbox-%@-%@.png", name, dark ? @"dark" : @"light"];
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[folder stringByAppendingPathComponent:file] atomically:YES];
        }
        // Beside the wide picture, against the window's own ground
        NSUInteger ground[5], behind[5];
        [rep getPixel:ground atX:4 y:(NSInteger)NSHeight(all.bounds)];
        [rep getPixel:behind atX:(NSInteger)NSMinX(image.frame) * 2 + 40 y:(NSInteger)(NSHeight(all.bounds) - NSMaxY(image.frame)) * 2 + 8];
        return (int)behind[0] - (int)ground[0];
    };
    CHECK_TRUE(drawn(@"700", false) < 0, "darker than a light window");
    CHECK_TRUE(drawn(@"700", true) > 0, "lighter than a dark one");
    [window setContentSize:NSMakeSize(480, 420)];
    drawn(@"480", true);
    drawn(@"480", false);
    CHECK_TRUE(NSEqualSizes(box.view.frame.size, NSMakeSize(480, 420)), "the controls let it");
    CHECK_EQ(NSWidth(image.frame), 380.0, "the picture gives way");
    CHECK_TRUE(NSHeight(image.frame) > 200, "and has room");
    NSScrollView *row = [box valueForKey:@"typeFilterRow"];
    CHECK_TRUE(NSWidth(row.documentView.frame) > 480, "eight filters are wider");
    p.key('8');
    NSButton *last = p.filters().lastObject;
    CHECK_TRUE([last.title hasPrefix:@"Other"] && last.state == NSControlStateValueOn, "the last filter");
    CHECK_TRUE(NSContainsRect(row.contentView.bounds, [last convertRect:last.bounds toView:row.documentView]), "is scrolled to");
    [window setContentSize:NSMakeSize(1000, 800)];
    [box.view layoutSubtreeIfNeeded];
    CHECK_EQ(NSWidth(image.frame), 900.0, "larger");
    p.click(@"cancelButton");
}

// On a volume that only foobar2000 can name
void testOnAVolume() {
    reset("on a volume");
    Panel p;
    playing->path = "mac-volume://ABC/song.mp3";
    playing->native = jl::str(at(@"Album/song.mp3"));
    answers.push_back({.clicks = {"Embed in audio file"}});
    saveOne(p);
    CHECK_TRUE([NSFileManager.defaultManager fileExistsAtPath:at(@"Album/back.jpg")], "in the album");
    CHECK_EQ(std::ranges::count(fakes::story, "  into the tags of mac-volume://ABC/song.mp3: Back 60"), 1, "by foobar2000's name");
}

// The choice that versions up to 1.2 kept in the Mac's own store
void testOldChoice() {
    reset("the old choice");
    dialogs::defaults.kept[@"ArtworkShowSaveConfirmation"] = @NO;
    dialogs::defaults.kept[@"ArtworkDefaultSaveOptions"] = @2;
    CHECK_TRUE(storedSaveManual(*AlbumArtSettings()) == SaveManual::Tags, "taken over");
    CHECK_EQ(fakes::settings->getInt(kManual, -1), 2, "into the tags");
    storeSaveManual(*AlbumArtSettings(), SaveManual::Ask);
    CHECK_TRUE(storedSaveManual(*AlbumArtSettings()) == SaveManual::Ask, "only once");
    CHECK_EQ(dialogs::defaults.kept.count, 2u, "and it stays there");
}

// The old one goes to the Trash, or stays under another name.
void testReplace() {
    reset("replace");
    Panel p;
    NSData *old = [@"old" dataUsingEncoding:NSUTF8StringEncoding];
    for (const bool on : {true, false}) {
        trash = on;
        [old writeToFile:at(@"Album/Folder.png") atomically:NO];
        answers.push_back({});
        if (!on) answers.push_back({});                            // it is told
        p.find({"front"});
        p.open(0);
        downloads::answer(picture(60));
        p.save();
        CHECK_FALSE([NSFileManager.defaultManager fileExistsAtPath:at(@"Album/Folder.png")], "gone from its place");
        CHECK_EQ([NSFileManager.defaultManager fileExistsAtPath:at(@"Album/old-cover.png")], !on, "kept only without a Trash");
        CHECK_TRUE([NSFileManager.defaultManager fileExistsAtPath:at(@"Album/cover.png")], "the new one");
        [NSFileManager.defaultManager removeItemAtPath:at(@"Album/cover.png") error:nil];
    }
    trash = true;
    CHECK_TRUE([[NSData dataWithContentsOfFile:at(@"Album/old-cover.png")] isEqual:old], "whole");
}

// A PNG stays one, in the folder and in the tags.
void testPng() {
    reset("a PNG");
    Panel p;
    const jl::SharedBytes png = picture(60);
    const auto save = [&] {
        p.find({"back"});
        p.open(0);
        downloads::answer(png);
        p.save();
    };
    answers.push_back({.clicks = {"Embed in audio file"}});
    save();
    CHECK_TRUE([[NSData dataWithContentsOfFile:at(@"Album/back.png")] isEqual:jl::data(png)], "as it came");
    CHECK_TRUE(embedded == *png, "into the tags too");
    setWritable(@"Album", false);
    answers.push_back({});
    places.push_back(nil);
    save();
    setWritable(@"Album", true);
    CHECK_EQ(std::ranges::count(fakes::story, "  save panel on the window: Save Artwork, in ~/Album, as back.png, public.png"), 1, "the file panel knows");
}

}  // namespace

// The real one would fill the user's Trash.
bool AlbumArtHasTrash(const std::string &) { return trash; }
jl::Result<std::string> AlbumArtMoveToTrash(const std::string &file) {
    if (!trash) return jl::Error{jl::ErrorKind::Failed, 3328, ""};
    note("to the Trash: " + dialogs::told(jl::ns(file)));
    [NSFileManager.defaultManager removeItemAtPath:jl::ns(file) error:nil];
    return std::string("/Trash");
}

JL_COMPONENT_BEGIN(album_art)
WriteGate &artWrites() {
    static auto *const gate = new WriteGate(hostExecutor().makeLane("albumart.files", Priority::UserInitiated));
    return *gate;
}
bool tagsTakePictures(const std::string &location) { return !location.ends_with(".wav"); }
EmbedReport embedArtwork(const std::string &location, RemoteType type, ByteView picture, WriteGate::Turn &turn) {
    CHECK_TRUE(turn.begin(), "no quit");
    embedded.assign(picture.begin(), picture.end());
    NSData *data = [NSData dataWithBytes:picture.data() length:picture.size()];
    note("into the tags of " + dialogs::told(jl::ns(location)) + ": " + remoteTypeName(type) + " " + written(data));
    if (embedAnswers.empty()) return {};
    const EmbedReport answer = embedAnswers.front();
    embedAnswers.pop_front();
    return answer;
}
JL_COMPONENT_END

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        homePath = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"album_art_save_%d", getpid()]];
        makeFolder(@"");
        homePath = homePath.stringByResolvingSymlinksInPath;
        dialogs::home = jl::str(homePath);
        dialogs::install();
        void (*const tests[])() = {testBrowsing, testTicks, testNoFullLink, testLoading, testClosing, testOne, testRemembered, testFailures, testTracks, testSeveral, testSeveralInTags};
        for (const auto test : tests) @autoreleasepool { test(); }
        const std::vector<std::string> recorded(fakes::story.begin(), fakes::story.end());
        @autoreleasepool { testDigitsWithOption(); }
        @autoreleasepool { testWindow(); }
        @autoreleasepool { testOnAVolume(); }
        @autoreleasepool { testPng(); }
        @autoreleasepool { testOldChoice(); }
        @autoreleasepool { testReplace(); }
        [NSFileManager.defaultManager removeItemAtPath:homePath error:nil];
        ::story::lines = recorded;
        ::story::compare(__FILE__, @"save.txt");
    }
    return test_summary("PanelSaveTests");
}
