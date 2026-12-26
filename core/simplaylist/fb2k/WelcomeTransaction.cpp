//
//  WelcomeTransaction.cpp
//  foo_simplaylist_mac
//

#include "WelcomeTransaction.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

void inWelcomeTransaction(const std::function<void()> &body) {
    fb2k::objRef scope;
    try {
        auto store = fb2k::configStore::get();
        if (store.is_valid()) scope = store->acquireTransactionScope();
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Welcome: no config transaction: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Welcome: no config transaction";
    }
    body();
}

JL_COMPONENT_END
