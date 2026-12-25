//
//  MappingCalls.h
//  foo_jl_tidal_mac
//
//  Manifests and what SimPlaylist's source gets, for the calls in
//  core/tidal/tests/fixtures/manifests.tsv and mapping.tsv.
//

#pragma once

#import "../src/Core/ManifestParser.h"
#import "../src/Core/TidalErrors.h"
#import "../src/Core/TidalRelated.h"
#import "../src/Core/TidalSourceMapping.h"
#include "AnswerCalls.h"

namespace mapping {

using namespace answers;

inline Value manifest(JLTidalManifestResult *m) {
    return recorded::listed({text(m.streamURL), text(m.drmProtected), text(m.dashMediaTemplate), text(m.dashSegmentCount),
                             text((NSInteger)m.dashTotalDuration), text(m.dashTimescale), text(m.normalizedCodec),
                             text((NSInteger)m.rawDASHManifest.length)});
}

inline Value view(const tidal::TidalEntityView &v) {
    return recorded::listed({text((NSInteger)v.kind), v.id, v.location, text((NSInteger)v.subsong), v.title, v.subtitle, v.detail,
                             text(v.duration), v.isrc, v.badge, v.badgeNote, v.artwork, v.isExplicit ? "yes" : "no",
                             v.isUnavailable ? "yes" : "no"});
}

inline const std::map<std::string, std::function<Value(const Args &)>> &functions() {
    static const std::map<std::string, std::function<Value(const Args &)>> table = {
        {"manifest", [](const Args &a) {
             NSString *encoded = [[NSData dataWithBytes:a[0]->data() length:a[0]->size()] base64EncodedStringWithOptions:0];
             return manifest([JLTidalManifestParser parseManifest:encoded mimeType:string(a[1])]);
         }},
        {"encodedManifest", [](const Args &a) {
             return manifest([JLTidalManifestParser parseManifest:string(a[0]) mimeType:string(a[1])]);
         }},
        {"trackView", [](const Args &a) { return view(tidal::entityViewForTrack([[JLTidalTrack alloc] initWithDictionary:json(a[0])])); }},
        {"albumView", [](const Args &a) { return view(tidal::entityViewForAlbum([[JLTidalAlbum alloc] initWithDictionary:json(a[0])])); }},
        {"artistView", [](const Args &a) { return view(tidal::entityViewForArtist([[JLTidalArtist alloc] initWithDictionary:json(a[0])])); }},
        {"playlistView", [](const Args &a) { return view(tidal::entityViewForPlaylist([[JLTidalPlaylist alloc] initWithDictionary:json(a[0])])); }},
        {"artwork", [](const Args &a) -> Value { return tidal::artworkURL(string(a[0])); }},
        {"status", [](const Args &a) -> Value {
             NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: @"Words"} mutableCopy];
             if (number(a[2])) info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
             NSError *error = [NSError errorWithDomain:number(a[0]) ? JLTidalErrorDomain : @"other" code:number(a[1]) userInfo:info];
             const tidal::TidalSourceStatus s = tidal::sourceStatus(error, number(a[3]) != 0, (tidal::TidalRefresh)number(a[4]));
             return recorded::listed({text((NSInteger)s.status), s.message, s.shown});
         }},
        {"state", [](const Args &a) -> Value {
             return text((NSInteger)tidal::sourceState(number(a[0]) != 0, (tidal::TidalRefresh)number(a[1])));
         }},
        {"total", [](const Args &a) -> Value { return text((NSInteger)tidal::sourceTotal(number(a[0]), (size_t)number(a[1]))); }},
        {"resolveMessage", [](const Args &a) -> Value { return tidal::resolveMessage((tidal::ts_status)number(a[0])); }},
        {"related", [](const Args &a) -> Value {
             JLTidalTrack *known = a[2] ? [[JLTidalTrack alloc] initWithDictionary:json(a[2])] : nil;
             std::string asked = "~";
             const auto ref = tidal::relatedRef((tidal::ts_relation)number(a[0]), *a[1], [&](NSString *trackID) {
                 asked = text(trackID);
                 return known;
             });
             if (!ref) return std::nullopt;
             return recorded::listed({text((NSInteger)ref->kind), ref->id, asked});
         }},
        {"relatedIds", [](const Args &a) -> Value {
             NSString *s = string(a[0]);
             return recorded::listed({text((BOOL)tidal::isNumericID(s)), text(tidal::trackIDOfRadioID(s)),
                                      text((BOOL)tidal::isOfTrackID(s)), text(tidal::trackIDOfOfTrackID(s))});
         }},
    };
    return table;
}

} // namespace mapping
