//
//  ShellContext.cpp
//  foo_jl_shell
//

#include "shell/fb2k/ShellContext.h"

#include "fb2k/SdkServices.h"
#include "shell/fb2k/ShellGuids.h"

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

namespace {

/// Never destroyed: a callback may still come while the process ends.
ShellPlatform& platformSlot() {
    static ShellPlatform& instance = *new ShellPlatform;
    return instance;
}

}  // namespace

void setPlatform(ShellPlatform platform) {
    platformSlot() = std::move(platform);
}

const ShellPlatform& platform() {
    return platformSlot();
}

void postUnlessQuitting(Task task) {
    platform().executor->postMain([task = std::move(task)] {
        if (!quitState().quitting()) task();
    });
}

std::optional<bool> playing() {
    try {
        return playback_control::get()->is_playing();
    } catch (...) {
        return std::nullopt;
    }
}

ObserverList<>& playbackChanged() {
    static ObserverList<> list;
    return list;
}

bool showPreferences() {
    try {
        auto ui = ui_control::get();
        if (ui.is_valid()) ui->show_preferences(kShellPrefsPageGuid);
        return true;
    } catch (...) {
        shellLog().line("could not open Preferences");
        return false;
    }
}

JL_COMPONENT_END
