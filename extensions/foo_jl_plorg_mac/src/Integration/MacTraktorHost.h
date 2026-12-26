//
//  MacTraktorHost.h
//  foo_plorg_mac
//
//  The Mac under core/plorg/TraktorRemote.h: Traktor's processes, disks and
//  XML.
//

#pragma once

#include "plorg/TraktorHost.h"

#include <memory>

JL_HIDDEN std::shared_ptr<jl::plorg::TraktorHost> makeTraktorHost();
