#pragma once
#include "spectrogram/tests/PanelScript.h"

// Writes down what a panel draws, in the words of the recorded text, and passes it on to a real canvas if there is one.
JL_COMPONENT_BEGIN(spectrogram)
namespace script {

class NotingCanvas : public Canvas {
public:
    explicit NotingCanvas(Canvas* on = nullptr) : on_(on) {}

    void fill(const Shape& s, const Paint& p, const Shadow* shadow) override {
        if (isBox(s)) {
            const Point corner{s.path[1].c.x, s.path[3].c.y}, opposite{s.path[5].c.x, s.path[7].c.y};   // where the arcs end
            noteBox({corner.x, corner.y, opposite.x - corner.x, opposite.y - corner.y}, s.path[0].a.x - corner.x);
        }
        else note("  another fill");
        if (on_) on_->fill(s, p, shadow);
    }
    void stroke(const Shape& s, const Paint& p, const Stroke& how, const Shadow* shadow) override {
        if (s.kind == Shape::Kind::Path && s.path.size() == 2) noteLine(s.path[0].a, s.path[1].a);
        else if (isBox(s)) readout_ = 1;     // the box's border: its two texts follow
        else note("  another stroke");
        if (on_) on_->stroke(s, p, how, shadow);
    }
    void gradient(const Gradient& g) override {
        const bool upward = !g.radial && g.from == Point{clip_.x, clip_.y} && g.to == Point{clip_.x, clip_.bottom()};
        noteBar(clip_, upward ? 90 : -1, g.stops.size(), g.stops.front().second, g.stops.back().second);
        if (on_) on_->gradient(g);
    }
    void text(std::string_view s, Point corner, const Font& font, const Paint& p) override {
        if (readout_ == 1) {
            first_ = s;
            at_ = corner;
            readout_ = 2;
        } else if (readout_ == 2) {
            noteReadout(first_ + std::string(s), at_);
            const Point after{at_.x + textSize(first_.size(), font.size).w, at_.y};
            if (!(corner == after)) note("  the note is not at the number's end");
            readout_ = 0;
        } else {
            noteText(std::string(s), corner, font.size, std::get<Colour>(p.source));
        }
        if (on_) on_->text(s, corner, font, p);
    }
    void pushClip(const Shape& s) override {
        clip_ = s.rect;
        if (on_) on_->pushClip(s);
    }
    void pushOffset(Point by) override {
        note("  an offset");
        if (on_) on_->pushOffset(by);
    }
    void pop() override {
        if (on_) on_->pop();
    }

private:
    static bool isBox(const Shape& s) { return s.kind == Shape::Kind::Path && s.path.size() == 9; }

    Canvas* const on_;
    Rect clip_;
    int readout_ = 0;
    std::string first_;
    Point at_;
};

} // namespace script
JL_COMPONENT_END
