//
//  SimPlaylistTagEdit.h
//  foo_simplaylist_mac
//
//  One tag edit, as the view's delegate gives it to the view (S47): what the field starts with and says. Foundation only;
//  the @implementation is in SimPlaylistView+Edit.mm, which every target with the view links.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SimPlaylistTagEdit : NSObject
@property (nonatomic, copy) NSString *text;                   // the stored tag, never what the cell shows
@property (nonatomic, copy, nullable) NSString *placeholder;  // with no tag stored, what the cell shows instead
@property (nonatomic, copy) NSString *fieldName;              // "Title"
@property (nonatomic, copy) NSString *trackTitle;
@property (nonatomic, strong, nullable) id token;             // the delegate's own
@end

NS_ASSUME_NONNULL_END
