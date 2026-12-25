//
//  ArtworkLightboxController.h
//  foo_jl_album_art_mac
//
//  The window with the pictures a search has found. What it shows and does is
//  album_art/LightboxModel.h's; the controls and the window are here.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "album_art/LightboxModel.h"

NS_ASSUME_NONNULL_BEGIN

/// How it ended: one of them, once, when the window has gone
struct AlbumArtLightboxEnd {
    std::function<void()> cancelled;
    std::function<void(std::vector<jl::album_art::ChosenPicture>)> chosen;
};

@interface ArtworkLightboxController : NSViewController

/// first: the place of the result it begins with
- (instancetype)initWithResults:(std::vector<jl::album_art::RemoteArtwork>)results
                          first:(std::size_t)first
                           http:(std::shared_ptr<jl::HttpClient>)http
                       executor:(std::shared_ptr<jl::Executor>)executor
                            end:(AlbumArtLightboxEnd)end NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithNibName:(nullable NSNibName)nibNameOrNil bundle:(nullable NSBundle *)nibBundleOrNil NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

- (void)presentAsSheetOnWindow:(NSWindow *)parentWindow;
- (void)presentAsModalWindow;

@end

NS_ASSUME_NONNULL_END
