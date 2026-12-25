//
//  ShellContext.cpp
//  foo_jl_shell
//

#include "shell/fb2k/ShellContext.h"

#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(shell)

ShellConfig& config() {
    static ShellConfig instance(fb2kx::makeSettingsStore());
    return instance;
}

QuitState& quitState() {
    static QuitState instance;
    return instance;
}

ShellLog& shellLog() {
    static ShellLog instance(fb2kx::makeConsoleLog("[JL Shell]"));
    return instance;
}

std::optional<bool> playing() {
    try {
        return playback_control::get()->is_playing();
    } catch (...) {
        return std::nullopt;
    }
}

JL_COMPONENT_END
