//
//  SimPlaylistCustomColumnsPreferences.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistCustomColumnsPreferences.h.
//

#import "SimPlaylistCustomColumnsPreferences.h"
#import "../Core/ColumnDefinitionStore.h"
#import "../Core/ColumnMigration.h"
#include "simplaylist/PrefsText.h"
#include "../Core/CoreNames.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#include "../Integration/ComponentInfo.h"
#import "SimPlaylistColumnsPage.h"

// The pages' store: ColumnDefinitionStore.h, which says in the console why something wasn't saved.
@interface SimPlaylistColumnsPreferencesStore : NSObject <SimPlaylistColumnsPageStore>
@end

@implementation SimPlaylistColumnsPreferencesStore

- (ColumnLayoutLoad *)loadColumnsOfSet:(ColumnSet)set {
    return [ColumnDefinition loadColumnsOfSet:set readOnly:NO];
}

- (BOOL)saveColumns:(NSArray<ColumnDefinition *> *)columns ofSet:(ColumnSet)set {
    return [ColumnDefinition persistColumns:columns ofSet:set reason:"Preferences"];
}

- (ColumnCatalogueEdit *)customColumnEdit {
    return [ColumnDefinition customColumnEdit];
}

- (BOOL)saveCustomColumnEdit:(ColumnCatalogueEdit *)edit {
    return [ColumnDefinition saveCustomColumnEdit:edit];
}

- (NSArray<ColumnDefinition *> *)componentColumns {
    return [ColumnDefinition columnsFromSDKProviders];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

SimPlaylistColumnsPage *SimPlaylistMakeColumnsPage(BOOL showsLists) {
    return [[SimPlaylistColumnsPage alloc] initWithStore:[[SimPlaylistColumnsPreferencesStore alloc] init]
                                              showsLists:showsLists];
}

// ==================== PREFERENCES PAGE REGISTRATION ====================

namespace {

// GUID for SimPlaylist main preferences (parent)
static const GUID guid_simplaylist_preferences =
    { 0x8a9e2c41, 0x3b7d, 0x4f52, { 0x9e, 0x1a, 0x5c, 0x8b, 0x3d, 0x6f, 0x4e, 0x2a } };

// GUID for custom columns preferences (child)
static const GUID guid_simplaylist_custom_columns =
    { 0x7b8e1c32, 0x4a6d, 0x5e43, { 0x8f, 0x2b, 0x6d, 0x9a, 0x4e, 0x7f, 0x5c, 0x3b } };

// GUID for columns preferences (child)
static const GUID guid_simplaylist_columns =
    { 0x6395f319, 0x4d0d, 0x492d, { 0x83, 0x5b, 0xc8, 0x30, 0xc4, 0xeb, 0x19, 0x49 } };

// Children of SimPlaylist's page, as Behavior is (UI/SimPlaylistBehaviorPreferences.mm), and of one priority, so foobar2000
// sorts the three by name.
class simplaylist_columns_page_base : public preferences_page_v2 {
public:
    GUID get_parent_guid() override {
        return guid_simplaylist_preferences;
    }

    double get_sort_priority() override {
        return 0;
    }
};

class simplaylist_custom_columns_page : public simplaylist_columns_page_base {
public:
    const char* get_name() override {
        return simplaylist::prefs_text::kCustomColumnsPageTitle;
    }

    GUID get_guid() override {
        return guid_simplaylist_custom_columns;
    }

    service_ptr instantiate() override {
        return fb2k::wrapNSObject(SimPlaylistMakeColumnsPage(NO));
    }
};

class simplaylist_columns_page : public simplaylist_columns_page_base {
public:
    const char* get_name() override {
        return simplaylist::prefs_text::kColumnsPageTitle;
    }

    GUID get_guid() override {
        return guid_simplaylist_columns;
    }

    service_ptr instantiate() override {
        return fb2k::wrapNSObject(SimPlaylistMakeColumnsPage(YES));
    }
};

FB2K_SERVICE_FACTORY(simplaylist_custom_columns_page);
FB2K_SERVICE_FACTORY(simplaylist_columns_page);

} // namespace
