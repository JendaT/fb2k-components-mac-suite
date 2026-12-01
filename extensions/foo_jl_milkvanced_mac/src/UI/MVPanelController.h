//
//  MVPanelController.h
//  foo_jl_milkvanced_mac
//
//  The "MilkVanced" ui_element_mac: hosts one MVVisualizerView and reports its
//  visibility to MVCoordinator. Main thread only.
//

#pragma once

#import <Cocoa/Cocoa.h>

@class MVVisualizerView;

NS_ASSUME_NONNULL_BEGIN

@interface MVPanelController : NSViewController

// params: the ui_element_mac instantiate argument (unused for now).
- (instancetype)initWithParams:(nullable NSDictionary<NSString *, NSString *> *)params;

@property (nonatomic, readonly, nullable) MVVisualizerView *visualizerView;

@end

NS_ASSUME_NONNULL_END
