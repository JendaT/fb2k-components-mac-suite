//
//  WelcomeTransaction.h
//  foo_simplaylist_mac
//
//  WelcomeFlow's writes in one transaction of the config.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

// Runs body in one. If the config has none to give, the console says so and body runs without. Main thread.
void inWelcomeTransaction(const std::function<void()> &body);

JL_COMPONENT_END
