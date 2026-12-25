#pragma once
#include <algorithm>
#include <cassert>
#include <deque>
#include <map>
#include <mutex>
#include <set>
#include <thread>
#include "common/Drawing.h"
#include "common/Files.h"
#include "common/Http.h"
#include "common/Path.h"
#include "common/Process.h"
#include "common/QueuedLane.h"
#include "common/Settings.h"
#include "common/Text.h"
JL_BEGIN
// Stand-ins for the platform in tests. ManualClock and ManualExecutor are for the test's own thread. The others may be
// called from any.

class ManualClock final : public Clock {
public:
    explicit ManualClock(WallTime start = WallTime(std::chrono::days(20000))) : wall_(start) {}   // 2024-10-04
    WallTime wall() const override { return wall_; }
    MonoTime awake() const override { return awake_; }
    MonoTime continuous() const override { return continuous_; }
    void advance(MonoTime by) { awake_ += by; sleep(by); }
    void sleep(MonoTime by) { continuous_ += by; wall_ += std::chrono::duration_cast<WallTime::duration>(by); }   // the computer is asleep
    void setWall(WallTime t) { wall_ = t; }                        // the user sets the clock
private:
    WallTime wall_;
    MonoTime awake_ = std::chrono::hours(1), continuous_ = std::chrono::hours(2);   // apart, so a mix-up shows
};

// Nothing runs by itself: the test says when the main thread, a lane or the workers get their turn. Lanes keep the same
// rules as the real ones, through QueuedLane. What would block for ever stops the test.
class ManualExecutor final : public Executor {
public:
    explicit ManualExecutor(std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>()) : s_(std::make_shared<State>()) { s_->clock = std::move(clock); }

    ManualClock& clock() { return *s_->clock; }
    // What is posted to the main thread, and what that posts there.
    void runMain() { drain(s_->main, false); }
    // The same for each lane of that name. They have to exist.
    void runLane(const std::string& name) {
        bool found = false;
        for (std::size_t i = 0; i < s_->lanes.size(); ++i) {
            if (s_->lanes[i]->name != name) continue;
            found = true;
            if (!s_->lanes[i]->stalled) drain(s_->lanes[i]->starts, true);
        }
        assert(found);
        (void)found;
    }
    // Tasks given to post().
    void runWorkers() { drain(s_->workers, true); }
    // Everything, until nobody has anything left. Time stands still.
    void runAll() {
        for (int round = 0; ; ++round) {
            assert(round < kTooMany);
            bool any = !s_->main.empty() || !s_->workers.empty();
            runMain();
            runWorkers();
            for (std::size_t i = 0; i < s_->lanes.size(); ++i) {
                Box& box = *s_->lanes[i];
                if (box.stalled || box.starts.empty()) continue;
                any = true;
                drain(box.starts, true);
            }
            if (!any) return;
        }
    }
    // Time goes on step by step. The main thread is awake: it does what is posted and each timer in its turn. A delayed
    // task of a lane only joins its lane.
    void advance(Millis by) {
        runMain();
        const MonoTime end = s_->clock->awake() + by;
        while (const std::optional<MonoTime> wait = s_->untilNext()) {
            if (s_->clock->awake() + *wait > end) break;
            s_->clock->advance(*wait);
            s_->fireDue();
            runMain();
        }
        s_->clock->advance(end - s_->clock->awake());
    }
    // The computer sleeps: only atWall timers are due after it.
    void sleep(Millis by) { s_->clock->sleep(by); advance(Millis(0)); }
    // A menu is open or the mouse drags a control. Timers with WhileTracking::Wait that came due fire at the next advance.
    void setTracking(bool on) { s_->tracking = on; }
    // The lane's worker is stuck in a task: runLane and runAll pass it over, waitIdle runs out of time.
    void stallLane(const std::string& name, bool on) { for (auto& box : s_->lanes) if (box->name == name) box->stalled = on; }

    bool onMain() const override { return !s_->onWorker && std::this_thread::get_id() == s_->thread; }
    void postMain(Task t) override { s_->main.push_back(std::move(t)); }
    void post(Priority, Task t) override { s_->workers.push_back(std::move(t)); }
    std::shared_ptr<Lane> makeLane(std::string name, Priority, int width = 1) override {
        auto box = std::make_shared<Box>();
        box->name = std::move(name);
        s_->lanes.push_back(box);
        return std::make_shared<FakeLane>(s_, box, width);
    }
    TimerToken after(Millis delay, Task onMain, WhileTracking w = WhileTracking::Fire) override {
        return s_->add({.due = s_->clock->awake() + std::max(delay, Millis(0)), .tracking = w}, std::move(onMain));
    }
    TimerToken every(Millis interval, Millis, Task onMain, WhileTracking w = WhileTracking::Fire) override {
        interval = std::max(interval, Millis(1));
        return s_->add({.due = s_->clock->awake() + interval, .interval = interval, .tracking = w}, std::move(onMain));
    }
    TimerToken atWall(WallTime when, Task onMain) override { return s_->add({.wall = when}, std::move(onMain)); }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) override { for (std::size_t i = 0; i < n; ++i) body(i); }

private:
    static constexpr int kTooMany = 1000000;                       // tasks that keep posting themselves

    struct Timer {
        MonoTime due{}; std::optional<WallTime> wall = {}; std::optional<Millis> interval = {};
        WhileTracking tracking = WhileTracking::Fire; bool lane = false, posted = false; std::shared_ptr<Task> task = {};
    };
    struct Box { std::string name; std::deque<Task> starts; bool stalled = false; };
    struct State : std::enable_shared_from_this<State> {
        std::shared_ptr<ManualClock> clock;
        std::thread::id thread = std::this_thread::get_id();
        std::deque<Task> main, workers;
        std::vector<std::shared_ptr<Box>> lanes;
        std::map<std::uint64_t, Timer> timers;
        std::uint64_t lastTimer = 0;
        bool tracking = false, onWorker = false;

        // Nothing for a timer that is posted already or has to wait for the mouse.
        std::optional<MonoTime> untilDue(const Timer& t) const {
            if (t.posted || (tracking && t.tracking == WhileTracking::Wait)) return std::nullopt;
            if (!t.wall) return std::max(t.due - clock->awake(), MonoTime(0));
            if (*t.wall <= clock->wall()) return MonoTime(0);      // compared first: the difference of far times would overflow
            return std::chrono::duration_cast<MonoTime>(std::min<WallTime::duration>(*t.wall - clock->wall(), std::chrono::years(100)));
        }
        std::optional<MonoTime> untilNext() const {
            std::optional<MonoTime> least;
            for (const auto& [id, t] : timers) if (const auto left = untilDue(t); left && (!least || *left < *least)) least = left;
            return least;
        }
        // In the order they came due, and of equal ones the older first.
        void fireDue() {
            std::vector<std::pair<MonoTime, std::uint64_t>> now;
            for (const auto& [id, t] : timers) if (untilDue(t) == MonoTime(0)) now.push_back({t.wall ? clock->awake() : t.due, id});
            std::ranges::sort(now);
            for (const auto& [due, id] : now) fire(id);
        }
        void fire(std::uint64_t id) {
            const auto it = timers.find(id);
            if (it == timers.end()) return;
            Timer& t = it->second;
            if (t.lane) {
                const std::shared_ptr<Task> task = t.task;
                timers.erase(it);
                (*task)();
                return;
            }
            // Missed turns aren't made up for, and the next one stays on the schedule.
            if (t.interval) t.due += *t.interval * ((clock->awake() - t.due) / *t.interval + 1);
            t.posted = true;
            main.push_back([this, id] {
                const auto found = timers.find(id);
                if (found == timers.end()) return;                 // cancelled
                found->second.posted = false;
                const std::shared_ptr<Task> task = found->second.task;
                if (!found->second.interval) timers.erase(found);
                (*task)();
            });
        }
        TimerToken add(Timer t, Task task) {
            t.task = std::make_shared<Task>(std::move(task));
            const std::uint64_t id = ++lastTimer;
            timers.emplace(id, std::move(t));
            return TimerToken([weak = weak_from_this(), id] {
                const auto state = weak.lock();
                if (!state) return;
                const auto gone = state->timers.extract(id);       // the captures go once the map is in order again
            });
        }
    };
    struct Host final : LaneHost {
        Host(std::weak_ptr<State> s, std::shared_ptr<Box> b) : state(std::move(s)), box(std::move(b)) {}
        void start(Task t) override { box->starts.push_back(std::move(t)); }
        TimerToken timer(Millis delay, Task fired) override {
            const auto s = state.lock();
            if (!s) return {};
            return s->add({.due = s->clock->awake() + std::max(delay, Millis(0)), .lane = true}, std::move(fired));
        }
        // The lane gets its turn first, since nobody else would give it one.
        void sync(const Task& body) override { if (const auto s = state.lock()) drain(*s, box->starts, true); body(); }
        std::weak_ptr<State> state;
        std::shared_ptr<Box> box;
    };
    struct FakeLane final : Lane {
        FakeLane(std::shared_ptr<State> s, std::shared_ptr<Box> b, int width) : state(std::move(s)), box(b), lane(std::make_unique<Host>(state, b), width) {}
        void post(Task t) override { lane.post(std::move(t)); }
        void runAndWait(Task t) override { assert(!suspended && !box->stalled); lane.runAndWait(std::move(t)); }
        TimerToken after(Millis delay, Task t) override { return lane.after(delay, std::move(t)); }
        void dropPending() override { lane.dropPending(); }
        void suspend() override { suspended = true; lane.suspend(); }
        void resume() override { suspended = false; lane.resume(); }
        // Waiting gives the lane its turn. If that isn't enough, the time passes.
        bool waitIdle(Millis limit) override {
            if (!box->stalled) {
                drain(*state, box->starts, true);
                if (lane.waitIdle(Millis(0))) return true;
            }
            state->clock->advance(limit);
            return false;
        }
        std::shared_ptr<State> state;
        std::shared_ptr<Box> box;
        QueuedLane lane;
        bool suspended = false;
    };
    static void drain(State& s, std::deque<Task>& tasks, bool worker) {
        const bool outer = std::exchange(s.onWorker, worker);
        for (int n = 0; !tasks.empty(); ++n) {
            assert(n < kTooMany);
            const Task t = std::move(tasks.front());
            tasks.pop_front();
            t();
        }
        s.onWorker = outer;
    }
    void drain(std::deque<Task>& tasks, bool worker) { drain(*s_, tasks, worker); }

    std::shared_ptr<State> s_;
};

// A disk in memory. Paths are absolute with "/", compared byte by byte; "/" exists. As on a real one, a file needs its folder.
// With Style::Windows "\\" is "/" too, and "C:\\a" is a path. A drive's paths are given back with "\\", others with "/" as ever.
class MemoryFiles final : public Files {
public:
    explicit MemoryFiles(std::shared_ptr<const Clock> clock = nullptr, path::Style style = path::kNative) : clock_(std::move(clock)), windows_(style == path::Style::Windows) { nodes_["/"].info = info(FileInfo::Type::Folder); }

    // Setting up: makes the folders above, and never fails.
    void addFile(const std::string& path, ByteView data) { Lock l(mutex_); addParents(path); Node& n = nodes_[clean(path)]; n.info = info(FileInfo::Type::File); set(n, data); }
    void addFile(const std::string& path, std::string_view text) { addFile(path, ByteView(reinterpret_cast<const std::uint8_t*>(text.data()), text.size())); }
    void addFolder(const std::string& path) { Lock l(mutex_); addParents(path); nodes_.try_emplace(clean(path)).first->second.info = info(FileInfo::Type::Folder); }
    void addLink(const std::string& path, const std::string& target) { Lock l(mutex_); addParents(path); Node& n = nodes_[clean(path)]; n.info = info(FileInfo::Type::Link); n.target = target; }
    // Changes what stat and list tell of an existing file: readOnly, hidden, volume. A read-only one refuses writes.
    void setInfo(const std::string& path, const std::function<void(FileInfo&)>& change) { Lock l(mutex_); change(nodes_.at(clean(path)).info); }

    void setExecutable(const std::string& path) { Lock l(mutex_); nodes_.at(clean(path)).executable = true; }

    // The nth call from now fails with this error and changes nothing; 1 is the next one.
    void failCall(int n, Error error = {ErrorKind::Failed, 0, "made to fail"}) { Lock l(mutex_); failures_[calls_ + n] = std::move(error); }
    // The share that holds this folder has gone, or is back. Its contents stay.
    void setUnreachable(const std::string& folder, bool on) { Lock l(mutex_); if (on) gone_.insert(clean(folder)); else gone_.erase(clean(folder)); }
    void setFreeSpace(std::uint64_t bytes) { Lock l(mutex_); free_ = bytes; }   // writes don't use it up; one larger than it fails
    int calls() const { Lock l(mutex_); return calls_; }

    // Looking on, without counting as a call.
    std::optional<std::string> textAt(const std::string& path) const { Lock l(mutex_); const Node* n = get(clean(path)); if (!n || n->info.type != FileInfo::Type::File) return std::nullopt; return std::string(n->data.begin(), n->data.end()); }
    bool exists(const std::string& path) const { Lock l(mutex_); return get(clean(path)) != nullptr; }
    bool isPrivate(const std::string& path) const { Lock l(mutex_); const Node* n = get(clean(path)); return n && n->privateToUser; }
    std::vector<std::string> paths() const { Lock l(mutex_); std::vector<std::string> out; for (const auto& [p, n] : nodes_) if (p != "/") out.push_back(shown(p)); return out; }
    bool wasFlushed(const std::string& path) const { Lock l(mutex_); const Node* n = get(clean(path)); return n && n->flushed; }   // whether its contents were written with WriteOptions::flush

    Result<Bytes> read(const std::string& path, std::uint64_t maxBytes = UINT64_MAX) override {
        Lock l(mutex_);
        const auto f = open(path);
        if (!f) return f.error();
        if (f.value()->data.size() > maxBytes) return Error{ErrorKind::TooLarge, 0, path};
        return f.value()->data;
    }
    Result<Bytes> readRange(const std::string& path, std::uint64_t offset, std::size_t length) override {
        Lock l(mutex_);
        const auto f = open(path);
        if (!f) return f.error();
        const Bytes& d = f.value()->data;
        const std::size_t from = static_cast<std::size_t>(std::min<std::uint64_t>(offset, d.size())), n = std::min(length, d.size() - from);
        const auto begin = d.begin() + static_cast<std::ptrdiff_t>(from);
        return Bytes(begin, begin + static_cast<std::ptrdiff_t>(n));
    }
    Status write(const std::string& path, ByteView data, const WriteOptions& options = {}) override {
        Lock l(mutex_);
        const auto p = place(path);
        if (!p) return p.error();
        Node* n = get(p.value());
        if (n && options.createNew) return Error{ErrorKind::Exists, 0, path};
        if (n && n->info.type != FileInfo::Type::File) return Error{ErrorKind::Failed, 0, path + " is a folder"};
        if (n && n->info.readOnly) return Error{ErrorKind::Denied, 0, path};
        if (data.size() > free_) return Error{ErrorKind::NoSpace, 0, path};
        if (!n) { n = &nodes_[p.value()]; n->info = info(FileInfo::Type::File); }
        set(*n, data);
        n->privateToUser = options.privateToUser;
        n->flushed = options.flush;
        n->info.modified = options.modified.value_or(now());
        return std::monostate{};
    }
    Status append(const std::string& path, ByteView data) override {
        Lock l(mutex_);
        const auto p = place(path);
        if (!p) return p.error();
        if (!get(p.value())) nodes_[p.value()].info = info(FileInfo::Type::File);
        return change(p.value(), get(p.value())->data.size(), data);
    }
    Status writeAt(const std::string& path, std::uint64_t offset, ByteView data) override {
        Lock l(mutex_);
        const auto p = place(path);
        if (!p) return p.error();
        if (!get(p.value())) return Error{ErrorKind::NotFound, 0, path};
        return change(p.value(), offset, data);
    }
    Result<FileInfo> stat(const std::string& path, bool followLink = true) override {
        Lock l(mutex_);
        const auto p = find(path, followLink);
        if (!p) return p.error();
        return get(p.value())->info;
    }
    Result<std::string> linkTarget(const std::string& path) override {
        Lock l(mutex_);
        const auto p = find(path, false);
        if (!p) return p.error();
        if (get(p.value())->info.type != FileInfo::Type::Link) return Error{ErrorKind::Failed, 0, path + " is no link"};
        return get(p.value())->target;
    }
    Result<std::vector<FolderEntry>> list(const std::string& folder) override {
        Lock l(mutex_);
        const auto p = find(folder, true);
        if (!p) return p.error();
        if (get(p.value())->info.type != FileInfo::Type::Folder) return Error{ErrorKind::Failed, 0, folder + " is no folder"};
        std::vector<FolderEntry> out;
        for (const std::string& c : children(p.value())) out.push_back({c.substr(c.rfind('/') + 1), nodes_.at(c).info});
        std::ranges::reverse(out);                                 // a caller that needs an order has to sort
        return out;
    }
    bool isExecutable(const std::string& path) override {
        const std::string_view extension = path::extension(path, path::Style::Windows);
        Lock l(mutex_);
        const auto p = find(path, true);
        if (!p || get(p.value())->info.type != FileInfo::Type::File) return false;
        return get(p.value())->executable || (windows_ && (text::equalsAsciiCase(extension, "exe") || text::equalsAsciiCase(extension, "com")));
    }
    Status makeFolder(const std::string& path, bool parents, bool privateToUser = false) override {
        Lock l(mutex_);
        if (const auto e = called(path)) return *e;
        std::string at = "/";
        const std::string whole = clean(path);
        for (std::size_t from = 1; from <= whole.size() && whole != "/";) {
            const std::size_t slash = std::min(whole.find('/', from), whole.size());
            const bool last = slash == whole.size();
            const auto next = resolve(child(at, whole.substr(from, slash - from)), true);
            if (!next) return next.error();
            if (const Node* n = get(next.value())) {
                if (n->info.type != FileInfo::Type::Folder || (last && !parents)) return Error{ErrorKind::Exists, 0, path};
            } else {
                if (!last && !parents) return Error{ErrorKind::NotFound, 0, path};
                Node& made = nodes_[next.value()];
                made.info = info(FileInfo::Type::Folder);
                made.privateToUser = privateToUser;
            }
            at = next.value();
            from = slash + 1;
        }
        return std::monostate{};
    }
    Status rename(const std::string& from, const std::string& to, bool replace) override { Lock l(mutex_); return move(from, to, replace, false); }
    Status replaceFile(const std::string& from, const std::string& to) override { Lock l(mutex_); return move(from, to, true, true); }
    Status copy(const std::string& from, const std::string& to) override {
        Lock l(mutex_);
        const auto a = find(from, true);
        if (!a) return a.error();
        const auto b = resolve(clean(to), false);
        if (!b) return b.error();
        if (const auto bad = noParent(b.value())) return *bad;
        if (get(b.value())) return Error{ErrorKind::Exists, 0, to};
        if (within(b.value(), a.value())) return Error{ErrorKind::Failed, 0, to + " is inside " + from};
        for (const std::string& p : tree(a.value())) {
            Node n = nodes_.at(p);
            n.info.id = ++lastId_;
            n.flushed = false;
            nodes_[b.value() + p.substr(a.value().size())] = std::move(n);
        }
        return std::monostate{};
    }
    Status remove(const std::string& path) override {
        Lock l(mutex_);
        const auto p = find(path, false);
        if (!p) return p.error();
        if (isTop(p.value()) || !children(p.value()).empty()) return Error{ErrorKind::Failed, 0, path + " isn't empty"};
        nodes_.erase(p.value());
        return std::monostate{};
    }
    Status removeTree(const std::string& path) override {
        Lock l(mutex_);
        const auto p = find(path, false);
        if (!p) return p.error();
        if (isTop(p.value())) return Error{ErrorKind::Denied, 0, path};
        for (const std::string& each : tree(p.value())) nodes_.erase(each);
        return std::monostate{};
    }
    Status setModified(const std::string& path, WallTime t) override {
        Lock l(mutex_);
        const auto p = find(path, true);
        if (!p) return p.error();
        get(p.value())->info.modified = t;
        return std::monostate{};
    }
    Result<std::uint64_t> freeSpace(const std::string& path) override {
        Lock l(mutex_);
        const auto p = find(path, true);
        if (!p) return p.error();
        return free_;
    }
    Result<std::string> realPath(const std::string& path) override { Lock l(mutex_); auto p = find(path, true); if (p) p.value() = shown(std::move(p.value())); return p; }

private:
    struct Node { FileInfo info; Bytes data; std::string target; bool privateToUser = false, flushed = false, executable = false; };
    using Lock = std::lock_guard<std::mutex>;

    Status move(const std::string& from, const std::string& to, bool replace, bool overReadOnly) {
        const auto a = find(from, false);
        if (!a) return a.error();
        const auto b = resolve(clean(to), false);
        if (!b) return b.error();
        if (a.value() == b.value()) return std::monostate{};
        if (const auto bad = noParent(b.value())) return *bad;
        if (within(b.value(), a.value())) return Error{ErrorKind::Failed, 0, to + " is inside " + from};
        if (const Node* old = get(b.value())) {
            if (!replace) return Error{ErrorKind::Exists, 0, to};
            const bool folder = old->info.type == FileInfo::Type::Folder;
            if (folder != (get(a.value())->info.type == FileInfo::Type::Folder)) return Error{ErrorKind::Failed, 0, to + " is of another kind"};
            if (folder && !children(b.value()).empty()) return Error{ErrorKind::Exists, 0, to + " isn't empty"};
            if (old->info.type == FileInfo::Type::File && old->info.readOnly && !overReadOnly) return Error{ErrorKind::Denied, 0, to};
            nodes_.erase(b.value());
        }
        std::map<std::string, Node> moved;
        for (const std::string& p : tree(a.value())) moved.emplace(b.value() + p.substr(a.value().size()), std::move(nodes_.extract(p).mapped()));
        nodes_.merge(moved);
        return std::monostate{};
    }

    static bool isDrive(std::string_view p) { return p.size() >= 2 && p[1] == ':' && (p.size() == 2 || p[2] == '/'); }
    bool isTop(const std::string& p) const { return p == "/" || (windows_ && p.size() == 3 && isDrive(std::string_view(p).substr(1))); }
    bool isAbsolute(const std::string& p) const { return p.starts_with('/') || (windows_ && path::isAbsolute(p, path::Style::Windows)); }
    std::string shown(std::string p) const {
        if (!windows_ || !isDrive(std::string_view(p).substr(1))) return p;
        p.erase(0, 1);
        std::ranges::replace(p, '/', '\\');
        return p.size() == 2 ? p + '\\' : p;
    }
    // Inside, a path has "/", no "." or ".." and no slash at the end, and a drive is a folder: "/C:/a".
    std::string clean(std::string path) const {
        if (windows_) {
            std::ranges::replace(path, '\\', '/');
            if (isDrive(path)) path.insert(path.begin(), '/');
        }
        assert(path.starts_with('/'));
        std::vector<std::string> parts;
        for (std::size_t from = 1; from <= path.size();) {
            const std::size_t slash = std::min(path.find('/', from), path.size());
            const std::string part = path.substr(from, slash - from);
            if (part == "..") { if (!parts.empty()) parts.pop_back(); }
            else if (!part.empty() && part != ".") parts.push_back(part);
            from = slash + 1;
        }
        std::string out;
        for (const std::string& p : parts) out += '/' + p;
        return out.empty() ? "/" : out;
    }
    static std::string child(const std::string& folder, const std::string& name) { return folder == "/" ? '/' + name : folder + '/' + name; }
    static std::string parentOf(const std::string& path) { const std::size_t slash = path.rfind('/'); return slash == 0 ? "/" : path.substr(0, slash); }
    static bool within(const std::string& path, const std::string& folder) { return folder == "/" || path == folder || path.starts_with(folder + '/'); }

    WallTime now() const { return clock_ ? clock_->wall() : WallTime{}; }
    FileInfo info(FileInfo::Type type) { FileInfo i; i.type = type; i.modified = now(); i.volume = 1; i.id = ++lastId_; return i; }
    static void sized(Node& n) { n.info.size = n.data.size(); n.info.allocated = (n.info.size + 4095) / 4096 * 4096; }
    static void set(Node& n, ByteView data) { n.data.assign(data.begin(), data.end()); n.flushed = false; sized(n); }
    void addParents(const std::string& path) { for (std::string p = parentOf(clean(path)); !get(p); p = parentOf(p)) nodes_[p].info = info(FileInfo::Type::Folder); }
    Node* get(const std::string& p) { const auto it = nodes_.find(p); return it == nodes_.end() ? nullptr : &it->second; }
    const Node* get(const std::string& p) const { const auto it = nodes_.find(p); return it == nodes_.end() ? nullptr : &it->second; }
    std::vector<std::string> tree(const std::string& root) const { std::vector<std::string> out; for (const auto& [p, n] : nodes_) if (within(p, root)) out.push_back(p); return out; }
    std::vector<std::string> children(const std::string& folder) const { std::vector<std::string> out; for (const auto& [p, n] : nodes_) if (p != "/" && parentOf(p) == folder) out.push_back(p); return out; }

    // Counts the call and gives the failure ordered for it.
    std::optional<Error> called(const std::string& path) {
        if (const auto it = failures_.find(++calls_); it != failures_.end()) return it->second;
        const std::string p = clean(path);
        for (const std::string& g : gone_) if (within(p, g)) return Error{ErrorKind::Unreachable, 0, path};
        return std::nullopt;
    }
    // The path without links. What it names needn't exist.
    Result<std::string> resolve(const std::string& path, bool last) const {
        std::string at = "/", rest = path;
        for (int links = 0; rest != "/" && !rest.empty();) {
            const std::size_t slash = std::min(rest.find('/', 1), rest.size());
            const std::string next = child(at, rest.substr(1, slash - 1));
            rest = rest.substr(slash);
            const Node* n = get(next);
            if (n && n->info.type == FileInfo::Type::Link && (last || !rest.empty())) {
                if (++links > 32) return Error{ErrorKind::Failed, 0, path + ": too many links"};
                const std::string target = clean(isAbsolute(n->target) ? n->target : at + '/' + n->target);
                rest = target == "/" ? rest : target + rest;
                at = "/";
                continue;
            }
            at = next;
        }
        for (const std::string& g : gone_) if (within(at, g)) return Error{ErrorKind::Unreachable, 0, path};
        return at;
    }
    std::optional<Error> noParent(const std::string& p) const {
        const Node* folder = get(parentOf(p));
        if (folder && folder->info.type == FileInfo::Type::Folder) return std::nullopt;
        return Error{ErrorKind::NotFound, 0, parentOf(p)};
    }
    // Where a call on this path would act: something that exists.
    Result<std::string> find(const std::string& path, bool followLink) {
        if (const auto e = called(path)) return *e;
        const auto p = resolve(clean(path), followLink);
        if (p && !get(p.value())) return Error{ErrorKind::NotFound, 0, path};
        return p;
    }
    // The same for something that may still have to be made.
    Result<std::string> place(const std::string& path) {
        if (const auto e = called(path)) return *e;
        const auto p = resolve(clean(path), true);
        if (p) if (const auto bad = noParent(p.value())) return *bad;
        return p;
    }
    Result<const Node*> open(const std::string& path) {
        const auto p = find(path, true);
        if (!p) return p.error();
        const Node* n = get(p.value());
        if (n->info.type != FileInfo::Type::File) return Error{ErrorKind::Failed, 0, path + " is a folder"};
        return n;
    }
    Status change(const std::string& p, std::uint64_t offset, ByteView data) {
        Node& n = nodes_.at(p);
        if (n.info.type != FileInfo::Type::File) return Error{ErrorKind::Failed, 0, p + " is a folder"};
        if (n.info.readOnly) return Error{ErrorKind::Denied, 0, p};
        if (data.size() > free_) return Error{ErrorKind::NoSpace, 0, p};
        const std::size_t from = static_cast<std::size_t>(offset);
        if (n.data.size() < from + data.size()) n.data.resize(from + data.size());
        std::ranges::copy(data, n.data.begin() + static_cast<std::ptrdiff_t>(from));
        n.flushed = false;
        sized(n);
        n.info.modified = now();
        return std::monostate{};
    }

    mutable std::mutex mutex_;
    std::shared_ptr<const Clock> clock_;
    const bool windows_;
    std::map<std::string, Node> nodes_;
    std::map<int, Error> failures_;
    std::set<std::string> gone_;
    std::uint64_t free_ = UINT64_MAX, lastId_ = 0;
    int calls_ = 0;
};

// A server in the test: `answer` gives the response to each request. send() only records; deliver() answers. Redirects
// are the answer's business.
class FakeHttp final : public HttpClient {
public:
    using Answer = std::function<Result<HttpResponse>(const HttpRequest&)>;
    explicit FakeHttp(Answer answer = [](const HttpRequest&) { return Result<HttpResponse>(HttpResponse{.status = 404}); }) : answer_(std::move(answer)) {}
    static HttpResponse text(int status, std::string_view body) { return {.status = status, .headers = {}, .finalUrl = {}, .body = Bytes(body.begin(), body.end())}; }

    void setAnswer(Answer answer) { Lock l(mutex_); answer_ = std::move(answer); }
    std::vector<HttpRequest> requests() const { Lock l(mutex_); return requests_; }   // all so far, sendAndWait's too
    std::size_t waiting() const { Lock l(mutex_); return waiting_.size(); }
    // Answers the request that has waited longest, or the nth of those waiting. False: there is none.
    bool deliver(std::size_t n = 0) {
        std::unique_lock l(mutex_);
        if (n >= waiting_.size()) return false;
        Waiting w = std::move(waiting_[n]);
        waiting_.erase(waiting_.begin() + static_cast<std::ptrdiff_t>(n));
        l.unlock();
        w.done(respond(w.request, [&w] { return w.cancel.cancelled(); }));
        return true;
    }
    void deliverAll() { while (deliver()) {} }                     // also what the answers cause to be sent

    void send(HttpRequest request, CancelToken cancel, HttpDone done) override {
        Lock l(mutex_);
        requests_.push_back(request);
        waiting_.push_back({std::move(request), std::move(cancel), std::move(done)});
    }
    Result<HttpResponse> sendAndWait(HttpRequest request, const std::function<bool()>& aborted) override {
        { Lock l(mutex_); requests_.push_back(request); }
        return respond(request, aborted);
    }

private:
    using Lock = std::lock_guard<std::mutex>;
    struct Waiting { HttpRequest request; CancelToken cancel; HttpDone done; };
    Result<HttpResponse> respond(const HttpRequest& request, const std::function<bool()>& stopped) {
        const Error cancelled{ErrorKind::Cancelled, 0, shownAddress(request.url)};
        if (stopped && stopped()) return cancelled;
        Answer answer;
        { Lock l(mutex_); answer = answer_; }
        Result<HttpResponse> r = answer(request);
        if (stopped && stopped()) return cancelled;
        if (!r) return r;
        HttpResponse& response = r.value();
        if (response.finalUrl.empty()) response.finalUrl = request.url;
        if (response.body.size() > request.maxBytes) return Error{ErrorKind::TooLarge, 0, shownAddress(request.url)};
        if (request.progress) request.progress(response.body.size(), response.body.size());
        if (request.sink) {
            if (!response.body.empty() && !request.sink(response.body)) return cancelled;
            response.body.clear();
        }
        return r;
    }
    mutable std::mutex mutex_;
    Answer answer_;
    std::vector<HttpRequest> requests_;
    std::vector<Waiting> waiting_;
};

// A keychain in memory.
class MemorySecrets final : public SecretStore {
public:
    Result<std::string> load(const std::string& name) override {
        Lock l(mutex_);
        if (const auto e = refused(name)) return *e;
        const auto it = held_.find(name);
        if (it == held_.end()) return Error{ErrorKind::NotFound, 0, name};
        return it->second;
    }
    Status save(const std::string& name, const std::string& secret) override {
        Lock l(mutex_);
        if (const auto e = refused(name)) return *e;
        if (secret.empty()) held_.erase(name); else held_[name] = secret;
        return std::monostate{};
    }
    Status erase(const std::string& name) override { return save(name, {}); }
    void setLocked(bool on) { Lock l(mutex_); locked_ = on; }      // everything is Denied; what it holds stays
private:
    using Lock = std::lock_guard<std::mutex>;
    std::optional<Error> refused(const std::string& name) const {
        if (name.empty()) return Error{ErrorKind::Malformed, 0, "a secret without a name"};
        if (locked_) return Error{ErrorKind::Denied, 0, name};
        return std::nullopt;
    }
    std::mutex mutex_;
    std::map<std::string, std::string> held_;
    bool locked_ = false;
};

// Always the same distance from UTC. Dates are shown as 2024-02-29.
struct FixedCalendar final : LocalCalendar {
    explicit FixedCalendar(std::chrono::seconds east = {}) : offset(east) {}
    std::chrono::seconds offset;
    CivilTime local(WallTime t) const override { return utcCivil(t + offset); }
    WallTime startOfDay(Date d) const override { return fromUtc({d}) - offset; }
    std::string displayDate(WallTime t) const override { return iso8601(t + offset).substr(0, 10); }
};

// Programs that do what the test says. Limits of time are the test's business: it ends the program with timedOut.
class FakeProcesses final : public Processes {
public:
    class Program final : public RunningProcess {
    public:
        const ProcessSpec& spec() const { return spec_; }
        bool running() const { Lock l(mutex_); return running_; }
        bool terminated() const { Lock l(mutex_); return terminated_; }   // asked to stop; it still runs until finish()
        // A line on standard output, without its line end.
        void print(std::string_view line) {
            {
                Lock l(mutex_);
                assert(running_);
                const std::string whole = std::string(line) + '\n';
                output_ += whole.substr(0, spec_.maxOutput - output_.size());
                truncated_ = truncated_ || output_.size() == spec_.maxOutput;
            }
            if (spec_.onLine) spec_.onLine(line);
        }
        // What was printed comes first in the output.
        void finish(ProcessResult result = {}) {
            {
                Lock l(mutex_);
                assert(running_);
                running_ = false;
                result.output = output_ + result.output;
                result.truncated = result.truncated || truncated_;
            }
            if (const auto done = std::exchange(done_, nullptr)) done(std::move(result));
        }
        ProcessId id() const override { return id_; }
        void terminateTree() override { Lock l(mutex_); terminated_ = true; }
    private:
        friend class FakeProcesses;
        using Lock = std::lock_guard<std::mutex>;
        mutable std::mutex mutex_;
        ProcessSpec spec_; std::function<void(ProcessResult)> done_; ProcessId id_;
        std::string output_;
        bool running_ = true, terminated_ = false, truncated_ = false;
    };

    void install(const std::string& name, const std::string& path) { Lock l(mutex_); programs_[name] = path; }
    void failStart(Error error) { Lock l(mutex_); startError_ = std::move(error); }   // the next start only
    std::vector<std::shared_ptr<Program>> started() const { Lock l(mutex_); return started_; }

    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        Lock l(mutex_);
        if (const auto error = std::exchange(startError_, std::nullopt)) return *error;
        auto p = std::make_shared<Program>();
        p->spec_ = std::move(spec);
        p->done_ = std::move(done);
        p->id_ = {started_.size() + 1000, started_.size() + 1};
        started_.push_back(p);
        return std::shared_ptr<RunningProcess>(p);
    }
    bool isAlive(ProcessId id) override {
        Lock l(mutex_);
        return std::ranges::any_of(started_, [&](const auto& p) { return p->id() == id && p->running(); });
    }
    std::optional<std::string> findProgram(std::string_view name) override {
        Lock l(mutex_);
        const auto it = programs_.find(std::string(name));
        if (it == programs_.end()) return std::nullopt;
        return it->second;
    }

private:
    using Lock = std::lock_guard<std::mutex>;
    mutable std::mutex mutex_;
    std::map<std::string, std::string> programs_;
    std::optional<Error> startError_;
    std::vector<std::shared_ptr<Program>> started_;
};

// Every code point is as wide as every other, in any font.
class FixedTextMeasurer final : public TextMeasurer {
public:
    explicit FixedTextMeasurer(double width, double height = 16) : width_(width), height_(height) {}
    TextMetrics measure(std::string_view text, const Font&) override {
        return {.width = characters(text) * width_, .height = height_, .ascent = height_ * 0.75, .descent = height_ * 0.25, .lineHeight = height_, .capHeight = height_ * 0.5};
    }
    TextSpan span(std::string_view text, const Font&, std::size_t from, std::size_t to) override {
        return {characters(text.substr(0, from)) * width_, characters(text.substr(from, to - from)) * width_};
    }
    std::string truncated(std::string_view text, const Font&, double maxWidth) override {
        text = text.substr(0, text.find('\n'));
        if (characters(text) * width_ <= maxWidth) return std::string(text);
        double room = maxWidth - width_;                           // the ellipsis is one character
        std::size_t end = 0;
        while (room >= width_ && end < text.size()) {
            do ++end; while (end < text.size() && !starts(text[end]));
            room -= width_;
        }
        return std::string(text.substr(0, end)) + "\u2026";
    }
    // Breaks anywhere, not only between words.
    double wrappedHeight(std::string_view text, const Font&, double width, int maxLines) override {
        const int perLine = std::max(1, static_cast<int>(width / width_));
        int lines = 0;
        for (std::size_t from = 0; from <= text.size();) {
            const std::size_t end = std::min(text.find('\n', from), text.size());
            const int n = static_cast<int>(characters(text.substr(from, end - from)));
            lines += std::max(1, (n + perLine - 1) / perLine);
            from = end + 1;
        }
        return (maxLines > 0 ? std::min(lines, maxLines) : lines) * height_;
    }
private:
    static bool starts(char c) { return (static_cast<unsigned char>(c) & 0xC0) != 0x80; }
    static double characters(std::string_view s) { return static_cast<double>(std::ranges::count_if(s, starts)); }
    double width_, height_;
};
JL_END
