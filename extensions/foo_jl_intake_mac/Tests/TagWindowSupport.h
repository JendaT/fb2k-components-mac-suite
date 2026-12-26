//
//  TagWindowSupport.h
//  foo_jl_intake_mac
//
//  What the tests of the tag review window and of its session say to core's
//  TagWindow and TagSession, in Objective-C: the names are those of the
//  controller from before core had the window, and each only forwards.
//
//  A window made here lives until it has closed.
//

#pragma once

#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include <unistd.h>

#include "../src/Core/IntakeCliMac.h"
#include "../src/Core/IntakeTagChoicesFiles.h"
#include "../src/UI/IntakeTagReviewWindow.h"
#include "Bridge.h"
#include "Services.h"
#include "intake/IntakeTagSession.h"

using IntakeTagRequest = intake::TagRequest;
inline constexpr auto IntakeTagRequestPreview = intake::TagRequest::Preview;
inline constexpr auto IntakeTagRequestAllBetter = intake::TagRequest::AllBetter;
inline constexpr auto IntakeTagRequestApply = intake::TagRequest::Apply;
inline constexpr auto IntakeTagRequestClear = intake::TagRequest::Clear;
inline constexpr auto IntakeTagRequestFinish = intake::TagRequest::Finish;
inline constexpr auto IntakeTagRequestReadAgain = intake::TagRequest::ReadAgain;
inline constexpr auto IntakeTagRequestStop = intake::TagRequest::Stop;
inline constexpr auto IntakeTagRequestReopen = intake::TagRequest::Reopen;
inline constexpr auto IntakeTagRequestLookUpByAudio = intake::TagRequest::LookUpByAudio;
inline constexpr unsigned IntakeTagControlPicks = intake::kTagControlPicks;
inline constexpr unsigned IntakeTagControlPreview = intake::kTagControlPreview;
inline constexpr unsigned IntakeTagControlApply = intake::kTagControlApply;
inline constexpr unsigned IntakeTagControlSwitchRelease = intake::kTagControlSwitchRelease;
inline constexpr unsigned IntakeTagControlAll = intake::kTagControlAll;

@protocol IntakeTagReviewWindowDelegate <NSObject>
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window request:(IntakeTagRequest)request;
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window undo:(NSString *)undoId;
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window
           switchSource:(intake::TagSource)source
              toRelease:(NSString *)releaseId;
- (void)tagReviewWindowDidClose:(IntakeTagReviewWindow *)window;
- (void)tagReviewWindowPicksDidChange:(IntakeTagReviewWindow *)window;
@end

@interface IntakeTagNotice : NSObject
@property (nonatomic) BOOL error;
@property (nonatomic, copy) NSString *text, *detail, *buttonTitle;
@property (nonatomic, copy) NSArray<NSString *> *lines;
@property (nonatomic) IntakeTagRequest buttonRequest;
+ (instancetype)noticeWithText:(NSString *)text error:(BOOL)error;
@end
@implementation IntakeTagNotice
+ (instancetype)noticeWithText:(NSString *)text error:(BOOL)error {
    IntakeTagNotice *n = [[IntakeTagNotice alloc] init];
    n.text = text;
    n.error = error;
    return n;
}
@end

@interface IntakeTagPrompt : NSObject
@property (nonatomic, copy) NSString *message, *info;
@property (nonatomic, copy) NSArray<NSString *> *lines, *buttons;
@end
@implementation IntakeTagPrompt
@end

typedef void (^TagTestPrompter)(IntakeTagPrompt *prompt, void (^done)(NSInteger chosen));

@interface TagTestLink : NSObject {
@public
    std::weak_ptr<intake::TagWindow> core;
    std::shared_ptr<intake::TagWindow> kept;
    intake::TagReviewModel model;  // the last one, for what is asked after the end
}
@property (nonatomic, copy) NSTimeInterval (^clock)(void);
@end
@implementation TagTestLink
@end

@interface IntakeTagReviewWindow (Testing)
@property (nonatomic, readonly) TagTestLink *link;
@property (nonatomic, readonly) intake::TagWindow *core;
@end
@implementation IntakeTagReviewWindow (Testing)
- (TagTestLink *)link {
    return objc_getAssociatedObject(self, @selector(link));
}
- (void)setLink:(TagTestLink *)link {
    objc_setAssociatedObject(self, @selector(link), link, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (intake::TagWindow *)core {  // null once it is gone
    return self.link->core.lock().get();
}
- (void)setTestPrompter:(TagTestPrompter)prompter {
    self.prompter = ^(const intake::TagPrompt &p, std::function<void(int)> done) {
        IntakeTagPrompt *prompt = [[IntakeTagPrompt alloc] init];
        prompt.message = jl::ns(p.message);
        prompt.info = jl::ns(p.info);
        prompt.lines = jl::ns(p.lines);
        prompt.buttons = jl::ns(p.buttons);
        prompter(prompt, ^(NSInteger chosen) {
            done(int(chosen));
        });
    };
}
- (NSTimeInterval (^)(void))clock {
    return self.link.clock;
}
- (void)setClock:(NSTimeInterval (^)(void))clock {
    self.link.clock = clock;
}

- (intake::TagReviewModel *)model {
    return self.core ? &self.core->model() : &self.link->model;
}
- (intake::TagMergeSummary)openRelease:(intake::TagRelease)release {
    return self.core->open(std::move(release));
}
- (intake::TagMergeSummary)mergeRelease:(intake::TagRelease)release kind:(intake::TagReviewModel::MergeKind)kind {
    return self.core->merge(std::move(release), kind);
}
- (void)modelDidChange {
    self.core->modelChanged();
}
- (BOOL)hasRelease {
    return self.core && self.core->hasRelease();
}
- (void)setPlaceholderTitle:(NSString *)title {
    self.core->setPlaceholderTitle(jl::str(title));
}
- (void)setLiveStatus:(NSString *)status {
    self.core->setLiveStatus(jl::str(status));
}
- (NSString *)headerNote {
    return jl::ns(self.core->header().note);
}
- (void)setHeaderNote:(NSString *)note {
    self.core->setHeaderNote(jl::str(note));
}
- (void)showProgress:(NSString *)activity detail:(NSString *)detail startedAt:(NSTimeInterval)start stoppable:(BOOL)stoppable {
    self.core->showProgress(jl::str(activity), jl::str(detail), start, stoppable);
}
- (void)setProgressNote:(NSString *)note {
    self.core->setProgressNote(jl::str(note));
}
- (void)hideProgress {
    self.core->hideProgress();
}
- (void)tickProgress {
    self.core->tick();
}
- (void)showNotice:(IntakeTagNotice *)n {
    if (!n) {
        self.core->showNotice(std::nullopt);
        return;
    }
    self.core->showNotice(intake::TagNotice{bool(n.error), jl::str(n.text), jl::str(n.detail), jl::strs(n.lines),
                                            jl::str(n.buttonTitle), n.buttonRequest});
}
- (void)showPreview:(const intake::TagApplyReply &)reply {
    self.core->showPreview(reply);
}
- (void)blockControls:(unsigned)controls reason:(NSString *)why {
    if (why) self.core->block(controls, jl::str(why));
    else self.core->unblock(controls);
}
- (BOOL)rememberArtist {
    return self.core->rememberArtist();
}
- (void)requestClose {
    if (self.core) self.core->requestClose();
}
- (void)closeWithoutAsking {
    if (self.core) self.core->closeWithoutAsking();
}
- (void)setRunningWrite:(intake::TagRunningWrite)running {
    self.core->setRunningWrite(running);
}
- (BOOL)closed {
    return !self.core || self.core->closed();
}
- (intake::TagColumn)focusColumn {
    return self.core->focusColumn();
}
- (NSInteger)rowForPath:(const std::string &)path field:(const std::string &)field {
    return [self rowForKey:intake::tagRowKey(path, field)];
}
- (NSInteger)rowForGroup:(NSString *)key {
    return [self rowForKey:jl::str(key)];
}
- (intake::TagTableRowPtr)coreRowAt:(NSInteger)row {
    if (row < 0 || row >= self.outlineView.numberOfRows) return nullptr;
    const std::function<intake::TagTableRowPtr(const std::vector<intake::TagTableRowPtr> &)> find =
        [&](const std::vector<intake::TagTableRowPtr> &rows) -> intake::TagTableRowPtr {
        for (const intake::TagTableRowPtr &r : rows) {
            if ([self rowForKey:r->key] == row) return r;
            if (auto child = find(r->children)) return child;
        }
        return nullptr;
    };
    return find(self.core->rows());
}
- (BOOL)pickAtRow:(NSInteger)row column:(intake::TagColumn)column {
    const intake::TagTableRowPtr r = [self coreRowAt:row];
    return r && self.core->pick(*r, column);
}
@end

inline const std::shared_ptr<jl::Executor> &testExecutor() {
    static const auto *executor = new std::shared_ptr<jl::Executor>(jl::makeExecutor());
    return *executor;
}

// The system uptime until `clock` is set.
inline std::shared_ptr<intake::TagWindow> makeTestTagWindow(IntakeTagReviewWindow *__strong *out) {
    TagTestLink *link = [[TagTestLink alloc] init];
    link.clock = ^NSTimeInterval {
        return [NSProcessInfo processInfo].systemUptime;
    };
    std::shared_ptr<intake::TagWindow> core =
        intake::makeTagReviewWindow(testExecutor(), [link] { return link.clock(); }, out);
    link->core = core;
    [*out setLink:link];
    return core;
}

// A window without a session, reporting to `delegate`.
inline IntakeTagReviewWindow *makeTagWindowFor(id<IntakeTagReviewWindowDelegate> delegate) {
    IntakeTagReviewWindow *window = nil;
    const std::shared_ptr<intake::TagWindow> core = makeTestTagWindow(&window);
    window.link->kept = core;
    __weak IntakeTagReviewWindow *w = window;
    core->events.request = [=](IntakeTagRequest r) { [delegate tagReviewWindow:w request:r]; };
    core->events.undo = [=](const std::string &undoId) { [delegate tagReviewWindow:w undo:jl::ns(undoId)]; };
    core->events.switchSource = [=](intake::TagSource source, const std::string &releaseId) {
        [delegate tagReviewWindow:w switchSource:source toRelease:jl::ns(releaseId)];
    };
    core->events.picksChanged = [=] { [delegate tagReviewWindowPicksDidChange:w]; };
    core->events.closed = [=] {
        IntakeTagReviewWindow *closed = w;
        [delegate tagReviewWindowDidClose:closed];
        closed.link->kept.reset();
    };
    return window;
}

inline intake::TagSessionServices testTagServices(IntakeTagReviewWindow *__strong *window) {
    intake::TagSessionServices s;
    s.executor = testExecutor();
    static const auto *lane = new std::shared_ptr<jl::Lane>(
        intake::laneOn(dispatch_queue_create("test.tags", DISPATCH_QUEUE_SERIAL)));
    s.lane = *lane;
    s.reads = std::make_shared<intake::ProcessRunner>();
    s.lookups = std::make_shared<intake::ProcessRunner>();
    s.cli = intake::cliHostOnMac();
    s.now = [] { return [NSProcessInfo processInfo].systemUptime; };
    s.choices.write = intake::writeTagChoicesFile;
    s.choices.remove = [](const std::string &path) { ::unlink(path.c_str()); };
    s.choices.processId = std::uint64_t(getpid());
    s.makeWindow = [window] { return makeTestTagWindow(window); };
    return s;
}

@interface IntakeTagSession : NSObject {
@public
    std::shared_ptr<intake::TagSession> core;
}
@property (nonatomic, readonly) IntakeTagReviewWindow *window;
@end
@implementation IntakeTagSession
- (instancetype)initWithHost:(intake::TagSessionHost)host {
    if ((self = [super init])) {
        IntakeTagReviewWindow *window = nil;
        core = intake::TagSession::create(testTagServices(&window), std::move(host));
        _window = window;
    }
    return self;
}
- (void)setOnClosed:(void (^)(IntakeTagSession *))onClosed {
    __weak IntakeTagSession *weakSelf = self;
    core->onClosed = [=](intake::TagSession &) { onClosed(weakSelf); };
}
- (void)open:(const intake::TagSessionTarget &)target {
    core->open(target);
}
- (const intake::TagAddress &)address {
    return core->address();
}
- (BOOL)busy {
    return core->busy();
}
- (BOOL)readRunning {
    return core->readRunning();
}
- (BOOL)writeRunning {
    return core->writeRunning();
}
- (BOOL)closed {
    return core->closed();
}
- (BOOL)shows:(const intake::TagSessionTarget &)target {
    return core->shows(target);
}
- (void)statusChanged:(const std::string &)status {
    core->statusChanged(status);
}
- (void)anotherAlbumAsked {
    core->anotherAlbumAsked();
}
- (void)closeForQuit {
    core->closeForQuit();
}
- (void)setKeepsWindowHidden:(BOOL)hidden {
    core->keepsWindowHidden = hidden;
}
- (void)setReadBudgetSeconds:(double)seconds {
    core->readBudgetSeconds = seconds;
}
- (void)setReportSeconds:(double)seconds {
    core->reportSeconds = seconds;
}
- (void)setReadLimits:(intake::ProcessLimits)limits {
    core->readLimits = limits;
}
- (const std::vector<intake::CliRequest> &)requests {
    return core->requests();
}
// What the window's controls report.
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window request:(IntakeTagRequest)request {
    core->window().events.request(request);
}
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window undo:(NSString *)undoId {
    core->window().events.undo(jl::str(undoId));
}
- (void)tagReviewWindow:(IntakeTagReviewWindow *)window switchSource:(intake::TagSource)source toRelease:(NSString *)releaseId {
    core->window().events.switchSource(source, jl::str(releaseId));
}
@end
