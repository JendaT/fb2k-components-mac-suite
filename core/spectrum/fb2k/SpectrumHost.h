#pragma once

#include "common/Base.h"
#include <functional>
#include <memory>

JL_COMPONENT_BEGIN(spectrum)

// Calls a panel when foobar2000 quits, before its services go: a visualisation
// stream that is still open then ends the program with
// exception_service_not_found. The panel keeps the hook as long as it lives.
class QuitHook {
public:
    QuitHook() = default;
    explicit QuitHook(std::function<void()> quit);

private:
    std::shared_ptr<std::function<void()>> _quit;
};
bool quitting();                    // on_quit has begun: no more streams

bool isPlaying();                   // and not paused
void showPreferencesPage();
void noteLateStart(int ms);         // SpectrumSession::Frame::lateBy, for the console

JL_COMPONENT_END
