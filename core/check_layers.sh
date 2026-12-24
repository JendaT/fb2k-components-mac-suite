#!/bin/bash
#
# check_layers.sh - Refuse in core/ what only one platform has, and what one component takes from another.
#
# Comments and text in quotes don't count. third_party folders are left out, and so are the Mac-only files:
# .mm in a tests or tools folder, which compare core with Foundation. Before the real files, a negative control
# for each rule has to be refused, and one file full of lookalikes has to pass.
#
# Usage: check_layers.sh [core folder]

exec python3 -I -B - "${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}" <<'PY'
import os
import re
import sys

SKIPPED = {'third_party', 'fixtures', 'build'}
PLATFORM_FILES = {'common/Base.h', 'common/Path.h', 'common/Numbers.cpp'}
ACCELERATE_FILE = 'common/RealFft.cpp'
SDK_ROOTS = ('SDK/', 'helpers/', 'pfc/', 'foobar2000/')

C_HEADERS = '''assert ctype errno fenv float inttypes limits locale math setjmp signal stdarg stddef stdint stdio
stdlib string time uchar wchar'''.split()
CXX_HEADERS = set('''algorithm any array atomic barrier bit bitset charconv chrono compare complex concepts
condition_variable coroutine deque exception execution expected filesystem format forward_list fstream functional
future initializer_list iomanip ios iosfwd iostream istream iterator latch limits list locale map memory
memory_resource mutex new numbers numeric optional ostream queue random ranges ratio regex scoped_allocator semaphore
set shared_mutex source_location span sstream stack stdexcept stop_token streambuf string string_view strstream
syncstream system_error thread tuple type_traits typeindex typeinfo unordered_map unordered_set utility valarray
variant vector version'''.split()) | {'c' + h for h in C_HEADERS}
REFUSED_HEADERS = {'filesystem', 'format', 'locale', 'regex', 'clocale', 'cwchar'}

# What one file may include besides the standard library and core.
EXTRA_INCLUDES = {
    'common/Numbers.cpp': {'locale.h', 'stdlib.h', 'xlocale.h'},
    ACCELERATE_FILE: {'Accelerate/Accelerate.h'},
}
FOLDER_INCLUDES = {'common/sqlite': {'sqlite3.h'}, 'common/gzip': {'zlib.h'}}

WORDS = [
    ('long', r'(?<!\blong )\blong\b(?! long\b)', 'its size differs: use std::int64_t'),
    ('regex', r'\bstd::w?(regex|smatch|cmatch|sregex\w*)\b', 'write a parser'),
    ('locale', r'\bstd::locale\b|\bsetlocale\b', 'core has no locale'),
    ('filesystem', r'\bstd::filesystem\b', 'use Files and path::'),
    ('wchar_t', r'\bwchar_t\b|\bstd::wstring\w*', 'UTF-8, or char16_t'),
    ('format', r'\bstd::v?format(_to|_to_n|ted_size)?\b', 'not on macOS 12: use num::'),
    ('near-far', r'(?<!::)(?<!\.)(?<!->)\b(near|far)\b', 'a macro on Windows: pick another name'),
    ('min-max', r'(?<!::)(?<!\.)(?<!->)\b(min|max)\b', 'a macro on Windows: std::min, or another name'),
    ('M_PI', r'\bM_(PI|E|LOG\w+|LN\w+|SQRT\w+|\d_\w+)\w*', 'use std::numbers'),
    ('restrict', r'\b__restrict(__)?\b', 'not standard'),
    ('builtin', r'\b__builtin_\w+', 'use <bit> and the like'),
    ('strcasecmp', r'\bstrn?casecmp\b', 'use text::equalsAsciiCase'),
    ('gmtime_r', r'\b(gmtime|localtime)_[rs]\b', 'use utcCivil'),
]


def tokens_removed(text):
    """The text without comments; string and character literals become empty ones. Also: is there a u8 or L literal."""
    found = set()
    pattern = re.compile(
        r'//(?:\\\n|[^\n])*|/\*.*?\*/'
        r'|\b(?P<rp>u8|u|U|L)?R"(?P<d>[^()\\\s]*)\(.*?\)(?P=d)"'
        r'|(?P<sp>\b(?:u8|u|U|L))?"(?:\\.|[^"\\\n])*"'
        r"|\b\d(?:'?[\w.])*"
        r"|(?P<cp>\b(?:u8|u|U|L))?'(?:\\.|[^'\\\n])+'", re.S)

    def replace(m):
        s = m.group(0)
        if s.startswith(('//', '/*')):
            return ' ' + '\n' * s.count('\n')
        prefix = m.group('rp') or m.group('sp') or m.group('cp')
        if prefix in ('u8', 'L'):
            found.add((prefix, text.count('\n', 0, m.start()) + 1))
        if s[0].isdigit():
            return s
        return ('""' if s.endswith('"') else "''") + '\n' * s.count('\n')
    return pattern.sub(replace, text), found


def includes(text):
    """(line, name, angled) of every #include, comments aside."""
    no_comments = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group(0).count('\n'), text, flags=re.S)
    for i, line in enumerate(no_comments.split('\n'), 1):
        m = re.match(r'\s*#\s*(?:include|import)\s*(?:<([^>]+)>|"([^"]+)")', line)
        if m:
            yield i, m.group(1) or m.group(2), bool(m.group(1))


def check_include(rel, name, angled, exists):
    parts = rel.split('/')
    component = parts[0]
    folder = '/'.join(parts[:-1])
    in_sdk_layer = component == 'fb2k' or parts[1:2] == ['fb2k']
    if angled:
        if name in REFUSED_HEADERS:
            return 'header', f'<{name}> has no place in core'
        if name in CXX_HEADERS or name in EXTRA_INCLUDES.get(rel, ()) or name in FOLDER_INCLUDES.get(folder, ()):
            return None
        if in_sdk_layer and name.startswith(SDK_ROOTS):
            return None
        return 'header', f'<{name}> is neither C++20 nor core'
    beside = os.path.normpath(os.path.join(folder, name))
    if name in EXTRA_INCLUDES.get(rel, ()) or name in FOLDER_INCLUDES.get(folder, ()):
        return None
    if exists(beside):
        target = beside
    elif exists(os.path.normpath(name)):
        target = os.path.normpath(name)
    elif exists(os.path.normpath(f'{component}/third_party/{name}')):
        return None
    elif in_sdk_layer and name.startswith(SDK_ROOTS):
        return None
    else:
        return 'header', f'"{name}" is not in core'
    top = target.split('/')[0]
    if top == 'fb2k' and not in_sdk_layer:
        return 'sdk-layer', f'"{name}" is the SDK layer'
    if target.split('/')[1:2] == ['fb2k'] and not in_sdk_layer:
        return 'sdk-layer', f'"{name}" is the SDK layer'
    if top not in ('common', 'fb2k', component):
        return 'component', f'"{name}" belongs to another component'
    return None


def check_file(rel, text, exists):
    """(line, rule, message) for each thing refused in the file core/<rel>."""
    out = []
    parts = rel.split('/')
    stem, extension = os.path.splitext(parts[-1])
    in_tests = len(parts) > 2 and parts[-2] in ('tests', 'tools')
    if extension in ('.mm', '.m'):
        return [] if in_tests else [(1, 'folder', 'Objective-C belongs in shared/mac or the component')]
    if extension == '.h' and stem.lower() in C_HEADERS:
        out.append((1, 'header-name', f'{parts[-1]} is a standard header on a disk that ignores case'))
    allowed_folders = {'tests', 'tools', 'fb2k'} | ({'sqlite', 'gzip'} if parts[0] == 'common' else set())
    if any(p not in allowed_folders for p in parts[1:-1]):
        out.append((1, 'folder', 'the builds take only the files directly in a folder'))

    for line, name, angled in includes(text):
        bad = check_include(rel, name, angled, exists)
        if bad:
            out.append((line, *bad))

    code, prefixes = tokens_removed(text)
    for prefix, line in prefixes:
        if prefix == 'u8':
            out.append((line, 'u8', 'a char8_t literal: the sources are UTF-8 already'))
        else:
            out.append((line, 'wchar_t', 'a wchar_t literal'))
    for i, line in enumerate(code.split('\n'), 1):
        if re.match(r'\s*#\s*(include|import)\b', line):
            continue
        for rule, pattern, advice in WORDS:
            m = re.search(pattern, line)
            if m:
                out.append((i, rule, f'{m.group(0)}: {advice}'))
        if rel != 'common/Numbers.cpp' and re.search(r'\b(from|to)_chars\b|\bchars_format\b', line):
            out.append((i, 'charconv', 'the floating ones are missing on macOS 12: use num::'))
        if rel not in PLATFORM_FILES and re.search(r'\b(_WIN32|_WIN64|_MSC_VER)\b', line):
            out.append((i, 'platform', 'a condition on Windows is allowed only in ' + ', '.join(sorted(PLATFORM_FILES))))
        if rel != ACCELERATE_FILE and re.search(r'\b(__APPLE__|__MACH__|__OBJC__|TARGET_OS_\w+)\b', line):
            out.append((i, 'platform', f'a condition on the Mac is allowed only in {ACCELERATE_FILE}'))
    return out


CONTROLS = [
    ('header', 'x/A.cpp', '#include <Foundation/Foundation.h>'),
    ('header', 'x/A.cpp', '#import <AppKit/AppKit.h>'),
    ('header', 'x/A.cpp', '#include <windows.h>'),
    ('header', 'x/A.cpp', '#include <SDK/foobar2000.h>'),
    ('header', 'x/A.cpp', '#include <sqlite3.h>'),
    ('header', 'x/A.cpp', '#include <regex>'),
    ('header', 'x/A.cpp', '#include "Missing.h"'),
    ('sdk-layer', 'x/A.cpp', '#include "fb2k/SdkServices.h"'),
    ('sdk-layer', 'x/A.cpp', '#include "x/fb2k/Main.h"'),
    ('component', 'x/A.cpp', '#include "y/Other.h"'),
    ('component', 'x/A.cpp', '#include "../y/Other.h"'),
    ('component', 'common/A.cpp', '#include "y/Other.h"'),
    ('header-name', 'x/String.h', 'int a;'),
    ('folder', 'x/deep/A.cpp', 'int a;'),
    ('folder', 'x/A.mm', 'int a;'),
    ('long', 'x/A.cpp', 'unsigned long n = 0;'),
    ('regex', 'x/A.cpp', 'std::regex r;'),
    ('locale', 'x/A.cpp', 'std::locale l;'),
    ('filesystem', 'x/A.cpp', 'std::filesystem::path p;'),
    ('wchar_t', 'x/A.cpp', 'wchar_t c;'),
    ('wchar_t', 'x/A.cpp', 'auto s = L"text";'),
    ('format', 'x/A.cpp', 'auto s = std::format("{}", 1);'),
    ('charconv', 'x/A.cpp', 'double d; std::from_chars(a, b, d);'),
    ('charconv', 'x/A.cpp', 'std::to_chars(a, b, 1.5);'),
    ('u8', 'x/A.cpp', 'auto s = u8"text";'),
    ('near-far', 'x/A.cpp', 'double near = 0;'),
    ('near-far', 'x/A.cpp', 'double far = 0;'),
    ('min-max', 'x/A.cpp', 'int min = 0;'),
    ('min-max', 'x/A.cpp', 'int m = max(1, 2);'),
    ('M_PI', 'x/A.cpp', 'double p = M_PI;'),
    ('restrict', 'x/A.cpp', 'void f(float* __restrict__ p);'),
    ('builtin', 'x/A.cpp', 'int n = __builtin_popcount(3);'),
    ('strcasecmp', 'x/A.cpp', 'int n = strcasecmp(a, b);'),
    ('gmtime_r', 'x/A.cpp', 'gmtime_r(&t, &tm);'),
    ('platform', 'x/A.cpp', '#if defined(_WIN32)'),
    ('platform', 'common/Text.cpp', '#ifdef _WIN32'),
    ('platform', 'common/Path.h', '#if defined(__APPLE__)'),
]

LOOKALIKES = '''// a long comment: near, far, M_PI, std::regex, "
/* wchar_t and #include <Foundation/Foundation.h>
   __APPLE__ */
#include <vector>
#include "common/Base.h"
#include "Own.h"
#include "x/Own.h"
const char* a = "a long way, std::format, near";
const char* b = R"x(u8"" long " wchar_t)x";
const int n = 1'000'000, longest = 'l', farther = std::max(1, 2), m = std::numeric_limits<int>::max();
auto o = generator.min();
long long wide = 0;
'''


def main():
    root = os.path.realpath(sys.argv[1])
    failures = 0
    fake = {'common/Base.h', 'x/Own.h', 'y/Other.h', 'fb2k/SdkServices.h', 'x/fb2k/Main.h'}
    for rule, rel, text in CONTROLS:
        got = {r for _, r, _ in check_file(rel, text, fake.__contains__)}
        if got != {rule}:
            failures += 1
            print(f'FAIL negative control for {rule}: {text!r} in {rel} gave {sorted(got) or "nothing"}')
    for line, rule, message in check_file('x/A.cpp', LOOKALIKES, fake.__contains__):
        failures += 1
        print(f'FAIL positive control: line {line} refused by {rule}: {message}')

    files = 0
    for folder, folders, names in os.walk(root):
        folders[:] = sorted(d for d in folders if d not in SKIPPED)
        for name in sorted(names):
            path = os.path.join(folder, name)
            rel = os.path.relpath(path, root)
            if '/' not in rel or not name.endswith(('.h', '.hpp', '.cpp', '.cc', '.c', '.mm', '.m')):
                continue
            files += 1
            with open(path, encoding='utf-8', newline='') as f:
                text = f.read()
            for line, rule, message in check_file(rel, text, lambda p: os.path.isfile(os.path.join(root, p))):
                failures += 1
                print(f'{path}:{line}: {rule}: {message}')
    if failures:
        print(f'layers: {failures} refused')
        return 1
    print(f'layers: {len(CONTROLS)} controls refused, {files} files clean')
    return 0


sys.exit(main())
PY
