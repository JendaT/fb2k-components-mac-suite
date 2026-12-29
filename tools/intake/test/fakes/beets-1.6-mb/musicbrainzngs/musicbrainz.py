"""Stub of musicbrainzngs 0.7.1's request loop: 8 tries, the pause growing by
2 s. STUB_MB: one character per request, the last one repeating: `.` is an
answer, `b` HTTP 503, `n` no network. A sleep is printed instead of slept."""

import os
import sys
import time

time.sleep = lambda s: print("stub sleep %g" % s, file=sys.stderr)


class WebServiceError(Exception):
    def __init__(self, message=None, cause=None):
        self.message = message
        self.cause = cause


class NetworkError(WebServiceError):
    pass


class Opener:
    def __init__(self, script):
        self.script = script

    def open(self, req):
        kind, self.script = self.script[0], self.script[1:] or self.script
        print("stub request %s %s" % (req, kind), file=sys.stderr)
        return kind


OPENER = Opener(os.environ["STUB_MB"])


def _safe_read(opener, req, body=None, max_retries=8, retry_delay_delta=2.0):
    for retry_num in range(max_retries):
        if retry_num:
            time.sleep(retry_num * retry_delay_delta)
        kind = opener.open(req)
        if kind == ".":
            return "id-1 id-2"
        if kind == "n":
            raise NetworkError(cause=OSError("no network"))
    raise NetworkError("retried %i times" % max_retries, OSError(503))
