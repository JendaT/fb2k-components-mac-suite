//
//  TopAlbum.h
//  foo_jl_scrobble
//
//  A chart item of the core for the widget, with Foundation types
//

#pragma once

#import <Foundation/Foundation.h>

#include "scrobble/ChartItem.h"

NS_ASSUME_NONNULL_BEGIN

@interface TopAlbum : NSObject

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic) NSInteger playcount;
@property (nonatomic) NSInteger rank;
@property (nonatomic, copy, nullable) NSURL *imageURL;
@property (nonatomic, copy, nullable) NSURL *lastfmURL;
@property (nonatomic, copy, nullable) NSString *mbid;       // MusicBrainz ID (optional)
@property (nonatomic, copy, nullable) NSString *albumName;  // For tracks: the album this track belongs to

+ (instancetype)albumWithItem:(const jl::scrobble::ChartItem &)item;

/// The same as a value of the core
- (jl::scrobble::ChartItem)item;

@end

NS_ASSUME_NONNULL_END
