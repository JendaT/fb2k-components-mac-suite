#pragma once

//
// jl_remote_albums_api.h -- suite-level API for albums that live on a streaming service
// (today: the Bandcamp component) and are matched with the local library.
//
// Header-only: the service GUID is a C++17 inline variable, so every component that includes
// it links its own copy and matching works by GUID value. Components that do not link the
// Bandcamp one still include this header; the service is simply absent, and the helpers at
// the bottom return empty results. Objective-C++ with ARC only.
//
// Threading: every call is MAIN THREAD ONLY. The result of albums() is an immutable snapshot
// and may be kept and read anywhere. refresh_if_stale() starts a background refresh and
// returns at once; its result arrives through the notification below, posted on the main
// thread when the albums or the status text change. Do not call refresh_if_stale() from the
// notification handler: every refresh posts one, which would loop.
//
// albums(): NSArray<NSDictionary *>, never null. Album keys: id, title, artist, year, genre
// (NSString), matched (NSNumber BOOL, a local album was found; title, artist and year are then
// the local album's), url (the album's public page, https), seller (the selling page's name),
// sellerUrl (https://<host> of url), each "" when unknown (also on matched albums), tracks (NSArray).
// sellerIsLabel (NSNumber BOOL; Bandcamp marks the selling page as a label; NO when unknown, key may be missing).
// Track keys: path (the one to play: the local file when local, else bandcamp://track/<id>), title, artist (NSString), duration, number (NSNumber),
// local (NSNumber BOOL).
//

#include <foobar2000/SDK/foobar2000.h>

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#endif

#define JL_REMOTE_ALBUMS_CHANGED_NOTIFICATION @"fb2k.remoteAlbumsDidChange"

class NOVTABLE jl_remote_albums : public service_base {   // main thread only
public:
    virtual service_ptr albums() = 0;              // wrapNSObject(NSArray<NSDictionary *>), never null
    virtual fb2k::stringRef status_text() = 0;     // "" when fine
    virtual void refresh_if_stale() = 0;
    virtual void preload(service_ptr paths) = 0;   // wrapNSObject(NSArray<NSString *>)

    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_remote_albums);
};

// {BB38069E-6C5C-44D0-A3B9-42C121AEF010}
inline const GUID jl_remote_albums::class_guid =
    { 0xbb38069e, 0x6c5c, 0x44d0, { 0xa3, 0xb9, 0x42, 0xc1, 0x21, 0xae, 0xf0, 0x10 } };

// Albums the user wants but has not bought, the one added last first. A service of its own, so code that reads the purchases
// never shows or plays them by accident. Same threading rules. albums() has the same keys as above;
// matched means the album was found on this Mac anyway. Songs use the same bandcamp://track/ paths, so
// jl_remote_albums::preload works for them. Bought albums are left out.
#define JL_REMOTE_WISHLIST_CHANGED_NOTIFICATION @"fb2k.remoteWishlistDidChange"

class NOVTABLE jl_remote_wishlist : public service_base {   // main thread only
public:
    virtual service_ptr albums() = 0;              // wrapNSObject(NSArray<NSDictionary *>), never null
    virtual fb2k::stringRef status_text() = 0;     // "" when fine
    virtual void refresh_if_stale() = 0;

    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_remote_wishlist);
};

// {C4D32D88-4DD2-4DBB-8BFA-C3C43890C4C4}
inline const GUID jl_remote_wishlist::class_guid =
    { 0xc4d32d88, 0x4dd2, 0x4dbb, { 0x8b, 0xfa, 0xc3, 0xc4, 0x38, 0x90, 0xc4, 0xc4 } };

// Reloads on demand (a refresh button), whatever the age of what is held. A service of its own, so a Bandcamp
// component that predates it simply lacks it. Same threading rules. The notification is posted on the main
// thread whenever refreshing() changes for either list.
#define JL_REMOTE_REFRESH_STATE_NOTIFICATION @"fb2k.remoteRefreshStateDidChange"

class NOVTABLE jl_remote_refresh : public service_base {   // main thread only
public:
    enum { purchases = 0, wishlist = 1 };
    virtual void refresh(int which) = 0;       // starts at once; ignored while that list is already loading
    virtual bool refreshing(int which) = 0;

    FB2K_MAKE_SERVICE_INTERFACE_ENTRYPOINT(jl_remote_refresh);
};

// {10E093AC-BC40-4E7F-BA98-C339FEC2ED89}
inline const GUID jl_remote_refresh::class_guid =
    { 0x10e093ac, 0xbc40, 0x4e7f, { 0xba, 0x98, 0xc3, 0x39, 0xfe, 0xc2, 0xed, 0x89 } };

#ifdef __OBJC__

// Empty ptr when the Bandcamp component is missing or too old.
inline jl_remote_refresh::ptr jl_remote_refresh_get() {
    jl_remote_refresh::ptr p;
    service_enum_t<jl_remote_refresh> e;
    if (!e.first(p)) p.release();
    return p;
}

// Empty ptr when the Bandcamp component is not installed.
inline jl_remote_albums::ptr jl_remote_albums_get() {
    jl_remote_albums::ptr p;
    service_enum_t<jl_remote_albums> e;
    if (!e.first(p)) p.release();
    return p;
}

// @[] when the component is missing.
inline NSArray<NSDictionary *> *jl_remote_albums_list() {
    jl_remote_albums::ptr p = jl_remote_albums_get();
    if (p.is_empty()) return @[];
    id list = fb2k::unwrapNSObject(p->albums());
    return [list isKindOfClass:NSArray.class] ? (NSArray<NSDictionary *> *)list : @[];
}

// Empty ptr when the Bandcamp component is missing or too old.
inline jl_remote_wishlist::ptr jl_remote_wishlist_get() {
    jl_remote_wishlist::ptr p;
    service_enum_t<jl_remote_wishlist> e;
    if (!e.first(p)) p.release();
    return p;
}

// @[] when the service is missing.
inline NSArray<NSDictionary *> *jl_remote_wishlist_list() {
    jl_remote_wishlist::ptr p = jl_remote_wishlist_get();
    if (p.is_empty()) return @[];
    id list = fb2k::unwrapNSObject(p->albums());
    return [list isKindOfClass:NSArray.class] ? (NSArray<NSDictionary *> *)list : @[];
}

#endif
