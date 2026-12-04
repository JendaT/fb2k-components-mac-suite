#pragma once

//
//  RemoteAlbums.h
//  foo_jl_albumviewvanced_mac
//
//  Plain functions that turn the dictionaries of shared/jl_remote_albums_api.h into
//  AlbumItems and merge them into library albums. Foundation only (no foobar2000 SDK),
//  so they are unit-tested standalone. Every value is type-checked: wrong or missing
//  values are skipped, never crash.
//

#import "AlbumItem.h"

NS_ASSUME_NONNULL_BEGIN

/// Seconds (NSNumber) formatted like %length%: "3:07", "1:02:45". "" for non-numbers.
FOUNDATION_EXPORT NSString *RemoteAlbumsFormatDuration(id _Nullable seconds);

/// One service dictionary -> one AlbumItem. nil when `dict` is not a dictionary.
FOUNDATION_EXPORT AlbumItem *_Nullable RemoteAlbumsItemFromDictionary(id _Nullable dict);

/// All remote albums as AlbumItems, sorted like the library.
FOUNDATION_EXPORT NSArray<AlbumItem *> *RemoteAlbumsConvert(id _Nullable dictionaries);

/// The same in the order given (the wishlist comes newest first).
FOUNDATION_EXPORT NSArray<AlbumItem *> *RemoteAlbumsConvertInOrder(id _Nullable dictionaries);

/// Artist pages: the library's albums plus the remote ones, sorted. Unmatched remote albums
/// are added; for matched ones, streamed songs missing from the local album are added to a
/// COPY (track order). The library's own AlbumItems are never changed. An album never
/// disappears: a matched album whose local album is not in `library` is added as remote.
FOUNDATION_EXPORT NSArray<AlbumItem *> *RemoteAlbumsMerge(NSArray<AlbumItem *> *library,
                                                         id _Nullable dictionaries);

/// Title + artist search, ignoring case and accents; every typed word must match.
/// An empty query returns `albums` unchanged.
FOUNDATION_EXPORT NSArray<AlbumItem *> *RemoteAlbumsSearch(NSArray<AlbumItem *> *albums,
                                                          NSString *_Nullable query);

/// Like RemoteAlbumsSearch, and the seller (label) is searched too. Wishlist page.
FOUNDATION_EXPORT NSArray<AlbumItem *> *RemoteAlbumsSearchWithSeller(NSArray<AlbumItem *> *albums,
                                                                    NSString *_Nullable query);

/// Artist pages, "Wishlist" section: the wishlist dictionaries whose artist (any collaboration
/// part), a track artist or seller has the same artistnames::artistKey as `artist`, sorted.
/// Left out: albums with `matched` true, and albums with the same folded artist and title as one
/// of `shownAbove`. Wrongly typed entries are skipped. Never mixed into other sections.
FOUNDATION_EXPORT NSArray<AlbumItem *> *RemoteAlbumsWishlistForArtist(id _Nullable dictionaries,
                                                                     NSString *_Nullable artist,
                                                                     NSArray<AlbumItem *> *shownAbove);

NS_ASSUME_NONNULL_END
