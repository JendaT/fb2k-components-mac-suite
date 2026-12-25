//
//  TreeNode.h
//  foo_plorg_mac
//
//  A node of the organizer's tree (core/plorg/PlaylistNode.h) as an object:
//  the outline view knows its rows by them. Each node has exactly one.
//

#pragma once

#import <Foundation/Foundation.h>

#include "plorg/PlaylistNode.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TreeNodeType) {
    TreeNodeTypeFolder,
    TreeNodeTypePlaylist
};

@interface TreeNode : NSObject

@property (nonatomic, readonly) TreeNodeType nodeType;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, readonly, nullable) NSArray<TreeNode *> *children;  // as they are now; nil for playlists
@property (nonatomic, readonly, nullable) TreeNode *parent;
@property (nonatomic, assign) BOOL isExpanded;  // For folders

// Factory methods
+ (instancetype)folderWithName:(NSString *)name;
+ (instancetype)playlistWithName:(NSString *)name;
- (instancetype)init NS_UNAVAILABLE;

// The nodes of an exported tree
+ (NSArray<TreeNode *> *)nodesFromYaml:(NSString *)yaml;

// Convenience
@property (nonatomic, readonly) BOOL isFolder;
@property (nonatomic, readonly) NSInteger childCount;

/// Display name: last component after delimiter for playlists inside folders,
/// or full name otherwise. Use this for UI display instead of `name`.
@property (nonatomic, readonly) NSString *displayName;

// Child management (folders only).
// No-op contract: playlist nodes cannot take children, so on a playlist these
// methods silently do nothing (childAtIndex returns nil). A nil child is
// ignored. insertChild clamps out-of-range indexes; removeChildAtIndex and
// childAtIndex ignore them.
- (void)addChild:(TreeNode *)child;
- (void)insertChild:(TreeNode *)child atIndex:(NSInteger)index;
- (void)removeChild:(TreeNode *)child;
- (void)removeChildAtIndex:(NSInteger)index;
- (nullable TreeNode *)childAtIndex:(NSInteger)index;
- (void)sortChildrenUsingComparator:(NSComparator NS_NOESCAPE)comparator;

// Serialization (JSON)
- (NSDictionary *)toDictionary;

// Path utilities
@property (nonatomic, readonly) NSString *path;  // e.g., "Folder/Subfolder/Playlist"

// Formatting
- (NSString *)formattedNameWithFormat:(NSString *)format playlistItemCount:(NSInteger)itemCount;

@end

// The node of an object, which the pointer retains, and the object of a node.
// Every node of the tree has to come from makeTreeNode or from an object.
JL_HIDDEN jl::plorg::NodePtr nodeOf(TreeNode * _Nullable object);
JL_HIDDEN TreeNode * _Nullable treeNodeOf(const jl::plorg::PlaylistNode * _Nullable node);
JL_HIDDEN NSArray<TreeNode *> *treeNodesOf(const jl::plorg::Nodes &nodes);
JL_HIDDEN jl::plorg::NodePtr makeTreeNode(jl::plorg::PlaylistNode::Kind kind, std::string name);

NS_ASSUME_NONNULL_END
