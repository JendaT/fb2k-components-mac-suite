//
//  BiographyAPIConstants.h
//  foo_jl_biography_mac
//
//  The numbers of core's ApiConstants.h for Objective-C, and the user agent
//

#pragma once

#import <Foundation/Foundation.h>
#import "Bridge.h"
#include "biography/ApiConstants.h"

NS_ASSUME_NONNULL_BEGIN

static const NSTimeInterval kImageDownloadTimeout = jl::biography::kImageDownloadTimeout.count();

static NSString * const kBiographyUserAgent = @"foo_jl_biography/1.1.0 (foobar2000 macOS component; https://github.com/JendaT/fb2k-components-mac-suite)";

static const NSTimeInterval kBiographyCacheTTL = jl::biography::kBiographyFresh.count();
static const NSUInteger kMaxCacheSizeBytes = jl::biography::kMaxDatabaseBytes;

NS_ASSUME_NONNULL_END
