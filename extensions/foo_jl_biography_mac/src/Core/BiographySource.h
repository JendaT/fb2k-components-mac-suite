//
//  BiographySource.h
//  foo_jl_biography_mac
//
//  core's source enum for Objective-C.
//  Foundation-only so SDK-free Core code can use it without pulling in AppKit.
//

#pragma once

#import <Foundation/Foundation.h>
#include "biography/BiographySource.h"

typedef NS_ENUM(NSInteger, BiographySource) {
    BiographySourceUnknown = static_cast<NSInteger>(jl::biography::BiographySource::Unknown),
    BiographySourceLastFm = static_cast<NSInteger>(jl::biography::BiographySource::LastFm),
    BiographySourceWikipedia = static_cast<NSInteger>(jl::biography::BiographySource::Wikipedia),
    BiographySourceAudioDb = static_cast<NSInteger>(jl::biography::BiographySource::AudioDb),
    BiographySourceFanartTv = static_cast<NSInteger>(jl::biography::BiographySource::FanartTv),
    BiographySourceDeezer = static_cast<NSInteger>(jl::biography::BiographySource::Deezer),
    BiographySourceCache = static_cast<NSInteger>(jl::biography::BiographySource::Cache)
};
