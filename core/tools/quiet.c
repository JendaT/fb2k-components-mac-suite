// Swallows the system's alert and other short sounds in the program it is loaded into: a test that sends a key nobody
// takes beeps, and a loop of them does so for minutes. quiet.sh builds it.
#include <AudioToolbox/AudioToolbox.h>
#define SWAP(new, old) __attribute__((used)) static const struct { const void* n; const void* o; } swap_##old __attribute__((section("__DATA,__interpose"))) = {(const void*)&new, (const void*)&old}
static void none(SystemSoundID id) { (void)id; }
static void noneThen(SystemSoundID id, void (^done)(void)) { (void)id; if (done) dispatch_async(dispatch_get_global_queue(0, 0), done); }
SWAP(none, AudioServicesPlayAlertSound);
SWAP(none, AudioServicesPlaySystemSound);
SWAP(noneThen, AudioServicesPlayAlertSoundWithCompletion);
SWAP(noneThen, AudioServicesPlaySystemSoundWithCompletion);
