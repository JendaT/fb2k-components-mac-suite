//
//  TidalSearchService.mm
//  foo_jl_tidal_mac
//

#import "TidalSearchService.h"
#import "../Core/TidalErrors.h"
#import "TidalSharedServices.h"

@implementation JLTidalSearchService

+ (instancetype)shared {
    static JLTidalSearchService *const service = [[JLTidalSearchService alloc] init];
    return service;
}

- (void)searchText:(NSString *)text
             kinds:(JLTidalSearchKinds)kinds
             limit:(NSInteger)limit
            offset:(NSInteger)offset
        generation:(NSUInteger)generation
        completion:(JLTidalSearchServiceCompletion)completion {
    const JLTidalSearchServiceCompletion kept = [completion copy];
    tidal::sharedServices().search->search(
        {.text = jl::str(text), .kinds = static_cast<tidal::SearchKinds>(kinds), .limit = limit, .offset = offset},
        [kept, generation](const tidal::Shared<tidal::SearchResults> &results, const std::optional<tidal::Failure> &failure) {
            kept(results ? [[JLTidalSearchResults alloc] initWithCore:*results] : nil,
                 failure ? JLTidalErrorFrom(*failure) : nil, generation);
        });
}

@end
