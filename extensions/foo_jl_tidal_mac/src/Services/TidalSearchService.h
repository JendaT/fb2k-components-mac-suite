//
//  TidalSearchService.h
//  foo_jl_tidal_mac
//
//  The browser panel's search: tidal/SearchService.h for Objective-C, where
//  the rules for its answers are
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/TidalSearchResults.h"

NS_ASSUME_NONNULL_BEGIN

/// `generation` is the caller's, handed back untouched: the service never
/// compares it, the caller drops stale answers.
typedef void (^JLTidalSearchServiceCompletion)(JLTidalSearchResults * _Nullable results,
                                               NSError * _Nullable error,
                                               NSUInteger generation);

@interface JLTidalSearchService : NSObject

+ (instancetype)shared;

/// `limit` per kind. The completion runs on main, at least one hop later.
- (void)searchText:(NSString *)text
             kinds:(JLTidalSearchKinds)kinds
             limit:(NSInteger)limit
            offset:(NSInteger)offset
        generation:(NSUInteger)generation
        completion:(JLTidalSearchServiceCompletion)completion;

@end

NS_ASSUME_NONNULL_END
