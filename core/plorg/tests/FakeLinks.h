//
//  FakeLinks.h
//
//  PlaylistLinks that does nothing: a test overrides what it needs.
//

#pragma once

#include "plorg/LinkModel.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

struct FakeLinks : jl::plorg::PlaylistLinks {
    using Info = jl::plorg::LinkInfo;
    using Lines = jl::plorg::LinkLines;
    using Node = jl::plorg::RemoteNode;
    using Rules = std::vector<jl::plorg::FolderRule>;
    using Start = jl::plorg::LinkStart;

    bool active() override { return true; }
    WhyNot problem() override { return std::nullopt; }
    std::vector<Info> links() override { return {}; }
    Lines waitingLines(const std::string &) override { return std::make_shared<const std::vector<jl::plorg::LinkLine>>(); }
    std::vector<jl::plorg::LinkReviewPtr> reviews() override { return {}; }
    void apply(std::vector<jl::plorg::LinkChoice>, std::function<void(const std::vector<jl::plorg::LinkResult> &)>) override {}
    void skip(const std::string &) override {}
    void checkNow() override {}
    void loadRemote(std::function<void(std::shared_ptr<const Node>, const std::optional<std::string> &)>) override {}
    WhyNot whyNotName(const std::string &) override { return std::nullopt; }
    WhyNot link(const std::string &, const Node &, Start) override { return std::nullopt; }
    WhyNot linkToNew(const std::string &, const std::string &, const std::vector<std::string> &) override { return std::nullopt; }
    WhyNot relink(const std::string &, const Node &, Start) override { return std::nullopt; }
    void unlink(const std::string &) override {}
    void import(const Node &, const std::vector<std::string> &, bool, std::function<void(const std::optional<std::string> &, const std::string &)>) override {}
    std::optional<Rules> savedRules() override { return std::nullopt; }
    void saveRules(const Rules &) override {}
    void suggestRules(std::function<void(const Rules &, const std::optional<std::string> &)>) override {}
};
