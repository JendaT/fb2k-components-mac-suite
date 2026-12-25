//
//  MainHop.h
//  foo_simplaylist_mac
//
//  A task a turn of main later, once however often it was asked for before then: what a playlist callback has to do to a
//  playlist, as inside the callback nothing may be changed, and a clear and its refill ask twice. Main thread.
//
//  Unit tested in tests/MainHopTests.cpp.
//

#pragma once

#include "common/Executor.h"

JL_COMPONENT_BEGIN(simplaylist)

class MainHop {
public:
    // A task still waiting when this goes doesn't run.
    MainHop(Executor &executor, Task task) : executor_(executor), task_(std::move(task)) {}

    void ask() {
        if (waiting_) return;
        waiting_ = true;
        executor_.postMain(life_.guard([this] {
            waiting_ = false;  // first, so the task may ask for the next turn
            task_();
        }));
    }

private:
    Executor &executor_;
    const Task task_;
    bool waiting_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
