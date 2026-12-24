#pragma once
#include "common/DateTime.h"
#include <condition_variable>
#include <mutex>
JL_BEGIN
struct PlainGateLock { using Mutex = std::mutex; using Lock = std::unique_lock<std::mutex>; };   // SimPlaylist's probe passes a timed one
template <class Traits = PlainGateLock> class BasicShutdownGate {
public:
    class Entry { public: Entry(Entry&&) noexcept; ~Entry(); explicit operator bool() const; private: friend class BasicShutdownGate; explicit Entry(BasicShutdownGate* g) : gate_(g) {} BasicShutdownGate* gate_ = nullptr; };
    [[nodiscard]] Entry enter();                                   // false once shutdown has begun
    bool isShuttingDown() const;
    void beginShutdown();
    bool pauseUnlessClosing(Millis time);
    std::size_t waitForDrain(Millis limit);                        // entries still inside
    bool hasTimedOut() const;
private:
    mutable typename Traits::Mutex mutex_; std::condition_variable_any changed_; std::size_t inside_ = 0; bool closing_ = false, timedOut_ = false;
};
using ShutdownGate = BasicShutdownGate<>;
template <class T> class GateHeld;                                 // leaks its value on purpose if the wait ran out
JL_END
