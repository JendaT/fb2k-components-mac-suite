//
//  VectorscopeView.h
//  foo_jl_vectorscope_mac
//
//  Shows a ScopeEngine: grid and correlation bars drawn with Core Graphics,
//  the afterglow trace composited on top as a layer image.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "vectorscope/ScopeEngine.h"
#include <memory>

NS_ASSUME_NONNULL_BEGIN

@class VectorscopeView;

@protocol VectorscopeViewDelegate <NSObject>
- (void)vectorscopeViewRequestsContextMenu:(VectorscopeView *)view atPoint:(NSPoint)point;
@optional
// Sent when the view enters or leaves a window (view.window is already updated).
- (void)vectorscopeViewDidMoveToWindow:(VectorscopeView *)view;
// Sent when the view or an ancestor is unhidden.
- (void)vectorscopeViewDidUnhide:(VectorscopeView *)view;
@end

@interface VectorscopeView : NSView

@property (nonatomic, weak, nullable) id<VectorscopeViewDelegate> delegate;

- (instancetype)initWithFrame:(NSRect)frame engine:(std::shared_ptr<jl::vectorscope::ScopeEngine>)engine NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// The engine has new settings: colors, trace style, layout.
- (void)settingsChanged;

// The engine moved on or was cleared: show what that changed.
- (void)show:(jl::vectorscope::ScopeEngine::Changed)changed;

@end

NS_ASSUME_NONNULL_END
