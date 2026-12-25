#pragma once
#include "common/DateTime.h"
JL_COMPONENT_BEGIN(biography)
// How the artist was found. The higher, the surer. The numbers are in the database.
enum class Certainty : std::int32_t {
    NameOnly = 0,                                                  // MusicBrainz has nobody of that name, or gave no answer
    Guess = 1,                                                     // the best of several, or one whose name fits only without its article
    OnlyOne = 2,                                                   // nobody else has that name
    Release = 3,                                                   // by the album
    Tag = 4,                                                       // by the ID in the file
    Chosen = 5,                                                    // by the user
};

struct Namesake {
    std::string mbid, name, note;                                  // note: MusicBrainz's description
    int score = 0;
    bool nearly = false;                                           // the name fits only without its article
    bool operator==(const Namesake&) const = default;
};

struct ArtistIdentity {
    std::string name;                                              // the one to ask for: MusicBrainz's spelling, or as asked for if that is another name
    std::optional<std::string> mbid;
    Certainty certainty = Certainty::NameOnly;
    std::vector<Namesake> namesakes = {};                          // all of that name, this one included, if there are several
    enum class Shared { Unknown, No, Yes } shared = Shared::Unknown;   // whether others have that name
    WallTime foundAt{};                                            // when MusicBrainz said so, if it is kept

    std::string key() const;                                       // the ID, else "name:" and the name's key: what is kept of the artist is kept under it
    bool isNearMiss() const;                                       // a guess at The Field for Field: what comes by the ID may be another artist's
    bool operator==(const ArtistIdentity&) const = default;
};

struct ArtistQuery {                                               // what is known of the track
    struct Credit {
        std::string name;
        std::optional<std::string> mbid = {};
        bool operator==(const Credit&) const = default;
    };
    std::vector<Credit> artists;                                   // the first is shown
    std::string album = {}, title = {};
    std::optional<std::string> releaseId = {};
    std::string lookupKey() const;                                 // the same if the lookup is
    bool operator==(const ArtistQuery&) const = default;
};

std::string artistKey(std::string_view name);                      // of an artist without an ID
JL_COMPONENT_END
