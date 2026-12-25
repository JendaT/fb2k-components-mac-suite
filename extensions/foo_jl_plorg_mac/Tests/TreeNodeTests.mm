//
//  TreeNodeTests.mm
//  foo_plorg_mac
//
//  The objects of the tree's nodes: one for each, alive as long as the tree
//  or somebody else needs it. What a node does is tested in core/plorg/tests.
//

#import <Foundation/Foundation.h>
#import "../src/Core/PlorgPathCodec.h"
#import "../src/Core/TreeNode.h"

#include "plorg/PathCodec.h"
#include "plorg/TreeOps.h"

#include <cstdio>
#include <string>

using namespace jl::plorg;

static int g_failures = 0;
static int g_checks = 0;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL %s\n", what);                                           \
        }                                                                        \
    } while (0)

int main(void) {
    // --- One object per node ---
    @autoreleasepool {
        TreeNode *folder = [TreeNode folderWithName:@"F"];
        TreeNode *a = [TreeNode playlistWithName:@"A"], *b = [TreeNode playlistWithName:@"B"];
        [folder addChild:a];
        [folder insertChild:b atIndex:-1];
        CHECK([folder childAtIndex:0] == b && [folder childAtIndex:1] == a, "same objects by index");
        CHECK(folder.children[0] == b && folder.children[1] == a, "same objects in the list");
        CHECK(a.parent == folder && folder.childCount == 2, "parent is the folder's object");
        CHECK(treeNodeOf(nodeOf(a).get()) == a && nodeOf(a) == nodeOf(a), "there and back");
        CHECK(folder.nodeType == TreeNodeTypeFolder && a.nodeType == TreeNodeTypePlaylist, "types");
        CHECK(a.children == nil && [TreeNode folderWithName:@""].children.count == 0, "a playlist has no list");

        NSArray *before = folder.children;
        [folder removeChild:b];
        CHECK(before.count == 2 && folder.childCount == 1 && b.parent == nil, "a list taken before stays as it was");
        [folder addChild:b];
        [folder sortChildrenUsingComparator:^NSComparisonResult(TreeNode *x, TreeNode *y) { return [y.name compare:x.name]; }];
        CHECK(folder.children[0] == b && folder.children[1] == a && a.parent == folder, "sorted in place");
    }

    // --- By index, and as the old JSON ---
    @autoreleasepool {
        TreeNode *folder = [TreeNode folderWithName:@"F"], *a = [TreeNode playlistWithName:@"A"];
        [folder addChild:a];
        [folder addChild:[TreeNode folderWithName:@"G"]];
        folder.isExpanded = YES;
        NSDictionary *want = @{@"folder": @"F", @"expanded": @YES, @"items": @[@{@"playlist": @"A"}, @{@"folder": @"G", @"items": @[]}]};
        CHECK([[folder toDictionary] isEqual:want], "as a dictionary");
        [folder removeChildAtIndex:2];
        [folder removeChildAtIndex:-1];
        [a removeChildAtIndex:0];
        CHECK(folder.childCount == 2, "an index out of range removes nothing");
        [folder removeChildAtIndex:0];
        CHECK(folder.childCount == 1 && a.parent == nil && [folder.children[0].name isEqualToString:@"G"], "removed by index");
    }

    // --- How long they live ---
    @autoreleasepool {
        __weak TreeNode *weakFolder;
        __weak TreeNode *weakLeaf;  // __weak only reaches the first name of a line
        TreeNode *held;
        @autoreleasepool {
            TreeNode *folder = [TreeNode folderWithName:@"F"];
            @autoreleasepool {
                TreeNode *leaf = [TreeNode playlistWithName:@"P"];
                [folder addChild:leaf];
                [folder addChild:[TreeNode playlistWithName:@"Held"]];
                weakLeaf = leaf;
            }
            CHECK(weakLeaf != nil, "the folder keeps its nodes");
            weakFolder = folder;
            held = [folder childAtIndex:1];
            CHECK(held.parent == folder, "in the folder");
        }
        CHECK(weakFolder == nil && weakLeaf == nil, "gone with the last reference");
        CHECK(held.parent == nil && [held.name isEqualToString:@"Held"], "a node that is held outlives its folder");
    }

    // --- Nodes that core makes ---
    @autoreleasepool {
        __weak TreeNode *weakMade;
        @autoreleasepool {
            Nodes roots = {nodeOf([TreeNode playlistWithName:@"P"])};
            TreeNode *playlist = treeNodeOf(roots[0].get());
            followRename("P", "F \u00BB Q", true, roots, makeTreeNode);
            TreeNode *made = treeNodeOf(roots[0].get());
            CHECK(roots.size() == 1 && made.isFolder && [made.name isEqualToString:@"F"], "a folder was made");
            CHECK(made.children.firstObject == playlist && playlist.parent == made, "the playlist kept its object");
            CHECK([playlist.name isEqualToString:@"Q"] && [playlist.path isEqualToString:@"F/Q"], "renamed");
            weakMade = made;
        }
        CHECK(weakMade == nil, "gone with the tree");

        NSArray<TreeNode *> *nodes = [TreeNode nodesFromYaml:@"tree:\n - folder: \"F\"\n   expanded: true\n   items:\n   - playlist: \"P\"\n"];
        CHECK(nodes.count == 1 && nodes[0].isExpanded && [nodes[0].children[0].name isEqualToString:@"P"], "from an exported tree");
        CHECK(nodes[0].children[0].parent == nodes[0], "with their parents");
    }

    // --- Text ---
    @autoreleasepool {
        for (NSString *name in @[@"", @"\u0158e\u0301", @"\uFEFFmark", @"\uFEFF\uFEFF", @"\U0001F3B5"]) {
            TreeNode *node = [TreeNode playlistWithName:name];
            CHECK([node.name isEqualToString:name], "a name comes back as it was");
        }
        TreeNode *node = [TreeNode playlistWithName:(NSString *_Nonnull)nil];
        CHECK([node.name isEqualToString:@""], "no name is an empty one");
        node.name = @"A";
        CHECK([[node formattedNameWithFormat:@"%node_name% (%count%)" playlistItemCount:3] isEqualToString:@"A (3)"], "formatted");
        CHECK([[node formattedNameWithFormat:(NSString *_Nonnull)nil playlistItemCount:3] isEqualToString:@"A"], "no format: the name");
        NSArray *parts = @[@"A \u00BB", @"B"];
        CHECK([[PlorgPathCodec splitEncodedName:@"A \u00BB\u00BB \u00BB B"] isEqual:parts], "split");
        CHECK([PlorgPathSeparator isEqualToString:PlorgNameText(kPathSeparator)], "the same separator");
    }

    printf("TreeNodeTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
