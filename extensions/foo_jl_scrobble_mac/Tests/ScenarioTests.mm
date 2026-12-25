//
//  ScenarioTests.mm
//  foo_jl_scrobble_mac
//
//  core/scrobble/tests/fixtures/scenarios.txt with what the Mac adds: the
//  queue's file, and addresses that go through NSURL. Playback comes in through
//  the SDK's callback, over the stub of the SDK in stub/. ScenarioTests.cpp runs
//  the file with the core alone.
//

#import <Foundation/Foundation.h>

#include "Bridge.h"
#include "fb2k/SdkServices.h"
#include "scrobble/tests/ScenarioRig.h"

#import "../src/Core/ScrobbleTrack.h"
#import "../src/Services/ScrobbleQueueFile.h"

using scenarios::Play, scenarios::Tags;

namespace {

/// The scrobbler that the playback callback finds
jl::scrobble::Scrobbler* current = nullptr;

/// Made before the scrobbler, removed after it
struct Folder {
    NSString* const path = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    Folder() { [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil]; }
    ~Folder() { [NSFileManager.defaultManager removeItemAtPath:path error:nil]; }
    NSString* queueFile() const { return [path stringByAppendingPathComponent:@"queue.plist"]; }
};

class MacRig final : Folder, public fake::ScrobblerRig {
public:
    MacRig() : ScrobblerRig(std::make_shared<ScrobbleQueueFile>(queueFile())) { current = &s; }
    ~MacRig() override { current = nullptr; }

    void saved(const std::vector<Play>& plays) override {
        NSMutableArray* tracks = [NSMutableArray array];
        for (const Play& p : plays) [tracks addObject:[ScrobbleTrack trackWithCoreTrack:fake::track(p, w.clock->wall())]];
        [[NSKeyedArchiver archivedDataWithRootObject:tracks requiringSecureCoding:YES error:nil] writeToFile:queueFile() atomically:YES];
    }
    std::string file() override {
        NSData* data = [NSData dataWithContentsOfFile:queueFile()];
        if (!data) return "no file";
        NSSet* classes = [NSSet setWithObjects:NSArray.class, ScrobbleTrack.class, nil];
        NSArray<ScrobbleTrack*>* tracks = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
        std::vector<std::string> titles;
        for (ScrobbleTrack* t in tracks) titles.push_back(jl::str(t.title));
        return "file " + joined(titles, ", ");
    }

    void newTrack(const Tags& t) override { tell(Callback::flag_on_playback_new_track, [&] { callback_->on_playback_new_track(handle(t)); }); }
    void editedTrack(const Tags& t) override { tell(Callback::flag_on_playback_edited, [&] { callback_->on_playback_edited(handle(t)); }); }
    void time(double seconds) override { tell(Callback::flag_on_playback_time, [&] { callback_->on_playback_time(seconds); }); }
    void seek(double seconds) override { tell(Callback::flag_on_playback_seek, [&] { callback_->on_playback_seek(seconds); }); }
    void pause(bool on) override { tell(Callback::flag_on_playback_pause, [&] { callback_->on_playback_pause(on); }); }
    void stopped(int reason) override {
        tell(Callback::flag_on_playback_stop, [&] { callback_->on_playback_stop(static_cast<play_control::t_stop_reason>(reason)); });
    }

private:
    using Callback = play_callback_static;
    std::unique_ptr<Callback> callback_ = stub::makeCallback();

    std::string sentUrl(const std::string& u) const override { return jl::str([NSURL URLWithString:jl::ns(u)].absoluteString); }

    static metadb_handle_ptr handle(const Tags& t) {
        const auto info = std::make_shared<metadb_info_container>();
        const auto tag = [&](const char* name, const std::optional<std::string>& value) { if (value) info->held.tags[name] = *value; };
        tag("artist", t.artist);
        tag("title", t.title);
        tag("album", t.album);
        tag("album artist", t.albumArtist);
        tag("tracknumber", t.trackNumber);
        info->held.length = t.length;
        return {info};
    }
    /// foobar2000 calls only what the flags ask for
    void tell(unsigned flag, const std::function<void()>& call) {
        if (callback_->get_flags() & flag) call();
        else note("not asked for");
        settle();
    }
};

}  // namespace

jl::scrobble::Scrobbler& jl::scrobble::scrobbler() { return *current; }

// Of SdkServices.cpp, which needs the whole SDK
bool jl::fb2kx::guarded(const char* where, const std::function<void()>& f) noexcept {
    try {
        f();
        return true;
    } catch (...) {
        jl::test::report(false, __FILE__, __LINE__, where);
        return false;
    }
}

TEST(scenarios) {
    @autoreleasepool {
        scenarios::runAll([] { return std::make_unique<MacRig>(); });
    }
}
