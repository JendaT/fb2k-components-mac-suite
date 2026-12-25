//
//  ScrobbleWidgetController.mm
//  foo_jl_scrobble_mac
//
//  Controller for the Last.fm stats layout widget. What the widget does is
//  decided in scrobble/WidgetModel.h.
//

#import "ScrobbleWidgetController.h"
#import "ScrobbleWidgetView.h"
#import "ScrobbleColorUtils.h"

#include "Services.h"
#include "scrobble/WidgetModel.h"

using namespace jl::scrobble;

namespace {

struct MacPicture final : WidgetPicture {
    explicit MacPicture(NSImage *i) : WidgetPicture(jl::size(i.size)), image(i) {}
    NSImage *const image;
};

NSImage *decode(const jl::Bytes &file) {
    return [[NSImage alloc] initWithData:[NSData dataWithBytes:file.data() length:file.size()]];
}

/// The downloads have connections of their own
std::shared_ptr<WidgetPictures> makePictures(std::shared_ptr<jl::Executor> executor) {
    const jl::HttpClientOptions options{.userAgent = {}, .connectionsPerHost = WidgetPictures::kConnectionsPerHost, .cookies = true, .diskCache = true};
    return std::make_shared<WidgetPictures>(jl::makeHttpClient(options), std::move(executor), [](const jl::Bytes &file) -> WidgetPicturePtr {
        @autoreleasepool {
            NSImage *image = decode(file);
            return image ? std::make_shared<MacPicture>(image) : nullptr;
        }
    });
}

} // namespace

@interface ScrobbleWidgetController () <ScrobbleWidgetViewDelegate>
@end

@implementation ScrobbleWidgetController {
    ScrobbleWidgetView *_widgetView;
    std::unique_ptr<WidgetModel> _model;
    NSImage *_profilePicture;
    jl::SharedBytes _profilePictureFile;            // that it was made from
}

- (instancetype)init {
    return [self initWithParameters:nil];
}

- (instancetype)initWithParameters:(NSDictionary<NSString*, NSString*>*)params {
    return [super initWithNibName:nil bundle:nil];
}

#pragma mark - View Lifecycle

- (void)loadView {
    Scrobbler &s = scrobbler();
    if (!s.pictures) s.pictures = makePictures(s.executor);
    static const std::shared_ptr<jl::LocalCalendar> timeOfDay = jl::makeCalendar({.date = jl::DateStyle::None, .time = jl::DateStyle::Short});
    const auto shown = std::make_shared<WidgetViewModel>(jl::makeTextMeasurer(), s.clock, timeOfDay);
    _widgetView = [[ScrobbleWidgetView alloc] initWithFrame:NSMakeRect(0, 0, 200, 300) model:shown];
    _widgetView.delegate = self;

    __weak typeof(self) weakSelf = self;
    WidgetModel::Host host;
    __weak ScrobbleWidgetView *view = _widgetView;
    host.redraw = [view] { [view refreshDisplay]; };
    host.changeStyle = [view](DisplayStyle style) { [view changeStyleTo:style]; };
    host.changeBackground = [weakSelf] { [weakSelf updateBackground]; };
    host.openUrl = [](const std::string &url) {
        if (NSURL *page = [NSURL URLWithString:jl::ns(url)]) [[NSWorkspace sharedWorkspace] openURL:page];
    };
    _model = std::make_unique<WidgetModel>(s, shown, std::move(host));
    [self updateBackground];

    // Don't set autoresizingMask - let foobar2000's layout system handle it
    // (matching AlbumArtController behavior which works correctly)

    self.view = _widgetView;
}

- (void)viewWillAppear {
    [super viewWillAppear];
    _model->show();
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    _model->hide();
}

- (void)updateBackground {
    const auto own = _model->background();
    _widgetView.useGlassBackground = _model->glassBackground();
    _widgetView.backgroundColor = own ? jl::colour({*own}, nil) : nil;
}

#pragma mark - ScrobbleWidgetViewDelegate

- (void)widgetView:(ScrobbleWidgetView *)view performs:(const WidgetAction &)action {
    _model->perform(action);
}

- (std::vector<jl::MenuItem>)widgetView:(ScrobbleWidgetView *)view itemsOfMenu:(WidgetMenu)menu {
    return _model->menuItems(menu);
}

- (NSImage *)widgetView:(ScrobbleWidgetView *)view pictureAt:(const std::string &)url {
    const WidgetPicturePtr picture = _model->pictureAt(url);
    return picture ? static_cast<const MacPicture &>(*picture).image : nil;
}

- (NSImage *)profilePictureOfWidgetView:(ScrobbleWidgetView *)view {
    const jl::SharedBytes &file = _model->profilePicture();
    if (file != _profilePictureFile) {
        _profilePictureFile = file;
        _profilePicture = file ? decode(*file) : nil;
    }
    return _profilePicture;
}

@end
