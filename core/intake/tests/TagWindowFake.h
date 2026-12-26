// A tag review window without a window: what it was told to show, and a user's hands.
#pragma once
#include <fstream>
#include <sstream>

#include "common/Json.h"
#include "common/tests/Fakes.h"
#include "intake/IntakeTagWindow.h"

struct TagViewFake final : jl::intake::TagWindowView {
    // Kept by the test, since the window owns its view.
    struct Seen {
        std::weak_ptr<jl::intake::TagWindow> window;
        std::vector<std::string> shown;           // "table", "row <key>", "header", ...
        std::vector<jl::intake::TagPrompt> prompts;
        std::vector<std::function<void(int)>> open;  // prompts not answered yet, when `answer` is below 0
        int answer = 1;                           // the button every prompt gets
        std::string selected;                     // the key of the selected row
        std::string start, typed;                 // the field being typed in: what it showed first, and its text
        int fronts = 0, closes = 0;

        size_t count(const std::string &what) const {
            return static_cast<size_t>(std::count(shown.begin(), shown.end(), what));
        }
    };

    explicit TagViewFake(std::shared_ptr<Seen> seen) : seen_(std::move(seen)) {}

    void showTable() override { seen_->shown.push_back("table"); }
    void showRow(const std::string &key) override { seen_->shown.push_back("row " + key); }
    void showHeader() override { seen_->shown.push_back("header"); }
    void showControls() override { seen_->shown.push_back("controls"); }
    void showFooter() override { seen_->shown.push_back("footer"); }
    void showProgress() override { seen_->shown.push_back("progress"); }
    void showNotice() override { seen_->shown.push_back("notice"); }
    void endTyping(bool keep) override {
        if (const auto w = seen_->window.lock()) w->endTyping(keep, seen_->start, seen_->typed);
    }
    void ask(const jl::intake::TagPrompt &prompt, std::function<void(int)> done) override {
        seen_->prompts.push_back(prompt);
        if (seen_->answer < 0) seen_->open.push_back(std::move(done));
        else done(seen_->answer);
    }
    void bringToFront() override { seen_->fronts++; }
    void close() override {
        seen_->closes++;
        if (const auto w = seen_->window.lock()) w->windowClosed();
    }

private:
    std::shared_ptr<Seen> seen_;
};

inline std::shared_ptr<TagViewFake::Seen> watch(const std::shared_ptr<jl::intake::TagWindow> &window) {
    auto seen = std::make_shared<TagViewFake::Seen>();
    seen->window = window;
    window->setView(std::make_unique<TagViewFake>(seen));
    return seen;
}

// A release of the fixture as the CLI's reply.
inline std::string tagReply(const char *which) {
    std::ifstream in(JL_FIXTURES "/tagwindow/replies.json", std::ios::binary);
    std::stringstream all;
    all << in.rdbuf();
    return "{\"ok\":true,\"data\":" + jl::writeJson(*jl::parseJson(all.str()).value().find(which)) + ",\"errors\":[]}";
}
