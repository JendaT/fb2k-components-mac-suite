//
//  TreeModel.h
//  foo_plorg_mac
//
//  core/plorg/PlaylistTree.h for Objective-C: the tree that all panels share
//

#pragma once

#import <Foundation/Foundation.h>
#import "TreeNode.h"

#include "plorg/PlaylistTree.h"

NS_ASSUME_NONNULL_BEGIN

// Notification posted when tree structure changes
extern NSNotificationName const TreeModelDidChangeNotification;

// Notification userInfo keys
extern NSString * const TreeModelChangeTypeKey;      // NSNumber (TreeModelChangeType)
extern NSString * const TreeModelChangedNodeKey;     // TreeNode that changed
extern NSString * const TreeModelChangeIndexKey;     // NSNumber index (for insertions/removals)

typedef NS_ENUM(NSInteger, TreeModelChangeType) {
    TreeModelChangeTypeReload,      // Full reload needed
    TreeModelChangeTypeInsert,      // Node inserted
    TreeModelChangeTypeRemove,      // Node removed
    TreeModelChangeTypeUpdate,      // Node updated (renamed, etc.)
    TreeModelChangeTypeMove         // Node moved
};

// Main thread only. Changes are posted on the main queue, after the call that made them.
@interface TreeModel : NSObject

// Singleton - all organizer panels share the same tree
+ (instancetype)shared;

// Root nodes (folders and playlists at top level)
@property (nonatomic, readonly) NSArray<TreeNode *> *rootNodes;

// Configuration
@property (nonatomic, copy) NSString *nodeFormat;  // Title format pattern

// Tree operations
- (void)addRootNode:(TreeNode *)node;
- (void)insertRootNode:(TreeNode *)node atIndex:(NSInteger)index;
- (void)removeRootNode:(TreeNode *)node;
// Neither saves nor posts: for a caller that does both when it is through
- (void)appendRootNode:(TreeNode *)node;
- (void)moveNode:(TreeNode *)node toParent:(nullable TreeNode *)newParent atIndex:(NSInteger)index;

// Search
- (nullable TreeNode *)findPlaylistWithName:(NSString *)name;
// Every component is a folder, from the top down
- (nullable TreeNode *)findFolderForComponents:(NSArray<NSString *> *)components;

// Path-encoded foobar2000 names
// Computes the foobar2000 playlist name for a node (path-encoded if setting is ON)
// nil for a folder
- (nullable NSString *)foobarNameForNode:(nullable TreeNode *)node;
// Finds a tree node by its foobar2000 encoded name
- (nullable TreeNode *)findPlaylistForFoobarName:(NSString *)foobarName;
// Migration between plain and encoded names
- (void)migrateToPathEncodedNames;
- (void)migrateFromPathEncodedNames;
// One-time repair for corrupted foobar names (from verifyEncodedNames double-encoding)
- (void)repairCorruptedFoobarNames;
// Count leaf names that would collide when migrating OFF
- (NSInteger)countPathEncodingCollisions;
// Migration generation counter (increments on batch rename operations)
@property (nonatomic, assign) NSUInteger migrationGeneration;

// Renames a foobar2000 playlist on the organizer's behalf. Every organizer
// rename goes through here, so the rename callback can tell them apart.
- (BOOL)renameFoobarPlaylistAtIndex:(NSUInteger)index toName:(NSString *)name;
// YES while renameFoobarPlaylistAtIndex:toName: is inside playlist_rename
@property (nonatomic, readonly) BOOL ownRenameInProgress;

// Playlist sync
- (void)handlePlaylistCreated:(NSString *)name;
// A playlist renamed outside the organizer: moves its node to the new name
- (void)handlePlaylistRenamed:(NSString *)oldName to:(NSString *)newName;
- (void)syncWithFoobarPlaylists;  // Add any missing playlists from foobar2000

// Persistence
- (void)loadFromConfig;
- (void)saveToConfig;
- (NSString *)toYaml;  // Export tree as YAML

@end

// The tree itself. It lives as long as the model.
JL_HIDDEN jl::plorg::PlaylistTree &treeOf(TreeModel *model);

NS_ASSUME_NONNULL_END
