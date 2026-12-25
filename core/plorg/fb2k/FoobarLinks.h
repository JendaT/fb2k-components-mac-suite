//
//  FoobarLinks.h
//  foo_plorg
//
//  foobar2000's tracks and Media Library for playlist links.
//

#pragma once

#include "common/Executor.h"
#include "plorg/LinkEngine.h"
#include "plorg/fb2k/PlaylistCallbacks.h"

#include <memory>

JL_COMPONENT_BEGIN(plorg)

// Tracks are let go of on executor's main thread.
std::shared_ptr<LinkHub> makeLinkHub(std::shared_ptr<Executor> executor);

// For PlaylistListeners::replaced.
void tellReplaced(LinkEngine &engine, size_t playlist, const ReplacedItems &items);

// Each platform defines this. Asked for with the Media Library's first
// callback, which can come before the component's own start.
LinkEngine &linkEngine();

JL_COMPONENT_END
