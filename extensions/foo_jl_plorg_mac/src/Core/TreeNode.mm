//
//  TreeNode.mm
//  foo_plorg_mac
//

#import "TreeNode.h"
#import "PlorgPathCodec.h"

#include "Bridge.h"
#include "plorg/TreeText.h"

#include <optional>

using namespace jl::plorg;

namespace {

// Part of its object, so both live equally long.
class ObjectNode final : public PlaylistNode {
public:
    ObjectNode(Kind kind, std::string name, TreeNode *owner) : PlaylistNode(kind, std::move(name)), object(owner) {}
    __unsafe_unretained TreeNode *const object;
};

} // namespace

@implementation TreeNode {
@public
    std::optional<ObjectNode> _node;
}

- (instancetype)initWithKind:(PlaylistNode::Kind)kind name:(std::string)name {
    self = [super init];
    if (self) _node.emplace(kind, std::move(name), self);
    return self;
}

#pragma mark - Factory Methods

+ (instancetype)folderWithName:(NSString *)name {
    return [[TreeNode alloc] initWithKind:PlaylistNode::Kind::Folder name:jl::str(name)];
}

+ (instancetype)playlistWithName:(NSString *)name {
    return [[TreeNode alloc] initWithKind:PlaylistNode::Kind::Playlist name:jl::str(name)];
}

+ (NSArray<TreeNode *> *)nodesFromYaml:(NSString *)yaml {
    return treeNodesOf(parseNodeList(jl::str(yaml), makeTreeNode));
}

#pragma mark - Properties

- (NSString *)name {
    return PlorgNameText(_node->name);
}

- (void)setName:(NSString *)name {
    _node->name = jl::str(name);
}

- (BOOL)isExpanded {
    return _node->expanded;
}

- (void)setIsExpanded:(BOOL)expanded {
    _node->expanded = expanded;
}

- (TreeNodeType)nodeType {
    return _node->isFolder() ? TreeNodeTypeFolder : TreeNodeTypePlaylist;
}

- (BOOL)isFolder {
    return _node->isFolder();
}

- (NSArray<TreeNode *> *)children {
    return _node->isFolder() ? treeNodesOf(_node->children()) : nil;
}

- (NSInteger)childCount {
    return (NSInteger)_node->children().size();
}

- (TreeNode *)parent {
    return treeNodeOf(_node->parent());
}

- (NSString *)displayName {
    return PlorgNameText(_node->displayName());
}

- (NSString *)path {
    return PlorgNameText(_node->path());
}

#pragma mark - Child Management

- (void)addChild:(TreeNode *)child {
    _node->add(nodeOf(child));
}

- (void)insertChild:(TreeNode *)child atIndex:(NSInteger)index {
    _node->insert(nodeOf(child), index);
}

- (void)removeChild:(TreeNode *)child {
    _node->remove(nodeOf(child));
}

- (void)removeChildAtIndex:(NSInteger)index {
    _node->removeAt(index);
}

- (TreeNode *)childAtIndex:(NSInteger)index {
    return treeNodeOf(_node->childAt(index).get());
}

- (void)sortChildrenUsingComparator:(NSComparator NS_NOESCAPE)comparator {
    Nodes sorted;
    for (TreeNode *child in [self.children sortedArrayUsingComparator:comparator]) sorted.push_back(nodeOf(child));
    _node->reorder(std::move(sorted));
}

#pragma mark - Serialization

- (NSDictionary *)toDictionary {
    if (!self.isFolder) return @{@"playlist": self.name};
    NSMutableArray *items = [NSMutableArray array];
    for (TreeNode *child in self.children) [items addObject:[child toDictionary]];
    NSMutableDictionary *dict = [@{@"folder": self.name, @"items": items} mutableCopy];
    if (self.isExpanded) dict[@"expanded"] = @YES;
    return dict;
}

#pragma mark - Formatting

- (NSString *)formattedNameWithFormat:(NSString *)format playlistItemCount:(NSInteger)itemCount {
    return PlorgNameText(_node->formatted(jl::str(format), itemCount));
}

#pragma mark - Description

- (NSString *)description {
    if (self.isFolder) {
        return [NSString stringWithFormat:@"<Folder: %@ (%ld items)>", self.name, (long)self.childCount];
    } else {
        return [NSString stringWithFormat:@"<Playlist: %@>", self.name];
    }
}

@end

NodePtr nodeOf(TreeNode *object) {
    if (!object) return nullptr;
    const CFTypeRef kept = CFBridgingRetain(object);
    return NodePtr(&*object->_node, [kept](PlaylistNode *) { CFRelease(kept); });
}

TreeNode *treeNodeOf(const PlaylistNode *node) {
    return node ? static_cast<const ObjectNode *>(node)->object : nil;
}

NSArray<TreeNode *> *treeNodesOf(const Nodes &nodes) {
    NSMutableArray<TreeNode *> *out = [NSMutableArray arrayWithCapacity:nodes.size()];
    for (const NodePtr &node : nodes) [out addObject:treeNodeOf(node.get())];
    return out;
}

NodePtr makeTreeNode(PlaylistNode::Kind kind, std::string name) {
    return nodeOf([[TreeNode alloc] initWithKind:kind name:std::move(name)]);
}
