//
//  TrackLinks.h
//  foo_simplaylist_mac
//
//  Where a track's links lead, and the track menu's items that go the same way: BrowserLinks.h over the track's own fields
//  and tags. All of it is empty for no track. Main thread.
//

#pragma once

#include "simplaylist/BrowserLinks.h"
#include "simplaylist/TrackMenu.h"

#include <SDK/foobar2000.h>

#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace search { struct TrackSource; }

// The fields a key is made of, in the script Local's album and artist rows use, so a link's key finds what theirs does.
LocalGroups::Fields linkFieldsOf(const metadb_handle_ptr &track);
// value: which genre, as the tag has it. Empty when the track has no such thing, or not that genre.
BrowserLinks::LinkTarget linkTargetOf(BrowserLinks::LinkKind kind, const std::string &value, const metadb_handle_ptr &track);

// Go to Album or Go to Artist; none leaves the item out.
std::optional<std::string> goToTitleOf(BrowserLinks::LinkKind kind, const metadb_handle_ptr &track);
// The year, the BPM and each genre in their order, one that comes again left out.
std::vector<GoToTag> goToTagsOf(const metadb_handle_ptr &track);
// What the track's own source has: its album and its artist while the source is ready, and its radio, disabled while the
// source is signed out.
std::vector<SourceMenuItem> sourceItemsOf(const search::TrackSource &source, const metadb_handle_ptr &track);

// The way there. No location: there is no track.
BrowserLinks::Navigation wayTo(BrowserLinks::LinkKind kind, const std::string &value, const metadb_handle_ptr &track);
// To what a provider has of the track. orLocal: the album or artist is Local's to show when the provider can't be reached,
// so Local's key goes along; the menu's items name the provider, so theirs doesn't.
BrowserLinks::Navigation wayToSource(std::string provider, SourceRelations::Relation relation, const metadb_handle_ptr &track,
                                     bool orLocal);

JL_COMPONENT_END
