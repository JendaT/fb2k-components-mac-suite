//
//  CoreGeometry.h
//  foo_jl_biography_mac
//
//  Points, sizes and rectangles between AppKit and core.
//

#pragma once

#import <Foundation/Foundation.h>
#include "common/Geometry.h"

static inline NSRect toNSRect(const jl::Rect &r) { return NSMakeRect(r.x, r.y, r.w, r.h); }
static inline NSPoint toNSPoint(jl::Point p) { return NSMakePoint(p.x, p.y); }
static inline jl::Rect toCore(NSRect r) { return {r.origin.x, r.origin.y, r.size.width, r.size.height}; }
static inline jl::Point toCore(NSPoint p) { return {p.x, p.y}; }
static inline jl::Size toCore(NSSize s) { return {s.width, s.height}; }
