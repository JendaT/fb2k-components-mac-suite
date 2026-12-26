#pragma once

#include "common/Executor.h"
#include "common/ShutdownGate.h"

JL_COMPONENT_BEGIN(album_art)

// Writing to the user's files, one job after another on a lane of its own, so that a quit never cuts a write off. It is apart
// from the gate of the art fetches, which waits a second at most. Never destroyed, as that one.
class WriteGate {
public:
    explicit WriteGate(std::shared_ptr<Lane> lane) : lane_(std::move(lane)) {}
    WriteGate(const WriteGate&) = delete;
    WriteGate& operator=(const WriteGate&) = delete;

    // A job's part in it, on the lane. A job never waits for the main thread, which waits for it at the quit.
    class Turn {
    public:
        Turn(const Turn&) = delete;
        Turn& operator=(const Turn&) = delete;
        ~Turn() { gate_.setAbort(nullptr); }
        // What ends the job's waiting if the quit comes before begin(). Short, from any thread, once.
        void abortBy(std::function<void()> abort) { gate_.setAbort(std::move(abort)); }
        [[nodiscard]] bool begin() { return gate_.begin(); }       // from here on nothing aborts it. False: the quit came first, and nothing may be written
    private:
        friend class WriteGate;
        explicit Turn(WriteGate& gate) : gate_(gate) {}
        WriteGate& gate_;
    };
    using Job = std::function<void(Turn&)>;

    void post(Job job);                                            // any thread. Dropped if the quit comes before its turn
    // For the quit, on the main thread: drops the jobs that wait for their turn, aborts one that hasn't begun to write, and
    // returns when none is left, however long a write takes.
    void close();

private:
    void setAbort(std::function<void()> abort);
    bool begin();

    const std::shared_ptr<Lane> lane_;
    ShutdownGate gate_;
    std::mutex mutex_;
    std::function<void()> abort_;                                  // of the job whose turn it is
};

JL_COMPONENT_END
