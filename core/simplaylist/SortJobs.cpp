//
//  SortJobs.cpp
//  foo_simplaylist_mac
//

#include "SortJobs.h"

#include <cstdint>
#include <unordered_map>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using SortTicket = GateHeld<std::unique_ptr<SortWork>, QuitGate>;

struct SortJobs::State {
    // A sort whose order is out, as main knows it: its done, which never leaves main, and its work weakly, for an abort. Only
    // the lane's task owns the ticket, and its hop back to main holds none.
    struct Running {
        std::weak_ptr<SortTicket> ticket;
        Done done;
        bool cancelled = false;
    };

    Executor &executor;
    QuitGate &gate;
    const Guarded guarded;
    // One lane for every panel's sorts: the host's format pass and sort are parallel inside, so two at once would only
    // share the cores.
    std::shared_ptr<Lane> lane;
    std::unordered_map<uint64_t, Running> running;
    uint64_t lastId = 0;

    // An abort runs whoever registered for it, synchronously and under its object's mutex, so it goes off main: on main one
    // that blocked would hold the panel up, and at quit hang it ahead of the timed wait.
    void sendAborts(std::vector<std::shared_ptr<SortTicket>> tickets) {
        if (tickets.empty()) return;
        executor.post(Priority::UserInitiated, [tickets = std::move(tickets)] {
            for (const std::shared_ptr<SortTicket> &ticket : tickets) {
                try {
                    ticket->value()->abort();
                } catch (...) {
                }
            }
        });
    }

    // Back on main: the job's done, once, with its order, or with nullopt when it was cancelled, aborted or failed.
    void cameBack(uint64_t id, const SortWork::Order &order) {
        const auto found = running.find(id);
        if (found == running.end()) return;
        const Running sort = std::move(found->second);
        running.erase(found);
        std::optional<std::vector<size_t>> answer;
        if (!sort.cancelled && order) answer = std::move(*order);
        guarded("Header sort", [&] { sort.done(std::move(answer)); });
    }

    void cancel(uint64_t id) {
        const auto found = running.find(id);
        if (found == running.end() || found->second.cancelled) return;
        found->second.cancelled = true;
        std::vector<std::shared_ptr<SortTicket>> tickets;
        if (std::shared_ptr<SortTicket> ticket = found->second.ticket.lock()) tickets.push_back(std::move(ticket));
        sendAborts(std::move(tickets));
    }
};

class SortJobs::Job final : public SortJob {
public:
    Job(std::shared_ptr<State> state, uint64_t id) : m_state(std::move(state)), m_id(id) {}
    // Its done comes from the lane's hop, with nullopt now, never from here.
    void cancel() override { m_state->cancel(m_id); }

private:
    const std::shared_ptr<State> m_state;
    const uint64_t m_id;
};

SortJobs::SortJobs(Executor &executor, QuitGate &gate, Guarded guarded)
    : m_state(new State{executor, gate, std::move(guarded), nullptr, {}, 0}) {}

SortJobPtr SortJobs::start(std::unique_ptr<SortWork> work, Done done) {
    auto ticket = std::make_shared<SortTicket>(m_state->gate, std::move(work));
    if (!*ticket) return nullptr;
    const uint64_t id = ++m_state->lastId;
    m_state->running[id] = {ticket, std::move(done), false};
    if (!m_state->lane) m_state->lane = m_state->executor.makeLane("foo_simplaylist.header_sort", Priority::UserInitiated);
    m_state->lane->post([state = m_state, id, ticket = std::move(ticket)] {
        SortWork::Order order;
        if (!state->gate.isShuttingDown() && !ticket->value()->isAborted()) order = ticket->value()->order();
        // No ticket on the way to main: see QuitGate.h. The place goes with this task, after the order is handed on.
        state->executor.postMain([state, id, order] {
            if (!state->gate.isShuttingDown()) state->cameBack(id, order);
        });
    });
    return std::make_shared<Job>(m_state, id);
}

void SortJobs::stopForQuit() {
    std::vector<std::shared_ptr<SortTicket>> tickets;
    for (auto &[id, sort] : m_state->running) {
        sort.cancelled = true;
        if (std::shared_ptr<SortTicket> ticket = sort.ticket.lock()) tickets.push_back(std::move(ticket));
    }
    // Their hops find the gate closed and run nothing, so what the panels' commands gave goes now, on main.
    m_state->running.clear();
    m_state->sendAborts(std::move(tickets));
}

JL_COMPONENT_END
