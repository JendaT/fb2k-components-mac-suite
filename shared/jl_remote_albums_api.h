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

#ifdef __OBJC__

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

#endif
