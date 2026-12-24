#pragma once

//
// JLInfoPreferencesPage.h - the preferences page of a component whose
// settings live elsewhere: its title, the "?" and the suite's download
// button, and a sentence saying where the settings are.
//
// In one .mm file of the component, after fb2k_sdk.h, JLDependencyPrefix.h
// and ComponentInfo.h:
//
//   JL_INFO_PREFERENCES_PAGE("Biography", preferences_page::guid_display,
//       (GUID{0x..., ...}), "The panel's options are in its right-click menu.")
//

#import <Cocoa/Cocoa.h>

#include "jl_dependency_names.h"
#import "../PreferencesCommon.h"

#define JLInfoPageView JL_DEPENDENCY_CAT(JL_DEPENDENCY_PREFIX, InfoPageView)
#define JLInfoPageController JL_DEPENDENCY_CAT(JL_DEPENDENCY_PREFIX, InfoPageController)

@interface JLInfoPageView : NSView
@end
@implementation JLInfoPageView
- (BOOL)isFlipped { return YES; }
@end

@interface JLInfoPageController : NSViewController
@property (nonatomic, copy) NSString *pageTitle;
@property (nonatomic, copy) NSString *text;
@end

@implementation JLInfoPageController

- (void)loadView {
    JLInfoPageView *view = [[JLInfoPageView alloc] initWithFrame:NSMakeRect(0, 0, 460, 120)];
    self.view = view;
    NSTextField *title = JLCreatePreferencesTitle(self.pageTitle);
    title.frame = NSMakeRect(JLPrefsLeftMargin, 20, 360, 20);
    [view addSubview:title];
    JLAddPreferencesInfoButton(view, title, self, @selector(showComponentInfo:));
    NSTextField *text = [NSTextField wrappingLabelWithString:self.text];
    text.font = [NSFont systemFontOfSize:11];
    text.selectable = NO;
    text.frame = NSMakeRect(JLPrefsLeftMargin, 52, 460 - 2 * JLPrefsLeftMargin, 48);
    text.autoresizingMask = NSViewWidthSizable;
    [view addSubview:text];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

#define JL_INFO_PREFERENCES_PAGE(name_, parent_, guid_, text_)                                  \
    namespace {                                                                                 \
    class jl_info_preferences_page : public preferences_page {                                  \
    public:                                                                                     \
        service_ptr instantiate() override {                                                    \
            JLInfoPageController *page = [[JLInfoPageController alloc] initWithNibName:nil bundle:nil]; \
            page.pageTitle = @name_;                                                            \
            page.text = @text_;                                                                 \
            return fb2k::wrapNSObject(page);                                                    \
        }                                                                                       \
        const char *get_name() override { return name_; }                                       \
        GUID get_guid() override { return guid_; }                                              \
        GUID get_parent_guid() override { return parent_; }                                     \
    };                                                                                          \
    preferences_page_factory_t<jl_info_preferences_page> g_jl_info_preferences_page;            \
    }
