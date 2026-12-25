//
//  ReviewModel.cpp
//  core/bpm
//

#include "bpm/ReviewModel.h"

#include "bpm/BpmValue.h"
#include "bpm/TempoEstimator.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>
#include <limits>

JL_COMPONENT_BEGIN(bpm)

namespace {

constexpr double kNone = std::numeric_limits<double>::quiet_NaN();

// Text that isn't valid UTF-8 is shown as nothing, and a byte order mark isn't part of it
std::string shown(const std::string &s) {
    if (!text::isValidUtf8(s)) return {};
    return s.starts_with("\xEF\xBB\xBF") ? s.substr(3) : s;
}

// Sorts by character, letters with accents in one or two characters alike
std::string sortKey(const std::string &s) { return text::normalize(s, text::Form::Decomposed); }

int order(double a, double b) { return a < b ? -1 : a > b ? 1 : 0; }

// Rows without a number come first
double numberKey(double v) { return std::isnan(v) ? -1.0 : v; }

} // namespace

std::span<const ReviewColumnInfo> reviewColumns() {
    static constexpr ReviewColumnInfo columns[] = {
        { ReviewColumn::Write, "write", "", "Write this value", 24, 24, 24, false, false },
        { ReviewColumn::Track, "track", "Track", "", 330, 40, 0, true, true },
        { ReviewColumn::Tag, "tag", "Tag", "", 60, 40, 0, true, false },
        { ReviewColumn::New, "new", "New", "", 60, 40, 0, true, false },
        { ReviewColumn::Compare, "compare", "vs Tag", "", 70, 40, 0, true, false },
        { ReviewColumn::Source, "source", "Source", "", 220, 40, 0, true, true },
    };
    return columns;
}

bool ReviewModel::Item::hasValue() const { return !std::isnan(value); }

bool ReviewModel::Item::differsFromTag() const {
    return !(!std::isnan(currentValue) && std::fabs(std::round(value) - currentValue) < 0.5);
}

const char *ReviewModel::Item::comparison() const {
    if (!hasValue() || std::isnan(currentValue)) return "";
    switch (compareBpm(currentValue, value)) {
        case Agreement::Same: return "same";
        case Agreement::Double: return "double";
        case Agreement::Half: return "half";
        case Agreement::Different: return "different";
    }
    return "";
}

ReviewModel::ReviewModel(std::vector<ReviewInput> tracks) {
    items_.reserve(tracks.size());
    for (std::size_t i = 0; i < tracks.size(); i++) {
        const TrackRow &row = tracks[i].track;
        Item item;
        item.track = i;
        item.source = row.source;
        item.title = shown(tracks[i].title);
        item.path = shown(tracks[i].path);
        item.currentText = shown(row.currentTag);
        item.currentValue = row.currentBpm.value_or(kNone);
        item.value = row.source != ResultSource::None ? row.bpm : kNone;
        item.writable = row.isLocalFile && row.source != ResultSource::None;
        switch (row.source) {
            case ResultSource::Tidal:
                item.sourceText = row.isLocalFile ? "TIDAL (ISRC match)" : "TIDAL (stream, tag not writable)";
                break;
            case ResultSource::Analysis:
                item.uncertain = row.strength < kUncertainStrength;
                item.sourceText = item.uncertain ? "Analysis (uncertain)" : "Analysis";
                break;
            case ResultSource::None:
                item.sourceText = shown(row.problem);
                break;
        }
        item.titleKey = sortKey(item.title);
        item.sourceKey = sortKey(item.sourceText);
        // Uncertain estimates are left for the user to tick
        item.checked = item.writable && item.hasValue() && !item.uncertain && item.differsFromTag();
        items_.push_back(std::move(item));
    }
}

std::string ReviewModel::windowTitle() const {
    return "BPM Analysis: " + text::counted(static_cast<std::int64_t>(items_.size()), "track", "tracks");
}

ReviewCell ReviewModel::cell(std::size_t row, ReviewColumn column) const {
    const Item &item = items_.at(row);
    switch (column) {
        case ReviewColumn::Write: break;
        case ReviewColumn::Track: return { item.title, item.path };
        case ReviewColumn::Tag: return { item.currentText, "", Align::Right };
        case ReviewColumn::New:
            if (!item.hasValue()) return { "", "", Align::Right };
            return { formatBpmTag(item.value), formatBpmDisplay(item.value), Align::Right };
        case ReviewColumn::Compare: {
            const std::string_view comparison = item.comparison();
            const Role role = comparison == "double" || comparison == "half" ? Role::Orange
                              : comparison == "different"                    ? Role::Red
                                                                             : Role::SecondaryText;
            return { std::string(comparison), "", Align::Left, role };
        }
        case ReviewColumn::Source:
            return { item.sourceText, item.sourceText, Align::Left, item.hasValue() ? Role::Text : Role::SecondaryText };
    }
    return {};
}

int ReviewModel::compare(const Item &a, const Item &b, ReviewColumn column) {
    switch (column) {
        case ReviewColumn::Write: return 0;
        case ReviewColumn::Track: return a.titleKey.compare(b.titleKey);
        case ReviewColumn::Tag: return order(numberKey(a.currentValue), numberKey(b.currentValue));
        case ReviewColumn::New: return order(numberKey(a.value), numberKey(b.value));
        case ReviewColumn::Compare: return std::string_view(a.comparison()).compare(b.comparison());
        case ReviewColumn::Source: return a.sourceKey.compare(b.sourceKey);
    }
    return 0;
}

void ReviewModel::sort(std::span<const ReviewSort> keys) {
    std::stable_sort(items_.begin(), items_.end(), [&](const Item &a, const Item &b) {
        for (const ReviewSort &key : keys) {
            const int c = compare(a, b, key.column);
            if (c != 0) return key.ascending ? c < 0 : c > 0;
        }
        return false;
    });
}

void ReviewModel::scale(const IndexSet &rows, double factor) {
    for (std::size_t row = 0; row < items_.size(); row++) {
        Item &item = items_[row];
        if (!rows.contains(static_cast<std::int64_t>(row)) || !item.hasValue()) continue;
        item.value *= factor;
        item.checked = item.writable && item.differsFromTag();  // corrected by hand, so trusted
    }
}

std::string ReviewModel::summary() const {
    std::size_t tidal = 0, analysed = 0, failed = 0, same = 0, octave = 0, different = 0;
    for (const Item &item : items_) {
        if (item.source == ResultSource::Tidal) tidal++;
        else if (item.source == ResultSource::Analysis) analysed++;
        else failed++;

        const std::string_view comparison = item.comparison();
        if (comparison == "same") same++;
        else if (comparison == "double" || comparison == "half") octave++;
        else if (comparison == "different") different++;
    }
    std::string out = std::to_string(tidal) + " from TIDAL, " + std::to_string(analysed) + " analyzed, " +
                      std::to_string(failed) + " without result.";
    if (same + octave + different > 0) {
        out += " Against existing tags: " + std::to_string(same) + " same, " + std::to_string(octave) +
               " half or double, " + std::to_string(different) + " different.";
    }
    return out;
}

std::size_t ReviewModel::checkedCount() const {
    return static_cast<std::size_t>(std::count_if(items_.begin(), items_.end(), [](const Item &item) { return item.checked; }));
}

std::string ReviewModel::writeTitle() const {
    const std::size_t count = checkedCount();
    if (count == 0) return "Write Tags";
    return "Write " + text::counted(static_cast<std::int64_t>(count), "Tag", "Tags");
}

bool ReviewModel::canWrite() const { return checkedCount() > 0; }

std::vector<ReviewModel::Tag> ReviewModel::tagsToWrite() const {
    std::vector<Tag> out;
    for (const Item &item : items_) {
        if (item.checked && item.writable && item.hasValue()) out.push_back({ item.track, formatBpmTag(item.value) });
    }
    return out;
}

JL_COMPONENT_END
