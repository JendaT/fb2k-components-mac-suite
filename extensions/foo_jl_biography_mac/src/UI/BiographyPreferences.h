//
//  BiographyPreferences.h
//  foo_jl_biography_mac
//
//  The preferences page. Its rows are in core/biography/BiographySettings.h
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "common/Input.h"

NS_ASSUME_NONNULL_BEGIN

@interface BiographyPreferences : NSViewController

/// Who asks before something is deleted. At first a sheet on the page's window.
- (void)setPrompts:(std::shared_ptr<jl::Prompts>)prompts;

@end

NS_ASSUME_NONNULL_END
