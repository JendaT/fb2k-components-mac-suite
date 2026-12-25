//
//  TreeModel.mm
//  foo_plorg_mac
//

#import "TreeModel.h"
#import "ConfigHelper.h"
#import "PlorgPathCodec.h"

#include "Bridge.h"
#include "Services.h"
#include "plorg/fb2k/FoobarPlaylists.h"

#include <optional>

using namespace jl::plorg;

NSNotificationName const TreeModelDidChangeNotification = @"TreeModelDidChangeNotification";
NSString * const TreeModelChangeTypeKey = @"changeType";
NSString * const TreeModelChangedNodeKey = @"changedNode";
NSString * const TreeModelChangeIndexKey = @"changeIndex";

namespace {

struct ConfigTreeFile final : TreeFile {
    std::string path() override { return jl::str(plorg_config::getConfigFilePath()); }
    std::optional<std::string> load() override {
        NSData *data = plorg_config::loadTreeFromFile();
        if (!data) return std::nullopt;
        return std::string(static_cast<const char *>(data.bytes), data.length);
    }
    void save(const std::string &text) override { plorg_config::saveTreeToFile(PlorgNameText(text)); }
};

TreeModelChangeType changeType(TreeChange::Kind kind) {
    switch (kind) {
        case TreeChange::Kind::Reload: return TreeModelChangeTypeReload;
        case TreeChange::Kind::Insert: return TreeModelChangeTypeInsert;
        case TreeChange::Kind::Remove: return TreeModelChangeTypeRemove;
        case TreeChange::Kind::Update: return TreeModelChangeTypeUpdate;
        case TreeChange::Kind::Move: return TreeModelChangeTypeMove;
    }
}

} // namespace

@implementation TreeModel {
    std::optional<PlaylistTree> _tree;
    decltype(PlaylistTree::changed)::Token _told;
}

PlaylistTree &treeOf(TreeModel *model) {
    return *model->_tree;
}

+ (instancetype)shared {
    static TreeModel *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[TreeModel alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _tree.emplace(PlaylistTree::Services{
            .playlists = makeFoobarPlaylists(),
            .file = std::make_shared<ConfigTreeFile>(),
            .settings = plorg_config::sharedSettings(),
            .log = jl::fb2kx::makeConsoleLog("[Plorg]"),
            .executor = jl::makeExecutor(),
            .make = makeTreeNode,
        });
        __weak TreeModel *weakSelf = self;
        _told = _tree->changed.add([weakSelf](const TreeChange &change) { [weakSelf postChange:change]; });
    }
    return self;
}

- (void)postChange:(const TreeChange &)change {
    NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
    userInfo[TreeModelChangeTypeKey] = @(changeType(change.kind));
    if (change.node) userInfo[TreeModelChangedNodeKey] = treeNodeOf(change.node.get());
    if (change.index >= 0) userInfo[TreeModelChangeIndexKey] = @(change.index);
    [[NSNotificationCenter defaultCenter] postNotificationName:TreeModelDidChangeNotification
                                                        object:self
                                                      userInfo:userInfo];
}

#pragma mark - Properties

- (NSArray<TreeNode *> *)rootNodes {
    return treeNodesOf(_tree->roots());
}

- (NSString *)nodeFormat {
    return PlorgNameText(_tree->nodeFormat);
}

- (void)setNodeFormat:(NSString *)nodeFormat {
    _tree->nodeFormat = jl::str(nodeFormat);
}

- (NSUInteger)migrationGeneration {
    return _tree->migrationGeneration;
}

- (void)setMigrationGeneration:(NSUInteger)generation {
    _tree->migrationGeneration = generation;
}

#pragma mark - Tree Operations

- (void)addRootNode:(TreeNode *)node {
    _tree->addRoot(nodeOf(node));
}

- (void)insertRootNode:(TreeNode *)node atIndex:(NSInteger)index {
    _tree->insertRoot(nodeOf(node), index);
}

- (void)removeRootNode:(TreeNode *)node {
    _tree->removeRoot(nodeOf(node));
}

- (void)appendRootNode:(TreeNode *)node {
    _tree->appendRoot(nodeOf(node));
}

- (void)moveNode:(TreeNode *)node toParent:(TreeNode *)newParent atIndex:(NSInteger)index {
    _tree->move(nodeOf(node), nodeOf(newParent), index);
}

#pragma mark - Search

- (TreeNode *)findPlaylistWithName:(NSString *)name {
    return name ? treeNodeOf(_tree->findPlaylistNamed(jl::str(name)).get()) : nil;
}

- (TreeNode *)findFolderForComponents:(NSArray<NSString *> *)components {
    return treeNodeOf(_tree->findFolder(jl::strs(components)).get());
}

#pragma mark - Path-Encoded Foobar Names

- (NSString *)foobarNameForNode:(TreeNode *)node {
    const NodePtr n = nodeOf(node);
    const std::optional<std::string> name = n ? _tree->foobarName(*n) : std::nullopt;
    return name ? PlorgNameText(*name) : nil;
}

- (TreeNode *)findPlaylistForFoobarName:(NSString *)foobarName {
    return treeNodeOf(_tree->findPlaylistForFoobarName(jl::str(foobarName)).get());
}

- (void)migrateToPathEncodedNames {
    _tree->migrateToEncodedNames();
}

- (void)migrateFromPathEncodedNames {
    _tree->migrateFromEncodedNames();
}

- (void)repairCorruptedFoobarNames {
    _tree->repairCorruptedNames();
}

- (NSInteger)countPathEncodingCollisions {
    return _tree->countCollisions();
}

- (BOOL)renameFoobarPlaylistAtIndex:(NSUInteger)index toName:(NSString *)name {
    return _tree->renamePlaylist(index, jl::str(name));
}

- (BOOL)ownRenameInProgress {
    return _tree->ownRenameInProgress();
}

#pragma mark - Playlist Sync

- (void)handlePlaylistCreated:(NSString *)name {
    _tree->playlistCreated(jl::str(name));
}

- (void)handlePlaylistRenamed:(NSString *)oldName to:(NSString *)newName {
    _tree->playlistRenamed(jl::str(oldName), jl::str(newName));
}

- (void)syncWithFoobarPlaylists {
    _tree->sync();
}

#pragma mark - Persistence

- (void)loadFromConfig {
    _tree->load();
}

- (void)saveToConfig {
    _tree->save();
}

- (NSString *)toYaml {
    return PlorgNameText(_tree->text());
}

@end
