//
//  StrawberryImportPreviewController.h
//  foo_jl_plorg
//
//  The sheet with Strawberry's playlists (core/plorg/StrawberryPreview.h).
//

#import <Cocoa/Cocoa.h>

#include "plorg/StrawberryPreview.h"

#include <string>
#include <vector>

@class TreeNode;

NS_ASSUME_NONNULL_BEGIN

@protocol StrawberryImportPreviewDelegate <NSObject>
- (void)strawberryImportDidComplete:(const std::vector<jl::plorg::FoundPlaylist> &)selectedPlaylists
                       targetFolder:(nullable TreeNode *)targetFolder;
- (void)strawberryImportDidCancel;
@end

@interface StrawberryImportPreviewController : NSWindowController <NSOutlineViewDataSource, NSOutlineViewDelegate>

@property (nonatomic, weak, nullable) id<StrawberryImportPreviewDelegate> delegate;
@property (nonatomic, strong, nullable) TreeNode *targetFolder;  // Where to import into plorg tree

- (instancetype)initWithServices:(jl::plorg::StrawberryPreview::Services)services;
- (void)loadDatabase:(const std::string &)path;  // once the sheet is open

@end

NS_ASSUME_NONNULL_END
