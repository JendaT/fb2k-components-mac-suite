//
//  ShellLog.h
//  foo_jl_shell
//
//  The shell's log lines: foobar2000's console, and a second place (the log
//  file of a shell with meter=1) once there is one. Main thread.
//

#pragma once

#include "common/Log.h"

JL_COMPONENT_BEGIN(shell)

class ShellLog final : public Log {
public:
    explicit ShellLog(std::shared_ptr<Log> console) : console_(std::move(console)) {}
    void line(std::string_view text) override {
        console_->line(text);
        if (second_) second_->line(text);
    }
    /// Lines go there too from now on; a later call changes nothing.
    void alsoTo(std::shared_ptr<Log> second) {
        if (!second_) second_ = std::move(second);
    }

private:
    std::shared_ptr<Log> console_, second_;
};

JL_COMPONENT_END
