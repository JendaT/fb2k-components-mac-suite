#pragma once
#include "Bridge.h"
#include "Services.h"
JL_BEGIN
NSAlert* _Nonnull alertFor(const Prompt& p);
int answerOf(const Prompt& p, NSModalResponse response);           // `cancel` if it was none of the buttons
// Shows the alert, on the window if there is one, and says how it ended. The tests put their own here, so that nothing appears.
using AlertPresenter = std::function<void(NSAlert* _Nonnull alert, NSWindow* _Nullable window, std::function<void(NSModalResponse)> ended)>;
std::shared_ptr<Prompts> makePrompts(PromptOptions options, AlertPresenter presenter);
JL_END
