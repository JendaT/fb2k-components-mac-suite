//
//  ShellDependency.mm
//  foo_simplaylist_mac
//
//  See ShellDependency.h. The set's rules, flow and texts are Core/ShellDependencyRules.h's; this file reads the host
//  and the disk for them, runs the steps they return through one JLComponentInstaller per member, shows the two sheets
//  (the confirmation with UI/SimPlaylistShellSetConfirmView as its table, P17; the restart question, which can switch
//  to JL Shell with the same restart, P17) and keeps the resume note.
//

#include "../fb2k_sdk.h"

#import "ShellDependency.h"

#include "../Core/ShellDependencyRules.h"
#include "../Core/ShellTrialCard.h"
#import "../Core/SimPlaylistNotifications.h"
#include "SDKGuard.h"
#include "ShellTrialService.h"
#import "../UI/SimPlaylistPreferences.h"
#import "../UI/SimPlaylistShellSetConfirmView.h"

#include <ctime>
#include <string>
#include <utility>
#include <vector>

// The superclass's initializer (shared/jl_dependency/JLDependencyGate.mm), which its header leaves out: the shared
// files stay byte for byte origin/main's (P9-D16), and +managerForDescriptor: only ever makes the superclass. The
// selector is checked before it is called (review M2).
@interface JLDependencyManager (SimPlaylistShellSet)
- (instancetype)initWithDescriptor:(JLDependencyDescriptor *)descriptor;
@end

namespace {

using simplaylist::kShellSet;
using simplaylist::kShellSetSize;

std::string utf8(NSString *text) { return text ? std::string(text.UTF8String ?: "") : std::string(); }

NSString *ns(const std::string &text) { return [NSString stringWithUTF8String:text.c_str()] ?: @""; }

// jl_dependency's own copy is local to its file.
NSString *userComponentsFolder() {
    pfc::string8 native;
    try {
        native = filesystem::g_get_native_path(core_api::pathInProfile("user-components"));
    } catch (...) {
        return nil;
    }
    return native.length() ? [NSString stringWithUTF8String:native.c_str()] : nil;
}

JLDependencyDescriptor *descriptorFor(const simplaylist::ShellSetMember &member) {
    JLDependencyDescriptor *d = [[JLDependencyDescriptor alloc] init];
    d.component = @(member.componentFile);
    d.displayName = @(member.displayName);
    d.tagPrefix = @(member.tagPrefix);
    d.assetName = @(member.assetName);
    d.minVersion = @(member.minVersion);
    d.repository = @(simplaylist::kShellRepository);
    d.dependentName = @(simplaylist::kShellDependentName);
    return d;
}

}  // namespace

// JL Shell, Album Art and Playback Controls as one dependency (P14). A JLDependencyManager to the shared gate, which
// reads only the public properties and calls only the public methods, all overridden here and none calling super; the
// superclass's private ivars stay unused.
@interface SimPlaylistShellSetManager : JLDependencyManager
- (instancetype)initWithSetDescriptor:(JLDependencyDescriptor *)descriptor;
@end

@implementation SimPlaylistShellSetManager {
    JLDependencyDescriptor *_setDescriptor;   // its displayName names what a click installs, for the gate's button
    NSArray<JLComponentInstaller *> *_installers;   // one per member, made once the folder is known
    jl_dep::GateState _setState;
    NSString *_setMessage;
    double _setProgress;
    NSString *_failure;
    NSString *_note;                          // after the restart: what was installed
    std::vector<bool> _notLoaded;             // members foobar2000 did not load after the last restart (review I2)
    bool _shellNotLoadedAtStart;              // JL Shell was among them when this run started (P17, R1)
    std::vector<jl_dep::GateState> _states;   // each member's, as the last refresh found them
    std::vector<std::string> _onDisk;
    // The run, from the click to the restart question (review I1)
    BOOL _running;
    unsigned _generation;                     // a completion of an earlier run is dropped
    simplaylist::ShellSetRun _run;
    NSMutableDictionary<NSNumber *, JLReleaseInfo *> *_releases;
    JLComponentInstaller *_active;            // the lookup or install in flight
    __weak NSWindow *_window;
}

- (instancetype)initWithSetDescriptor:(JLDependencyDescriptor *)descriptor {
    if ((self = [super initWithDescriptor:descriptor])) {
        _setDescriptor = descriptor;
        _setState = jl_dep::GateState::Missing;
        _setMessage = @"";
        _setProgress = -1;
        _notLoaded.assign(kShellSetSize, false);
        _states.assign(kShellSetSize, jl_dep::GateState::Missing);
        _onDisk.assign(kShellSetSize, std::string());
    }
    return self;
}

- (NSArray<JLComponentInstaller *> *)installers {
    if (!_installers) {
        NSString *folder = userComponentsFolder();
        if (!folder) return nil;
        NSMutableArray<JLComponentInstaller *> *installers = [NSMutableArray array];
        for (size_t i = 0; i < kShellSetSize; i++) {
            [installers addObject:[[JLComponentInstaller alloc] initWithDescriptor:descriptorFor(kShellSet[i])
                                                                    userComponents:folder]];
        }
        _installers = installers;
    }
    return _installers;
}

- (JLComponentInstaller *)installerFor:(size_t)member {
    NSArray<JLComponentInstaller *> *installers = [self installers];
    return member < installers.count ? installers[member] : nil;
}

#pragma mark - What the gate reads

- (JLDependencyDescriptor *)descriptor { return _setDescriptor; }
- (jl_dep::GateState)state { return _setState; }
- (NSString *)message { return _setMessage; }
- (double)progress { return _setProgress; }
- (NSString *)installedNote { return _note; }

- (BOOL)needsGate {
    [self refresh];
    return _setState != jl_dep::GateState::Available || _note != nil;
}

- (void)postChange {
    [[NSNotificationCenter defaultCenter] postNotificationName:JLDependencyStateDidChange object:self];
}

// Each member's facts and state: one componentversion enumeration, the shell's element, the bundles' Info.plists.
- (void)readMembers {
    const std::vector<simplaylist::ComponentVersionEntry> entries = simplaylist::loadedComponentVersions();
    for (size_t i = 0; i < kShellSetSize; i++) {
        const simplaylist::ShellSetMember &member = kShellSet[i];
        simplaylist::ShellSetFacts facts;
        facts.entryVersion = simplaylist::componentVersionFrom(entries, member.componentFile);
        facts.elementResolves = member.elementName && simplaylist::elementResolves(member.elementName);
        facts.onDisk = utf8([[self installerFor:i] installedVersion]);
        _states[i] = simplaylist::shellSetMemberState(member, facts);
        _onDisk[i] = facts.onDisk;
    }
}

// While the set runs: Working with the current step (review M7). Otherwise from the host, the disk and the lock (one
// lockHolder: the lock is one file for every component, review M3). Reads only.
- (void)refresh {
    if (_running) {
        _setState = jl_dep::GateState::Working;
        [self postChange];
        return;
    }
    [self readMembers];
    NSString *holder = [[self installerFor:0] lockHolder];
    _setState = simplaylist::shellSetState(_states, false, _failure != nil, holder != nil);
    const std::vector<size_t> toInstall = simplaylist::shellSetMembersToInstall(_states, _notLoaded);
    std::vector<size_t> named = toInstall;
    if (named.empty()) {
        for (size_t i = 0; i < kShellSetSize; i++) named.push_back(i);
    }
    _setDescriptor.displayName = ns(simplaylist::shellSetNames(named));
    switch (_setState) {
        case jl_dep::GateState::Available:
            _setMessage = _note ?: @"";
            break;
        case jl_dep::GateState::Failed:
            _setMessage = _failure;
            break;
        case jl_dep::GateState::Working:
            break;
        default:
            _setMessage = ns(simplaylist::shellSetMessage(_setState, _states, _onDisk, toInstall, utf8(holder)));
            break;
    }
    [self postChange];
}

- (void)showStep:(NSString *)step progress:(double)progress {
    _setMessage = step;
    _setProgress = progress;
    [self postChange];
}

#pragma mark - Install

- (void)startInstallFromWindow:(NSWindow *)window {
    if (_running) return;
    if (![self installers]) {
        _failure = @(simplaylist::kShellSetNoFolder);
        [self refresh];
        return;
    }
    [self readMembers];
    _run = simplaylist::ShellSetRun();
    _run.members = simplaylist::shellSetMembersToInstall(_states, _notLoaded);
    _shellNotLoadedAtStart = _notLoaded[simplaylist::kShellSetShell];
    _failure = nil;
    _note = nil;
    _releases = [NSMutableDictionary dictionary];
    _window = window;
    _generation++;
    _running = YES;
    [self performSetAction:simplaylist::shellSetAdvance(_run, simplaylist::ShellSetEvent::Start)];
}

// The flow's event, unless it belongs to an earlier run.
- (void)report:(simplaylist::ShellSetEvent)event error:(NSString *)error generation:(unsigned)generation {
    if (!_running || generation != _generation) return;
    const size_t installedBefore = _run.installed.size();
    const simplaylist::ShellSetAction action = simplaylist::shellSetAdvance(_run, event, utf8(error));
    if (_run.installed.size() > installedBefore) {
        // Reinstalled: no longer one foobar2000 did not load. And every member installed waits for the restart from now
        // on, whatever comes next: the note lists them all.
        const size_t member = _run.installed.back();
        if (member < _notLoaded.size()) _notLoaded[member] = false;
        [self writeResumeNote];
    }
    [self performSetAction:action];
}

- (void)performSetAction:(const simplaylist::ShellSetAction &)action {
    switch (action.step) {
        case simplaylist::ShellSetStep::LookUp:
            [self lookUp:action.member];
            break;
        case simplaylist::ShellSetStep::Confirm:
            [self confirm];
            break;
        case simplaylist::ShellSetStep::Install:
            [self install:action];
            break;
        case simplaylist::ShellSetStep::AskRestart:
            [self endRun];
            [self askRestart];
            break;
        case simplaylist::ShellSetStep::Stop:
            [self endRun];
            break;
        case simplaylist::ShellSetStep::Fail:
            _failure = ns(action.message);
            [self endRun];
            break;
        case simplaylist::ShellSetStep::Wait:
            break;
    }
}

- (void)endRun {
    _running = NO;
    _active = nil;
    _setProgress = -1;
    [self refresh];
}

- (void)lookUp:(size_t)member {
    JLComponentInstaller *installer = [self installerFor:member];
    _active = installer;
    _setState = jl_dep::GateState::Working;
    [self showStep:ns(simplaylist::shellSetLookupText(member)) progress:-1];
    const unsigned generation = _generation;
    __weak SimPlaylistShellSetManager *weakSelf = self;
    [installer lookUp:^(JLReleaseInfo *release, NSString *error) {
        SimPlaylistShellSetManager *me = weakSelf;
        if (!me || generation != me->_generation) return;
        if (!release && !error) {
            [me report:simplaylist::ShellSetEvent::Cancelled error:nil generation:generation];
        } else if (release) {
            me->_releases[@(member)] = release;
            [me report:simplaylist::ShellSetEvent::LookupDone error:nil generation:generation];
        } else {
            NSLog(@"[SimPlaylist] Try JL Shell: %s lookup: %@", kShellSet[member].displayName, error);
            [me report:simplaylist::ShellSetEvent::LookupFailed error:error generation:generation];
        }
    }];
}

// A sheet on the page's window, or, when that has closed since the click, on the key window; with neither, modal.
- (void)presentAlert:(NSAlert *)alert answer:(void (^)(NSModalResponse))answer {
    NSWindow *window = _window;
    NSWindow *host = window.isVisible ? window : NSApp.keyWindow;
    if (host) [alert beginSheetModalForWindow:host completionHandler:answer];
    else answer([alert runModal]);
}

// The one confirmation: a table of every member's release with real numbers, any member whose release wasn't found
// (review Q1), then the repository, the folder and the restart (P17: an accessory view rather than a long informative
// text that wrapped mid-word). The gate shows Working while it is up (review I1).
- (void)confirm {
    _active = nil;
    [self showStep:@(simplaylist::kShellSetWaiting) progress:-1];
    std::vector<simplaylist::ShellSetOffer> offers;
    for (size_t i = 0; i < _run.members.size(); i++) {
        simplaylist::ShellSetOffer offer;
        offer.member = _run.members[i];
        JLReleaseInfo *release = _releases[@(offer.member)];
        offer.found = _run.found[i] == 1 && release != nil;
        if (release) {
            offer.version = utf8(release.version);
            offer.tag = utf8(release.tag);
            offer.size = release.packageSize;
        }
        offer.installed = utf8([[self installerFor:offer.member] installedVersion]);
        offers.push_back(offer);
    }
    NSString *folder = [[self installers].firstObject.userComponents stringByAbbreviatingWithTildeInPath] ?: @"";
    size_t installs = 0;
    for (const simplaylist::ShellSetOffer &offer : offers) installs += offer.found ? 1 : 0;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = ns(simplaylist::shellSetConfirmTitle(offers));
    alert.informativeText = @"";
    alert.accessoryView = [SimPlaylistShellSetConfirmView
        viewWithRows:simplaylist::shellSetConfirmRows(offers)
                note:simplaylist::shellSetConfirmNote(installs, simplaylist::kShellRepository, utf8(folder))];
    [alert addButtonWithTitle:ns(simplaylist::shellSetConfirmButton(offers))];
    [alert addButtonWithTitle:@(simplaylist::prefs_text::kCancelButton)];
    [alert layout];
    const unsigned generation = _generation;
    __weak SimPlaylistShellSetManager *weakSelf = self;
    // The lookups took a while: the page's window may have closed since
    [self presentAlert:alert
                answer:^(NSModalResponse response) {
                    [weakSelf report:response == NSAlertFirstButtonReturn ? simplaylist::ShellSetEvent::Confirmed
                                                                          : simplaylist::ShellSetEvent::Declined
                               error:nil
                          generation:generation];
                }];
}

- (void)install:(const simplaylist::ShellSetAction &)action {
    const size_t member = action.member, ordinal = action.ordinal, count = action.count;
    JLComponentInstaller *installer = [self installerFor:member];
    JLReleaseInfo *release = _releases[@(member)];
    if (!installer || !release) {
        [self report:simplaylist::ShellSetEvent::InstallFailed error:@(simplaylist::kShellSetLookupFailed)
          generation:_generation];
        return;
    }
    _active = installer;
    _setState = jl_dep::GateState::Working;
    [self showStep:ns(simplaylist::shellSetStepText(member, ordinal, count, "Starting..."))
          progress:simplaylist::shellSetProgress(ordinal, count, -1)];
    const unsigned generation = _generation;
    __weak SimPlaylistShellSetManager *weakSelf = self;
    [installer install:release
        progress:^(NSString *step, double fraction) {
            SimPlaylistShellSetManager *me = weakSelf;
            if (!me || generation != me->_generation || !me->_running) return;
            [me showStep:ns(simplaylist::shellSetStepText(member, ordinal, count, utf8(step)))
                progress:simplaylist::shellSetProgress(ordinal, count, fraction)];
        }
        done:^(NSString *error, BOOL cancelled) {
            SimPlaylistShellSetManager *me = weakSelf;
            if (!me) return;
            if (cancelled) [me report:simplaylist::ShellSetEvent::Cancelled error:nil generation:generation];
            else if (error) [me report:simplaylist::ShellSetEvent::InstallFailed error:error generation:generation];
            else [me report:simplaylist::ShellSetEvent::InstallDone error:nil generation:generation];
        }];
}

// Cancel: the step in flight is asked to stop; the run stops once it reports back. Members installed before stay.
- (void)cancel {
    if (!_running) return;
    (void)simplaylist::shellSetAdvance(_run, simplaylist::ShellSetEvent::CancelRequested);
    [_active cancel];
}

// Every member waiting for a restart, this run's and earlier ones' (review M7), with the version on disk.
- (std::vector<simplaylist::ShellSetVersion>)waitingMembers {
    [self readMembers];
    std::vector<simplaylist::ShellSetVersion> waiting;
    for (size_t i = 0; i < kShellSetSize; i++) {
        bool installedNow = false;
        for (size_t member : _run.installed) installedNow = installedNow || member == i;
        if ((_states[i] == jl_dep::GateState::RestartPending || installedNow) && !_onDisk[i].empty()) {
            waiting.emplace_back(i, _onDisk[i]);
        }
    }
    return waiting;
}

- (void)writeResumeNote {
    const std::vector<simplaylist::ShellSetVersion> waiting = [self waitingMembers];
    if (waiting.empty()) return;
    const std::string text = simplaylist::encodeShellSetResume(waiting, utf8(SimPlaylistPreferencesPageGUIDString()),
                                                               static_cast<int64_t>(std::time(nullptr)));
    simplaylist::runGuarded("Shell dependency: resume note", ^{
        fb2k::configStore::get()->setConfigString(simplaylist::kShellSetResumeKey, text.c_str());
    });
}

// The one restart question, naming every member waiting for it. Where the card's row would offer Switch, once JL Shell
// loads or already (P17, D440: shellSwitchOfferedWithRestart), the same restart can switch to it: [Switch and Restart]
// (Return), [Restart Only], [Later] (Esc), with the way back by hand as the card's Switch sheet gives it (N8). Otherwise
// [Restart Now], [Later]. The resume note is written again just before either restart, so a sheet left up past the
// note's ten minutes still reopens the page after the restart (R4).
- (void)askRestart {
    const std::vector<simplaylist::ShellSetVersion> waiting = [self waitingMembers];
    if (waiting.empty()) return;
    bool shellWaiting = false;
    for (const simplaylist::ShellSetVersion &member : waiting) {
        shellWaiting = shellWaiting || member.first == simplaylist::kShellSetShell;
    }
    const simplaylist::ShellTrialFacts facts = simplaylist::shellTrialFiles().facts();
    const bool offerSwitch = simplaylist::shellSwitchOfferedWithRestart(
        simplaylist::shellTrialMode(facts), simplaylist::shellElementResolves(), shellWaiting, _shellNotLoadedAtStart);
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = ns(simplaylist::shellSetRestartTitle(waiting));
    if (offerSwitch) {
        alert.informativeText = ns(simplaylist::shellSetSwitchRestartText(
            simplaylist::shellProfileForDisplay(), facts.layout != simplaylist::ShellFileState::Absent));
        [alert addButtonWithTitle:@(simplaylist::prefs_text::kSwitchConfirmButton)];
        [alert addButtonWithTitle:@(simplaylist::prefs_text::kRestartOnlyButton)];
    } else {
        alert.informativeText = ns(simplaylist::shellSetRestartQuestion(waiting));
        [alert addButtonWithTitle:@(simplaylist::prefs_text::kRestartNowButton)];
    }
    NSButton *later = [alert addButtonWithTitle:@(simplaylist::prefs_text::kLaterButton)];
    later.keyEquivalent = @"\033";
    __weak SimPlaylistShellSetManager *weakSelf = self;
    // The page that asked may be gone; any key window will do
    [self presentAlert:alert
                answer:^(NSModalResponse response) {
                    SimPlaylistShellSetManager *me = weakSelf;
                    if (!me) return;
                    if (offerSwitch && response == NSAlertFirstButtonReturn) {
                        [me switchAndRestart];
                    } else if (response == (offerSwitch ? NSAlertSecondButtonReturn : NSAlertFirstButtonReturn)) {
                        [me writeResumeNote];
                        [me restartFoobar];
                    }
                }];
}

// [Switch and Restart]: the card's switch and restart (ShellTrialService's performShellSwitchAndRestart, R2). Anything
// but Done is said in a sheet, and nothing restarts: the gate still waits for the restart and offers it. The page, when
// it is open, lays its card out again from the files (SimPlaylistShellSwitchedNotification), with the card's note when
// the switch was done but the restart didn't run.
- (void)switchAndRestart {
    using Result = simplaylist::ShellTrialFiles::Outcome::Result;
    [self writeResumeNote];
    const simplaylist::ShellSwitchResult result = simplaylist::performShellSwitchAndRestart();
    if (result.outcome.result != Result::Done) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleWarning;
        alert.messageText = @(simplaylist::prefs_text::kSwitchFailedTitle);
        alert.informativeText =
            ns(simplaylist::shellSwitchFailureText(result.outcome.reason, result.outcome.layoutChanged));
        [self presentAlert:alert answer:^(NSModalResponse) {}];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistShellSwitchedNotification
                                                        object:self
                                                      userInfo:@{SimPlaylistShellSwitchRestartFailedKey : @(result.restartFailed)}];
}

// foobar2000's own restart command (P9-D19, review M1): no /usr/bin/open fallback; on false the gate says to quit and
// reopen.
- (void)restartFoobar {
    if (simplaylist::restartForShellTrial()) return;
    _failure = @(simplaylist::kShellSetRestartFailed);
    [self refresh];
}

- (void)openReleasesPage {
    NSURL *url = [NSURL URLWithString:@(simplaylist::kShellSetReleasesPage)];
    if (url) [[NSWorkspace sharedWorkspace] openURL:url];
}

#pragma mark - Resume

// At launch: every member's installer removes what an earlier install set aside. Then the note: deleted on read, then
// checked fresh, then acted on (review M5): once the main window is up, each member it lists is checked loaded; the
// gate says they were installed, or which ones foobar2000 did not load (Try Again reinstalls those, review I2); the
// page reopens.
- (void)resumeAfterLaunch {
    for (JLComponentInstaller *installer in [self installers]) [installer cleanUpAtLaunch];
    auto store = fb2k::configStore::get();
    fb2k::stringRef stored = store->getConfigString(simplaylist::kShellSetResumeKey, nullptr);
    const std::string text = stored.is_valid() && stored->c_str() ? stored->c_str() : "";
    if (text.empty()) return;
    store->deleteConfigString(simplaylist::kShellSetResumeKey);
    std::vector<simplaylist::ShellSetVersion> listed;
    std::string pageGuid;
    if (!simplaylist::decodeShellSetResume(text, static_cast<int64_t>(std::time(nullptr)), listed, pageGuid)) return;
    const GUID page = pfc::GUID_from_text(pageGuid.c_str());
    __weak SimPlaylistShellSetManager *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, static_cast<int64_t>(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SimPlaylistShellSetManager *me = weakSelf;
        if (!me) return;
        simplaylist::runGuarded("Shell dependency: after the restart", ^{
            [me checkLoaded:listed];
            ui_control::ptr ui;
            if (page != pfc::guid_null && fb2k::std_api_try_get(ui)) ui->show_preferences(page);
        });
    });
}

- (void)checkLoaded:(const std::vector<simplaylist::ShellSetVersion> &)listed {
    const std::vector<simplaylist::ComponentVersionEntry> entries = simplaylist::loadedComponentVersions();
    std::vector<size_t> notLoaded;
    for (const simplaylist::ShellSetVersion &member : listed) {
        const simplaylist::ShellSetMember &m = kShellSet[member.first];
        simplaylist::ShellSetFacts facts;
        facts.entryVersion = simplaylist::componentVersionFrom(entries, m.componentFile);
        facts.elementResolves = m.elementName && simplaylist::elementResolves(m.elementName);
        facts.onDisk = utf8([[self installerFor:member.first] installedVersion]);
        if (!simplaylist::shellSetMemberAvailable(m, facts)) notLoaded.push_back(member.first);
    }
    if (notLoaded.empty()) {
        _note = ns(simplaylist::shellSetInstalledNote(listed));
    } else {
        _failure = ns(simplaylist::shellSetNotLoadedText(notLoaded));
        for (size_t member : notLoaded) _notLoaded[member] = true;
        NSLog(@"[SimPlaylist] Try JL Shell: %@", _failure);
    }
    [self refresh];
}

@end

// ---------------------------------------------------------------------------------------------------------------------

namespace {

// Shell-only, should the superclass's initializer ever be gone: jl_dependency's own manager for foo_jl_shell, as before
// P14 (review M2).
JLDependencyManager *shellOnlyManager(JLDependencyDescriptor *d) {
    JLDependencyManager *manager = [JLDependencyManager managerForDescriptor:d];
    manager.serviceAvailable = ^BOOL {
        return simplaylist::shellServiceAvailable(simplaylist::shellElementResolves(), simplaylist::loadedShellVersion());
    };
    manager.preferencesPageGUID = SimPlaylistPreferencesPageGUIDString();
    manager.enableFeature = nil;
    return manager;
}

}  // namespace

JLDependencyManager *simplaylistShellDependency(void) {
    static JLDependencyManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        JLDependencyDescriptor *d = descriptorFor(kShellSet[simplaylist::kShellSetShell]);
        if ([JLDependencyManager instancesRespondToSelector:@selector(initWithDescriptor:)]) {
            manager = [[SimPlaylistShellSetManager alloc] initWithSetDescriptor:d];
        } else {
            console::info("[SimPlaylist] Try JL Shell: jl_dependency changed; Install offers JL Shell alone");
            manager = shellOnlyManager(d);
        }
    });
    return manager;
}

void simplaylistResumeShellDependency(void) {
    simplaylist::runGuarded("Shell dependency: resume after launch", ^{
        [simplaylistShellDependency() resumeAfterLaunch];
    });
}
