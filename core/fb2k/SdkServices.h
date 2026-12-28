#pragma once
#include "common/Codec.h"
#include "common/Log.h"
#include "common/Settings.h"
#include <SDK/foobar2000.h>
JL_BEGIN
namespace fb2kx {
// fb2k::configStore. Until foobar2000 has started its services and after it has stopped them, every read gives the
// fallback, writes are dropped, which onFailedWrite tells, and presence says Unreadable. A write goes on although foobar2000 may keep it for a
// moment before it is on the disk.
std::shared_ptr<SettingsStore> makeSettingsStore();
std::shared_ptr<Log> makeConsoleLog(const char* prefix);           // "[Vectorscope]", with a space after it in front of each text

// Runs f and stops everything at the SDK boundary: pfc and std exceptions here, Objective-C ones through the hook. False
// if one was thrown; the console then says where and what, unless it was exception_aborted.
using ForeignCatch = bool (*)(void (*body)(void*), void* context, std::string& what);   // false: something of its own language was caught. C++ exceptions pass through it
void setForeignCatch(ForeignCatch hook);                           // the Mac bridge installs an @try block; Windows none
bool guarded(const char* where, const std::function<void()>& f) noexcept;
bool guarded(const char* where, const std::function<void()>& f, bool& aborted) noexcept;   // aborted: whether it was exception_aborted, for a caller that has to say or do something then

std::string evaluate(const titleformat_object::ptr& script, const metadb_handle_ptr& track);   // empty if either is missing
std::string_view view(const pfc::string_base& s);                  // as long as s lives unchanged
Uuid fromGuid(const GUID& g); GUID toGuid(const Uuid& u);          // the same text on both sides

// The sound that is being played, for one panel. Main thread. The stream is made when it is first asked for, and again
// after it was released; without one there is no sound, and no error.
class VisStreamPull {
public:
    struct Options {
        double firstWindow = 1.0 / 60, maxWindow = 0.05;           // seconds next() gives at first, and at most: after a pause of the panel it goes on at the present
        double backlog = 0.25;                                     // seconds kept behind the playback position
        bool releaseWhenHidden = true;                             // lets foobar2000 stop its visualisation work. A new stream takes a while to have sound again
    };
    enum class Pulled { Audio, NothingNew, NoAudio, NotPlaying };
    explicit VisStreamPull(Options options) : options_(options) {}

    // What was played since the last call, each sample once. Right after a start or seek there is nothing behind the
    // position: then as much of what comes, which the next call brings again.
    Pulled next(audio_chunk& into);
    // Whether what the last next() brought begins where the one before it ended. Not after a gap, a seek, a pause of the panel
    // or a read that failed, nor beside what was taken from ahead of the position.
    bool continues() const { return continues_; }
    std::optional<double> now();                                   // seconds since the start or the last seek. Nothing: not playing
    bool read(audio_chunk& into, double from, double length);      // any part the stream has, cut where it reaches before 0
    bool lastFailed() const { return failed_; }                    // the last next(), now() or read() threw. If not, what it didn't give isn't there
    void wantBacklog(double seconds);                              // never less than before
    void restart() { last_ = -1; }                                 // next() begins with a first window
    void hide();
    void release();
    bool hasStream() const { return stream_.is_valid(); }
    unsigned streams() const { return streams_; }                  // made so far: another number means that sound has to warm up
private:
    bool ensure();
    Options options_;
    service_ptr_t<visualisation_stream_v2> stream_;
    double last_ = -1;                                             // where next() stopped
    unsigned streams_ = 0;
    bool failed_ = false;
    bool complete_ = false;                                        // what next() brought last reaches up to last_
    bool continues_ = false;
};
std::vector<float> stereo(const audio_chunk& chunk);               // left and right in turn; mono goes to both, of more channels the first two count
}
JL_END
