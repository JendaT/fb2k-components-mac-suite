#pragma once
#include "common/Services.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();
std::shared_ptr<Files> makeFiles();
std::shared_ptr<Processes> makeProcesses();
// The same with accented letters decomposed in the paths and arguments they are given, as NSFileManager and NSTask pass them on. New names
// are then written like the rest of a library. And on an SMB share it is the spelling that always works: once a folder has been opened in
// both, the system can say of the composed one that nothing is there. What they give back is as it is on the disk.
std::shared_ptr<Files> decomposing(std::shared_ptr<Files> files);
std::shared_ptr<Processes> decomposing(std::shared_ptr<Processes> processes);
std::shared_ptr<HttpClient> makeHttpClient(const HttpClientOptions& options = {});
std::shared_ptr<SecretStore> makeSecretStore(std::string service);  // the service as the Keychain shows it: a component keeps the one it has

std::shared_ptr<Folders> makeFolders(std::string profile);          // the profile's folder as a path, not a file:// address
std::shared_ptr<Volumes> makeVolumes();
std::shared_ptr<FolderWatchers> makeFolderWatchers(std::shared_ptr<Executor> executor);
std::shared_ptr<ImageCodec> makeImageCodec();                      // MacImages.h has what isn't in the interface

// How displayDate writes: NSDateFormatter's styles. A component that needs two makes a second calendar.
enum class DateStyle { None, Short, Medium };
struct DateText { DateStyle date = DateStyle::Medium, time = DateStyle::Medium; };
std::shared_ptr<LocalCalendar> makeCalendar(DateText style = {});

// Calls changed with whether there is a network, first soon after the start, on any thread, until the token goes.
using NetworkWatch = std::function<TimerToken(std::function<void(bool online)> changed)>;
std::shared_ptr<Reachability> makeReachability(std::shared_ptr<Executor> executor, NetworkWatch watch = {});   // none: the system's own. onChange: main thread

// Where a text is cut that doesn't fit. Tightened: where a cell with NSLineBreakByTruncatingTail cuts it. That one also moves the
// letters closer by up to a few percent, so without that the result can be a little wider than asked.
// Fitted: where drawWithRect: with NSStringDrawingTruncatesLastVisibleLine does, and the result fits. Not always in scripts whose
// letters join, as in Arabic: the last one left takes its final form, which can be wider.
enum class TailCut { Tightened, Fitted };
std::shared_ptr<TextMeasurer> makeTextMeasurer(TailCut cut = TailCut::Tightened);

struct PromptOptions {
    enum class Place { SheetOrModal, Sheet, Modal } place = Place::SheetOrModal;   // SheetOrModal: modal if there is no window. Sheet: without a window nothing is shown and the answer is `cancel`
    std::function<void*()> window = {};                            // the NSWindow for the sheet, asked for on the main thread each time; none: the app's main window
};
std::shared_ptr<Prompts> makePrompts(PromptOptions options = {});

struct ServiceOptions {
    std::string logPrefix;                                         // "[Vectorscope]"
    std::optional<HttpClientOptions> http = {};                    // none: no client
    std::string secretService = {};                                // empty: no store
    DateText dates = {};
    TailCut tailCut = TailCut::Tightened;
    PromptOptions prompts = {};
};
// For the component's Main, once, on the main thread. Null are only http and secrets, if they weren't asked for.
std::shared_ptr<Services> makeServices(const ServiceOptions& options);
JL_END
