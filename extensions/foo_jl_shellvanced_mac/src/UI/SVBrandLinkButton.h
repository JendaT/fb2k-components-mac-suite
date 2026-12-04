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

/// Narrow pages: the owner hides the button without losing its link.
@property (nonatomic) BOOL suppressed;

@end

/// Play / Shuffle plus the link icons in one row. Setting a link shows its icon (and clears it when nil);
/// an icon without a link takes no room. When the page is too narrow for the whole row, the icons drop
/// out and Play / Shuffle stay whole.
@interface SVBrandLinkRow : NSStackView

- (instancetype)initWithPlay:(NSButton *)play shuffle:(NSButton *)shuffle wantsSoundCloud:(BOOL)soundCloud;

@property (nonatomic, copy, nullable) NSString *soundCloudURL;
@property (nonatomic, copy, nullable) NSString *bandcampURL;
/// YES while the row sits on a dark photo banner.
@property (nonatomic) BOOL onDarkBackdrop;
/// Space kept free at the trailing edge of the superview.
@property (nonatomic) CGFloat trailingPad;

@end

NS_ASSUME_NONNULL_END
