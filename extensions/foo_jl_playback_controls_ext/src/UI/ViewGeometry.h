//
//  ViewGeometry.h
//  foo_jl_playback_controls_ext
//
//  Rectangles and points between AppKit and core
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "common/Geometry.h"

static inline jl::Rect coreRect(NSRect r) { return {r.origin.x, r.origin.y, r.size.width, r.size.height}; }
static inline jl::Point corePoint(NSPoint p) { return {p.x, p.y}; }
static inline NSRect viewRect(const jl::Rect &r) { return NSMakeRect(r.x, r.y, r.w, r.h); }
