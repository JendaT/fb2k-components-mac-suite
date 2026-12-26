// The path of a web link with a malformed escape can't be decoded, and parseUrl then counts down from zero: it never
// comes back. In a process of its own, which an alarm ends.
#include "tidal/URLUtils.h"
#include "common/tests/Check.h"
#include <csignal>
#include <sys/wait.h>
#include <unistd.h>

TEST(malformedWebLinkNeverReturns) {
    const pid_t child = fork();
    if (child == 0) {
        alarm(1);
        jl::tidal::parseUrl("https://tidal.com/browse/track/%FF");
        _exit(0);
    }
    int status = 0;
    CHECK_EQ(waitpid(child, &status, 0), child);
    CHECK(WIFSIGNALED(status) && WTERMSIG(status) == SIGALRM);
}
