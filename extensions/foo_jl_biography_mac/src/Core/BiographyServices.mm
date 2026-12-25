//
//  BiographyServices.mm
//  foo_jl_biography_mac
//

#import "BiographyServices.h"
#import "Bridge.h"
#import "../API/BiographySources.h"
#include "Services.h"
#include "biography/BiographySettings.h"
#include <algorithm>

JL_COMPONENT_BEGIN(biography)
namespace {
struct SystemLog final : Log {
    void line(std::string_view text) override { NSLog(@"%@", ns(text)); }
};
}

const Services& services() {
    // Never destroyed, like the others below: an answer may still come while the program ends.
    static const auto& shared = *new Services([] {
        const std::shared_ptr<Executor> executor = makeExecutor();
        return Services{.clock = makeClock(), .calendar = makeCalendar({.time = DateStyle::None}), .executor = executor, .files = makeFiles(),
                        .reachability = makeReachability(executor), .log = std::make_shared<SystemLog>()};
    }());
    return shared;
}

std::string cacheFolder(std::string_view name) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return path::join(str([caches URLByAppendingPathComponent:@"foo_jl_biography"].path), name);
}

SettingsChanged& settingsChanged() {
    static auto& shared = *new SettingsChanged;
    return shared;
}

std::shared_ptr<ArtistStore> makeArtistStore() {
    // Not the profile's folder but always this one, whatever the profile is.
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    const std::string folder = str([support stringByAppendingPathComponent:@"foobar2000-v2/biography_cache"]);
    const Services& s = services();
    if (const auto made = s.files->makeFolder(folder, true); !made) s.log->line("[Biography] Failed to create cache directory: " + made.error().message);
    return std::make_shared<ArtistStore>(path::join(folder, "biography.db"), *s.executor, s.clock, s.log);
}

static Rules rules() {
    std::vector<std::string> languages;
    for (NSString *language in NSLocale.preferredLanguages) languages.push_back(str(language));
    return readRules(settings(), languages);
}

std::shared_ptr<ArtistStore> artistStore() {
    static const auto& shared = *new std::shared_ptr<ArtistStore>(makeArtistStore());
    return shared;
}

std::shared_ptr<ArtistChoices> artistChoices() {
    static const auto& shared = *new std::shared_ptr<ArtistChoices>(std::make_shared<ArtistChoices>(settings()));
    return shared;
}

std::shared_ptr<ArtistPages> artistPages() {
    const Services& s = services();
    static const auto& shared = *new std::shared_ptr<ArtistPages>(
        std::make_shared<ArtistPages>(artistSources(), artistStore(), artistChoices(), s.reachability, s.executor, s.clock, s.log, rules()));
    [[maybe_unused]] static const auto& changes = *new SettingsChanged::Token(settingsChanged().add([](const SettingsChange& change) {
        shared->setRules(rules());
        if (change.keys.empty() || std::ranges::find(change.keys, kKeyChoices) != change.keys.end()) shared->choicesChanged();
    }));
    return shared;
}
JL_COMPONENT_END
