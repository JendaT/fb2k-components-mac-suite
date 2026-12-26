//
//  QuitGate.h
//  foo_simplaylist_mac
//
//  The process's shutdown gate (core/common/ShutdownGate.h) as this folder's classes take it, whatever lock it's built
//  with: the probe's build times it. jl::GateHeld works with this like with the gate itself.
//

#pragma once

#include "common/ShutdownGate.h"

#include <chrono>
#include <memory>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

class QuitGate {
public:
    struct Place {
        virtual ~Place() = default;
    };
    // A place in the gate, or none if it's closed.
    class Entry {
    public:
        explicit Entry(std::unique_ptr<Place> place) : m_place(std::move(place)) {}
        explicit operator bool() const { return m_place != nullptr; }

    private:
        std::unique_ptr<Place> m_place;
    };

    virtual ~QuitGate() = default;
    [[nodiscard]] virtual Entry enter() = 0;
    virtual bool isShuttingDown() const = 0;
    virtual bool hasTimedOut() const = 0;
    // A worker's pause between host calls. True: the gate is closed, and the pause ended with that.
    virtual bool pauseUnlessClosing(std::chrono::duration<double> time) = 0;
};

template <typename Gate>
class QuitGateOf final : public QuitGate {
public:
    explicit QuitGateOf(Gate &gate) : m_gate(gate) {}

    Entry enter() override {
        auto place = std::make_unique<Held>(m_gate);
        if (!place->entry) return Entry(nullptr);
        return Entry(std::move(place));
    }
    bool isShuttingDown() const override { return m_gate.isShuttingDown(); }
    bool hasTimedOut() const override { return m_gate.hasTimedOut(); }
    bool pauseUnlessClosing(std::chrono::duration<double> time) override { return m_gate.pauseUnlessClosing(time); }

private:
    struct Held final : Place {
        explicit Held(Gate &gate) : entry(gate.enter()) {}
        typename Gate::Entry entry;
    };
    Gate &m_gate;
};

JL_COMPONENT_END
