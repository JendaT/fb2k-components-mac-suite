#include "common/SourceTypes.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::source_contract;

TEST(numbersThatCrossComponents) {
    CHECK_EQ(jl_kind_bit(jl_kind_track), 1);
    CHECK_EQ(jl_kind_bit(jl_kind_query), 32);
    CHECK_EQ(static_cast<std::uint32_t>(jl_state_loading), 4);
    CHECK_EQ(static_cast<std::uint32_t>(jl_source_timeout), 7);
    CHECK_EQ(static_cast<std::uint32_t>(jl_cap_settings), 8);
    CHECK_EQ(static_cast<std::uint32_t>(jl_entity_unavailable), 2);
    CHECK_EQ(static_cast<std::uint32_t>(jl_relation_artist), 2);
    CHECK_EQ(jl_total_unknown, 0xFFFFFFFFu);
    // Kind, flags, then the fields in the order declared: another build of a component reads them by offset
    CHECK_EQ(offsetof(jl_entity_view, id), 8);
    CHECK_EQ(offsetof(jl_entity_view, subsong), 24);
    CHECK_EQ(offsetof(jl_entity_view, duration), 56);
    CHECK_EQ(offsetof(jl_entity_ref, subsong), 24);
    CHECK_EQ(offsetof(jl_search_query, flags), 16);
}

TEST(kindNames) {
    std::string all;
    for (std::uint32_t k = 0; k <= 6; k++) all += std::string(jl_kind_name(static_cast<jl_entity_kind>(k))) + ",";
    CHECK_EQ(all, "track,album,artist,playlist,mix,query,,");
}

TEST(contract) {
    const Rules rules{jl_kind_bit(jl_kind_track), 10};
    const auto first = [&](const std::vector<Event>& events) {
        const std::vector<Violation> found = violations(events, rules);
        return found.empty() ? std::string("none") : std::string(ruleName(found[0].rule));
    };
    const Event start{EventType::Start, 1}, done{EventType::Done, 1};
    CHECK_EQ(first({start, {EventType::Page, 1, jl_kind_track, 10}, done}), "none");
    CHECK_EQ(first({start}), ruleName(Rule::MissingCompletion));
    CHECK_EQ(first({start, {EventType::Quit}}), "none");
    CHECK_EQ(first({start, done, done}), ruleName(Rule::ExtraCompletion));
    CHECK_EQ(first({start, {EventType::Page, 1, jl_kind_track, 11}, done}), ruleName(Rule::OverLimit));
    CHECK_EQ(first({start, {EventType::Page, 1, jl_kind_album, 1}, done}), ruleName(Rule::KindNotDeclared));
}
