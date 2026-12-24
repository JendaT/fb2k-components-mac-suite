//
//  BiographyAPIConstants.h
//  foo_jl_biography_mac
//
//  The numbers and addresses of core's ApiConstants.h for Objective-C, and what only the Mac component has
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/CoreStrings.h"
#include "biography/ApiConstants.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - API Base URLs

static NSString * const kLastFmApiBaseUrl = toNSString(jl::biography::kLastFmApiBaseUrl);
static NSString * const kMusicBrainzApiBaseUrl = toNSString(jl::biography::kMusicBrainzApiBaseUrl);
static NSString * const kWikipediaApiBaseUrl = toNSString(jl::biography::kWikipediaApiBaseUrl);
static NSString * const kFanartTvApiBaseUrl = toNSString(jl::biography::kFanartTvApiBaseUrl);
static NSString * const kAudioDbApiBaseUrl = toNSString(jl::biography::kAudioDbApiBaseUrl);

#pragma mark - Rate Limiter Constants

static const double kLastFmRatePerSecond = jl::biography::kLastFmRate.perSecond;
static const NSInteger kLastFmBurstCapacity = jl::biography::kLastFmRate.burst;
static const double kMusicBrainzRatePerSecond = jl::biography::kMusicBrainzRate.perSecond;
static const NSInteger kMusicBrainzBurstCapacity = jl::biography::kMusicBrainzRate.burst;
static const double kAudioDbRatePerSecond = jl::biography::kAudioDbRate.perSecond;
static const NSInteger kAudioDbBurstCapacity = jl::biography::kAudioDbRate.burst;
static const double kWikipediaRatePerSecond = jl::biography::kWikipediaRate.perSecond;
static const NSInteger kWikipediaBurstCapacity = jl::biography::kWikipediaRate.burst;
static const double kFanartTvRatePerSecond = jl::biography::kFanartTvRate.perSecond;
static const NSInteger kFanartTvBurstCapacity = jl::biography::kFanartTvRate.burst;

#pragma mark - Timeout Constants

static const NSTimeInterval kDefaultRequestTimeout = jl::biography::kDefaultRequestTimeout.count();
static const NSTimeInterval kImageDownloadTimeout = jl::biography::kImageDownloadTimeout.count();

#pragma mark - User Agent

static NSString * const kBiographyUserAgent = @"foo_jl_biography/1.1.0 (foobar2000 macOS component; https://github.com/JendaT/fb2k-components-mac-suite)";

#pragma mark - Cache TTL (seconds)

static const NSTimeInterval kBiographyCacheTTL = jl::biography::kBiographyFresh.count();
static const NSTimeInterval kImageCacheTTL = 30 * 24 * 60 * 60;      // 30 days
static const NSTimeInterval kMbidCacheTTL = 365 * 24 * 60 * 60;      // 1 year (permanent)

#pragma mark - Cache Size Limits

static const NSUInteger kMaxCacheSizeBytes = jl::biography::kMaxDatabaseBytes;
static const NSUInteger kMaxImageCacheSizeBytes = 200 * 1024 * 1024;  // 200 MB

#pragma mark - Placeholder Image Hashes

static NSString * const kLastFmPlaceholderHash = toNSString(jl::biography::kLastFmPlaceholderHash);
static NSString * const kDeezerPlaceholderHash = toNSString(jl::biography::kDeezerPlaceholderHash);

NS_ASSUME_NONNULL_END
