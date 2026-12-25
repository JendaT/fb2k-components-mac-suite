#pragma once
#include "biography/ArtistIdentity.h"
#include "biography/ArtistImage.h"
#include "common/Json.h"
#include "common/Settings.h"
JL_COMPONENT_BEGIN(biography)
// The user's corrections: who an artist is, which pictures are hidden and which comes first. All of them in one setting, as
// JSON. What is damaged there, or was written by a newer version, isn't used and never overwritten. Main thread.
class ArtistChoices {
public:
    struct Choice {
        enum class Kind { NotMade, NameOnly, Artist } kind = Kind::NotMade;   // NameOnly: none of those that MusicBrainz knows
        Namesake artist = {};                                      // NameOnly: only the name to ask for
        bool operator==(const Choice&) const = default;
    };

    explicit ArtistChoices(SettingsStore& store) : store_(store) {}   // which has to outlive this

    // The names' keys are those of the names in the tags.
    Choice chosen(const std::string& nameKey, const std::string& albumKey) const;   // the album's before the general one
    bool hasForAlbum(const std::string& nameKey, const std::string& albumKey) const;
    Status choose(const std::string& nameKey, const std::optional<std::string>& albumKey, const Choice& choice);   // no album: the general one. NotMade takes it back

    // What is kept under ArtistIdentity::key(), of the pictures' pictureId().
    Status hide(const std::string& artistKey, const std::string& pictureId, bool hidden);
    Status makeMain(const std::string& artistKey, const std::string& pictureId);   // an empty one takes it back
    Status showHidden(const ArtistIdentity& who);                  // all of them again
    Status takeBackMain(const ArtistIdentity& who);
    // Moves what was kept while only the name was known to the ID, whose own main picture stays. Not if the user has said, be it
    // for one album, that the name is none of MusicBrainz's: then the name's corrections are only that one's.
    Status adopt(const std::string& nameKey, const std::string& mbid);

    struct Applied { std::vector<ArtistImage> images; bool hasHidden = false, hasMain = false; };   // hasMain: the first one is the user's
    Applied applied(const ArtistIdentity& who, std::vector<ArtistImage> images) const;   // by the ID's corrections and the name's

    bool writable() const;                                         // false: what is stored can't be read
    Status forgetAll();                                            // also what can't be read

private:
    const Json* read() const;                                      // null: it can't be read
    Status write(Json all);
    template <class Change> Status changePictures(const std::string& artistKey, Change change);

    SettingsStore& store_;
    mutable std::optional<std::string> text_;                      // what all_ was read from
    mutable std::optional<Json> all_;
};
JL_COMPONENT_END
