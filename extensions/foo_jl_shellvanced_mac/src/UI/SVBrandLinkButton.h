//
//  SVBrandLinkButton.h
//  foo_jl_shellvanced_mac
//
//  Small SoundCloud / Bandcamp glyph button for artist and album page headers. Draws the brand
//  glyph as a vector in its brand colour (no bundle image), shows a soft hover pill, and opens its
//  https link in the default browser when clicked. Hidden while it has no link.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SVBrandLinkKind) {
    SVBrandLinkKindSoundCloud,
    SVBrandLinkKindBandcamp,
};

@interface SVBrandLinkButton : NSButton

- (instancetype)initWithKind:(SVBrandLinkKind)kind;

/// The page to open. nil, empty or anything but a plain https link hides the button.
@property (nonatomic, copy, nullable) NSString *urlString;

/// YES when the button sits on a dark photo banner: light hover pill in light and dark appearance.
@property (nonatomic) BOOL onDarkBackdrop;

@end

/// The link icons that sit right after a big name or title. Setting a link shows its icon (nil clears it);
/// with no link the group is hidden, so a stack view around it leaves no gap.
@interface SVBrandLinkGroup : NSStackView

- (instancetype)initWithSoundCloud:(BOOL)soundCloud;

@property (nonatomic, copy, nullable) NSString *soundCloudURL;
@property (nonatomic, copy, nullable) NSString *bandcampURL;
/// YES while the group sits on a dark photo banner.
@property (nonatomic) BOOL onDarkBackdrop;

@end

NS_ASSUME_NONNULL_END
