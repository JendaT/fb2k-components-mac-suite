//
//  TraktorWatch.h
//  foo_plorg
//
//  Whether Traktor is running: it saves its collection when it quits, over
//  anything written to it before. Main thread only.
//

#pragma once

#include "common/Executor.h"
#include "plorg/TraktorHost.h"

#include <cstdint>
#include <functional>
#include <memory>

JL_COMPONENT_BEGIN(plorg)

class TraktorWatch {
public:
    // openedAt: when Traktor was opened, in seconds since 1970; 0 = unknown.
    using Changed = std::function<void(bool running, int64_t openedAt)>;
    TraktorWatch(std::shared_ptr<TraktorHost> host, std::shared_ptr<Executor> executor) : host_(std::move(host)), executor_(std::move(executor)) {}

    bool running() const { return running_; }
    void start(Changed changed);  // called after running() has changed
    void stop();
    void check();                 // asks the system whether it is still as last heard
    void applicationChanged();    // Traktor was opened or closed

private:
    bool find();
    void checkSoon();

    const std::shared_ptr<TraktorHost> host_;
    const std::shared_ptr<Executor> executor_;
    Changed changed_;
    bool started_ = false, running_ = false;
    int64_t openedAt_ = 0;
    int checksLeft_ = 0;
    TimerToken next_;
};

JL_COMPONENT_END
