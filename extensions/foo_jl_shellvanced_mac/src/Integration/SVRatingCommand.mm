//
//  SVRatingCommand.mm
//  foo_jl_shellvanced_mac
//

#import "SVRatingCommand.h"

static NSInteger SVCountFilledStars(NSString *string) {
    NSInteger count = 0;
    for (NSUInteger i = 0; i < string.length; i++) {
        if ([string characterAtIndex:i] == 0x2605) count++;
    }
    return count;
}

static BOOL SVRatingCommandMatches(NSString *fullPath, NSString *commandName, NSInteger rating) {
    NSString *path = fullPath.lowercaseString;
    NSString *name = commandName.lowercaseString;
    BOOL isRatingArea = ([path containsString:@"rating"] || [path containsString:@"playback statistics"]);
    if (!isRatingArea) return NO;

    if (rating == 0) {
        return [name containsString:@"clear"] || [name containsString:@"unrated"] ||
               [name containsString:@"not set"] || [name containsString:@"no rating"] ||
               [name containsString:@"remove rating"];
    }

    NSString *number = [NSString stringWithFormat:@"%ld", (long)rating];
    return [name isEqualToString:number] ||
           [name containsString:[NSString stringWithFormat:@"%@ star", number]] ||
           [name containsString:[NSString stringWithFormat:@"rating %@", number]] ||
           SVCountFilledStars(commandName) == rating;
}

// Walks the tree; executes the first enabled match when `run` is YES,
// otherwise just reports whether one exists.
static BOOL SVFindRatingCommand(menu_tree_item::ptr item, NSInteger rating, NSString *prefix, BOOL run) {
    if (!item.is_valid()) return NO;

    NSString *name = item->name() ? [NSString stringWithUTF8String:item->name()] : @"";
    if (!name) name = @"";
    NSString *path = prefix.length > 0 ? [NSString stringWithFormat:@"%@/%@", prefix, name] : name;

    if (item->type() == menu_tree_item::itemCommand) {
        if (SVRatingCommandMatches(path, name, rating) && !(item->flags() & menu_flags::disabled)) {
            if (run) item->execute(nullptr);
            return YES;
        }
        return NO;
    }

    if (item->type() == menu_tree_item::itemSubmenu) {
        for (size_t i = 0; i < item->childCount(); i++) {
            if (SVFindRatingCommand(item->childAt(i), rating, path, run)) return YES;
        }
    }
    return NO;
}

static menu_tree_item::ptr SVBuildRatingMenu(metadb_handle_list_cref items,
                                             contextmenu_manager_v2::ptr &keepAlive) {
    keepAlive = contextmenu_manager_v2::tryGet();
    if (!keepAlive.is_valid()) return menu_tree_item::ptr();
    keepAlive->init_context_ex(items, contextmenu_manager::flag_view_full,
                               contextmenu_item::caller_active_playlist_selection);
    return keepAlive->build_menu();
}

BOOL SVRatingAvailable(metadb_handle_list_cref sample) {
    static BOOL sAvailable = NO;
    static CFAbsoluteTime sLastNegative = 0;
    if (sAvailable) return YES;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (sLastNegative != 0 && now - sLastNegative < 5.0) return NO;
    if (sample.get_count() == 0) return NO;  // can't query; don't consume the throttle

    BOOL found = NO;
    try {
        contextmenu_manager_v2::ptr cmm;
        menu_tree_item::ptr root = SVBuildRatingMenu(sample, cmm);
        // Any of 1..5 present counts as available.
        for (NSInteger r = 1; r <= 5 && !found; r++) found = SVFindRatingCommand(root, r, @"", NO);
    } catch (...) {
        found = NO;
    }
    if (found) sAvailable = YES; else sLastNegative = now;
    return found;
}

BOOL SVSetRating(metadb_handle_list_cref items, NSInteger rating) {
    if (rating < 0 || rating > 5 || items.get_count() == 0) return NO;
    try {
        contextmenu_manager_v2::ptr cmm;
        menu_tree_item::ptr root = SVBuildRatingMenu(items, cmm);
        if (!root.is_valid()) return NO;
        return SVFindRatingCommand(root, rating, @"", YES);
    } catch (...) {
        return NO;
    }
}
