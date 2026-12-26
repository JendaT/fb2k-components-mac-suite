#!/bin/bash
#
# check_layers.sh - Refuse in core/ what only one platform has, and what one component takes from another.
#
# Comments and text in quotes don't count. Every file has to be of a kind and in a place that the builds know, since
# they skip the others without a word. The contents of third_party and tests/fixtures are left out, and so are those
# of the Mac-only files: .mm in a tests or tools folder, which compare core with Foundation. Before the real files,
# a negative control for each rule has to be refused, and one file full of lookalikes has to pass.
#
# Usage: check_layers.sh [core folder]

exec python3 -I -B - "${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}" <<'PY'
import os
import re
import sys

LIBRARIES = {('common', 'sqlite'), ('common', 'gzip')}
SCRIPTS = {'.sh', '.py', '.rb'}
PLATFORM_FILES = {'common/Base.h', 'common/Path.h', 'common/Numbers.cpp', 'common/Codec.cpp'}
ACCELERATE_FILE = 'common/RealFft.cpp'
SDK_ROOTS = ('SDK/', 'helpers/', 'pfc/', 'foobar2000/')
# The services components give each other. They need the SDK, so only its layer sees them, by a relative path; their value
# types are in common, for all.
SUITE_APIS = {'../shared/jl_beatgrid_api.h', '../shared/jl_tidal_api.h', '../shared/jl_decorator_api.h', '../shared/jl_status_api.h',
              '../shared/jl_source_api.h', '../shared/jl_source_api_v2.h'}
# (file, rule): what one file may do although the rule is right for the others.
EXCEPTIONS = {
    ('common/Codec.cpp', 'random'),          # systemRandom()
    ('common/tests/Check.h', 'exit'),
}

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
    'common/Codec.cpp': {'CommonCrypto/CommonDigest.h', 'windows.h', 'bcrypt.h'},
    ACCELERATE_FILE: {'Accelerate/Accelerate.h'},
}
# Refused in core itself, allowed in tests.
THREAD_AND_FILE_HEADERS = {'thread': 'thread', 'fstream': 'file'}
FOLDER_INCLUDES = {'common/sqlite': {'sqlite3.h'}, 'common/gzip': {'zlib.h'}}

WORDS = [
    ('long', r'(?<!\blong )\blong\b(?! long\b)', 'its size differs: use std::int64_t'),
    ('regex', r'\bstd::(w?[cs]?regex\w*|w?[cs]match)\b', 'write a parser'),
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
    ('macro-name', r'\b(small|interface|ERROR|DELETE)\b', 'a macro on Windows: pick another name'),
    ('exit', r'(?<!\.)(?<!->)\b(_?exit|_Exit|quick_exit)\s*\(', 'core never ends the process, and a test would pass'),
]
# What core gets through interfaces. Tests may use these.
OWN_WORDS = [
    ('thread', r'\bstd::(jthread|thread|async)\b|\bthis_thread::(sleep_\w+|yield)\b|\bpthread_\w+',
     'use an Executor or a Lane'),
    ('file', r'\b(w?[io]?fstream|basic_[io]?fstream|w?filebuf|f(re)?open(_s)?|tmpfile|FILE)\b', 'use Files'),
    ('clock', r'\b\w*[Cc]lock::now\b|\b(std::|(?<![\w>:])::)(time|clock)\s*\('
              r'|(?<![\w.:>])time\s*\(\s*(nullptr|NULL|0|&)'
              r'|\b(gettimeofday|clock_gettime|timespec_get|mach_absolute_time)\b', 'use the injected Clock'),
    ('random', r'\brandom_device\b|\bstd::s?rand\b|\barc4random\w*', 'use a RandomSource'),
]
WINDOWS_MACROS = re.compile(r'\b(WIN32|WIN64|_WIN32|_WIN64|_WINDOWS|_MSC_\w+|_MSVC_\w+|__MINGW\w+)\b')
APPLE_MACROS = re.compile(r'\b(__APPLE__|__MACH__|__OBJC__|TARGET_OS_\w+|TARGET_CPU_\w+)\b')
TOOLCHAIN_MACROS = re.compile(
    r'\b(_M_\w+|__aarch64__|__arm\w*__|__ARM_\w+|__x86_64__|__amd64__|__i386__|__SSE\w*|__AVX\w*|__clang\w*__|__GNU\w+'
    r'|__llvm__|_LIBCPP\w*|__GLIBCXX__|__linux__|__unix__|__has_(feature|extension|builtin))\b')

LITERAL = (r'\b(?P<rp>u8|u|U|L)?R"(?P<d>[^()\\\s]*)\(.*?\)(?P=d)"'
           r'|(?P<sp>\b(?:u8|u|U|L))?"(?:\\.|[^"\\\n])*"'
           r"|\b\d(?:'?[\w.])*"
           r"|(?P<cp>\b(?:u8|u|U|L))?'(?:\\.|[^'\\\n])+'")
COMMENT_OR_LITERAL = re.compile(r'//[^\n]*|/\*.*?\*/|' + LITERAL, re.S)
LITERALS = re.compile(LITERAL, re.S)
DIRECTIVE = re.compile(r'\s*(?:#|%:)\s*(include_next|include|import|embed)\b(.*)')
LITERAL_NAME = re.compile(r'\s*(?:<([^<>]+)>|"([^"]+)")\s*')
MODULE_IMPORT = re.compile(r'@\s*import\b|^\s*(?:export\s+)?import\s*(?:[<":]|\w[\w.]*\s*;)')


def spliced(text):
    """The text with each line that ends in a backslash joined to the next; later lines keep their numbers."""
    out, held = [], 0
    for line in text.lstrip('\ufeff').replace('\r\n', '\n').replace('\r', '\n').split('\n'):
        continued = re.search(r'\\[ \t\f\v]*$', line)
        if continued:
            out.append(line[:continued.start()])
            held += 1
        else:
            out.append(line + '\n' * (held + 1))
            held = 0
    return ''.join(out)


def without_comments(text):
    """The spliced text with a space for each comment. Raw strings become empty ones, other literals stay."""
    def replace(m):
        s = m.group(0)
        if s.startswith(('//', '/*')):
            return ' ' + '\n' * s.count('\n')
        if m.group('d') is not None:
            return (m.group('rp') or '') + '""' + '\n' * s.count('\n')
        return s
    return COMMENT_OR_LITERAL.sub(replace, spliced(text))


def without_literals(text):
    """Text from without_comments with empty literals. Also: (prefix, line) of each u8 or L literal."""
    found = set()

    def replace(m):
        s = m.group(0)
        if s[0].isdigit():
            return s
        prefix = m.group('rp') or m.group('sp') or m.group('cp')
        if prefix in ('u8', 'L'):
            found.add((prefix, text.count('\n', 0, m.start()) + 1))
        return '""' if s.endswith('"') else "''"
    return LITERALS.sub(replace, text), found


def includes(text):
    """(line, name, angled) of every include in text from without_comments; the name is None if it isn't a literal."""
    for i, line in enumerate(text.split('\n'), 1):
        directive = DIRECTIVE.match(line)
        if directive:
            name = LITERAL_NAME.fullmatch(directive.group(2))
            if name and directive.group(1) in ('include', 'import'):
                yield i, name.group(1) or name.group(2), bool(name.group(1))
            else:
                yield i, None, False
        elif MODULE_IMPORT.search(line) or re.search(r'\b__has_(include|include_next|embed)\b', line):
            yield i, None, False


def check_include(rel, name, angled, exists):
    parts = rel.split('/')
    component = parts[0]
    folder = '/'.join(parts[:-1])
    in_sdk_layer = component == 'fb2k' or parts[1:2] == ['fb2k']
    if angled:
        if name in REFUSED_HEADERS:
            return 'header', f'<{name}> has no place in core'
        if name in THREAD_AND_FILE_HEADERS and not in_tests(rel):
            return THREAD_AND_FILE_HEADERS[name], f'<{name}>: core gets this through an interface'
        if name in CXX_HEADERS or name in EXTRA_INCLUDES.get(rel, ()) or name in FOLDER_INCLUDES.get(folder, ()):
            return None
        if in_sdk_layer and name.startswith(SDK_ROOTS):
            return None
        return 'header', f'<{name}> is neither C++20 nor core'
    beside = os.path.normpath(os.path.join(folder, name))
    if name in EXTRA_INCLUDES.get(rel, ()) or name in FOLDER_INCLUDES.get(folder, ()):
        return None
    if beside in SUITE_APIS:
        return None if in_sdk_layer else ('sdk-layer', f'"{name}" needs the SDK: its value types are in common')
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
    if 'third_party' not in target.split('/') and (not target.endswith('.h') or 'fixtures' in target.split('/')):
        return 'header', f'"{name}" is not a header of core'
    top = target.split('/')[0]
    if top == 'fb2k' and not in_sdk_layer:
        return 'sdk-layer', f'"{name}" is the SDK layer'
    if target.split('/')[1:2] == ['fb2k'] and not in_sdk_layer:
        return 'sdk-layer', f'"{name}" is the SDK layer'
    if top not in ('common', 'fb2k', component):
        return 'component', f'"{name}" belongs to another component'
    return None


def in_tests(rel):
    return rel.split('/')[-2:-1] in (['tests'], ['tools'])


def is_skipped(folder):
    """Whether the contents of core/<folder> are left out: code of others, test data, a build tree."""
    parts = tuple(folder.split('/'))
    if parts[-1] == 'third_party':
        return len(parts) <= 2 or parts[:-1] in LIBRARIES
    return parts[-2:] == ('tests', 'fixtures') or parts == ('build',)


def check_place(rel):
    """(rule, message) if the builds would skip the file core/<rel> or not know what it is."""
    parts = tuple(rel.split('/'))
    stem, extension = os.path.splitext(parts[-1])
    if len(parts) == 1 or parts[0] == 'tools':
        if extension in SCRIPTS or rel == 'CMakeLists.txt':
            return None
        return 'folder', 'only scripts belong here: sources go to common or a component'
    library = parts[:2] if parts[:2] in LIBRARIES else parts[:1]
    folder = parts[len(library):-1]
    of_component = len(library) == 1 and parts[0] not in ('common', 'fb2k')
    if folder not in ((), ('tests',), ('tools',)) and not (folder == ('fb2k',) and len(library) == 1) \
            and not (folder == ('fb2k', 'tests') and of_component):
        return 'folder', 'the builds take only the files directly in a folder'
    if extension in ('.mm', '.m') and folder not in (('tests',), ('tools',)):
        return 'folder', 'Objective-C belongs in shared/mac or the component'
    if parts[-1] == 'CMakeLists.txt' and not folder or parts[1:] == ('services.txt',):
        return None
    if extension in SCRIPTS and folder == ('tools',):
        return None
    if extension not in ('.h', '.cpp', '.mm'):
        return 'file-type', 'neither the builds nor this check read such a file: use .h or .cpp'
    if extension != '.h' and stem.endswith('Tests') != (folder[-1:] == ('tests',)):
        return 'test-name', 'test programs are tests/*Tests.cpp and tests/*Tests.mm, and nothing else is named so'
    if extension == '.h' and stem.lower() in C_HEADERS:
        return 'header-name', f'{parts[-1]} is a standard header on a disk that ignores case'
    return None


def check_file(rel, text, exists):
    """(line, rule, message) for each thing refused in the file core/<rel>."""
    out = []
    place = check_place(rel)
    if place:
        out.append((1, *place))
    if not rel.endswith(('.h', '.cpp')):
        return out

    text = without_comments(text)
    for line, name, angled in includes(text):
        if name is None:
            bad = 'include-form', 'only #include with a name in <> or quotes, which this check can read'
        else:
            bad = check_include(rel, name, angled, exists)
        if bad:
            out.append((line, *bad))

    code, prefixes = without_literals(text)
    for prefix, line in prefixes:
        if prefix == 'u8':
            out.append((line, 'u8', 'a char8_t literal: the sources are UTF-8 already'))
        else:
            out.append((line, 'wchar_t', 'a wchar_t literal'))
    words = WORDS if in_tests(rel) else WORDS + OWN_WORDS
    for i, line in enumerate(code.split('\n'), 1):
        if DIRECTIVE.match(line):
            continue
        for rule, pattern, advice in words:
            m = re.search(pattern, line)
            if m and (rel, rule) not in EXCEPTIONS:
                out.append((i, rule, f'{m.group(0)}: {advice}'))
        if rel != 'common/Numbers.cpp' and re.search(r'\b(from|to)_chars\b|\bchars_format\b', line):
            out.append((i, 'charconv', 'the floating ones are missing on macOS 12: use num::'))
        if rel not in PLATFORM_FILES and WINDOWS_MACROS.search(line):
            out.append((i, 'platform', 'a condition on Windows is allowed only in ' + ', '.join(sorted(PLATFORM_FILES))))
        if rel != ACCELERATE_FILE and APPLE_MACROS.search(line):
            out.append((i, 'platform', f'a condition on the Mac is allowed only in {ACCELERATE_FILE}'))
        if rel not in PLATFORM_FILES | {ACCELERATE_FILE} and TOOLCHAIN_MACROS.search(line):
            out.append((i, 'platform', 'a condition on the compiler or processor is allowed only in '
                        + ', '.join(sorted(PLATFORM_FILES | {ACCELERATE_FILE}))))
    return out


CONTROLS = [
    ('header', 'x/A.cpp', '#include <Foundation/Foundation.h>'),
    ('header', 'x/A.cpp', '#import <AppKit/AppKit.h>'),
    ('header', 'x/A.cpp', '#include <windows.h>'),
    ('header', 'x/A.cpp', '#include <CommonCrypto/CommonDigest.h>'),
    ('header', 'common/Text.cpp', '#include <windows.h>'),
    ('header', 'x/A.cpp', '#include <SDK/foobar2000.h>'),
    ('header', 'x/A.cpp', '#include <sqlite3.h>'),
    ('header', 'x/A.cpp', '#include <regex>'),
    ('header', 'x/A.cpp', '#include "Missing.h"'),
    ('sdk-layer', 'x/A.cpp', '#include "fb2k/SdkServices.h"'),
    ('sdk-layer', 'x/A.cpp', '#include "x/fb2k/Main.h"'),
    ('sdk-layer', 'x/A.cpp', '#include "../../shared/jl_beatgrid_api.h"'),
    ('header', 'x/fb2k/A.cpp', '#include "../../../shared/UIStyles.h"'),
    ('header', 'x/fb2k/A.cpp', '#include "shared/jl_beatgrid_api.h"'),
    ('component', 'x/A.cpp', '#include "y/Other.h"'),
    ('component', 'x/A.cpp', '#include "../y/Other.h"'),
    ('component', 'common/A.cpp', '#include "y/Other.h"'),
    ('header-name', 'x/String.h', 'int a;'),
    ('folder', 'x/deep/A.cpp', 'int a;'),
    ('folder', 'x/A.mm', 'int a;'),
    ('long', 'x/A.cpp', 'unsigned long n = 0;'),
    ('regex', 'x/A.cpp', 'std::regex r;'),
    ('regex', 'x/A.cpp', 'bool b = std::regex_match(s, r);'),
    ('regex', 'x/A.cpp', 'std::cregex_iterator i;'),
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
    ('platform', 'common/RealFft.cpp', '#if defined(_WIN32)'),
    ('platform', 'x/A.cpp', '#ifdef WIN32'),
    ('platform', 'x/A.cpp', '#if _MSC_FULL_VER > 1'),
    ('platform', 'x/A.cpp', '#if defined(_M_X64)'),
    ('platform', 'x/A.cpp', '#ifdef __aarch64__'),
    ('platform', 'x/A.cpp', '#ifdef __clang__'),
    ('platform', 'x/A.cpp', '#if _LIBCPP_VERSION'),
    ('folder', 'A.cpp', 'int a;'),
    ('folder', 'tools/A.cpp', 'int a;'),
    ('folder', 'x/fixtures/A.cpp', 'int a;'),
    ('folder', 'x/build/A.cpp', 'int a;'),
    ('folder', 'x/sqlite/A.cpp', 'int a;'),
    ('folder', 'x/fb2k/tests/ATests.mm', ''),
    ('folder', 'x/fb2k/tools/a.py', ''),
    ('folder', 'fb2k/fb2k/tests/ATests.cpp', 'int a;'),
    ('test-name', 'x/fb2k/tests/A.cpp', 'int a;'),
    ('header', 'x/tests/ATests.cpp', '#include <SDK/foobar2000.h>'),
    ('folder', 'common/sqlite/fb2k/A.cpp', 'int a;'),
    ('file-type', 'x/A.cc', ''),
    ('file-type', 'x/A.cxx', ''),
    ('file-type', 'x/A.hxx', ''),
    ('file-type', 'x/A.inc', ''),
    ('file-type', 'x/A.inl', ''),
    ('file-type', 'x/tests/ATests.CPP', ''),
    ('file-type', 'x/tests/ATests.m', ''),
    ('file-type', 'x/run.sh', ''),
    ('file-type', 'x/tests/CMakeLists.txt', ''),
    ('test-name', 'x/tests/ATest.cpp', 'int a;'),
    ('test-name', 'x/tests/Helper.mm', ''),
    ('test-name', 'x/ATests.cpp', 'int a;'),
    ('header', 'x/A.cpp', '// sources: core/common/*.cpp\n#include <Foundation/Foundation.h>\n/* end */'),
    ('header', 'x/A.cpp', 'auto a = "/*";\n#include <Foundation/Foundation.h>\nauto b = "*/";'),
    ('header', 'x/A.cpp', '#include \\\n<Foundation/Foundation.h>'),
    ('header', 'x/A.cpp', '#/**/include/**/<Foundation/Foundation.h>'),
    ('header', 'x/A.cpp', '%:include <Foundation/Foundation.h>'),
    ('header', 'x/A.cpp', '\ufeff#include <Foundation/Foundation.h>'),
    ('header', 'x/A.cpp', '#include "x/Own.cpp"'),
    ('header', 'x/tests/ATests.cpp', '#include "x/tests/fixtures/Table.h"'),
    ('include-form', 'x/A.cpp', '#define H <windows.h>\n#include H'),
    ('include-form', 'x/A.cpp', '#include_next <vector>'),
    ('include-form', 'x/A.cpp', '@import Foundation;'),
    ('include-form', 'x/A.cpp', 'import std;'),
    ('include-form', 'x/A.cpp', '#if __has_include(<windows.h>)'),
    ('macro-name', 'x/A.cpp', 'int small = 0;'),
    ('macro-name', 'x/A.cpp', 'struct interface {};'),
    ('macro-name', 'x/A.cpp', 'enum { ERROR };'),
    ('macro-name', 'x/A.cpp', 'enum { DELETE };'),
    ('exit', 'x/tests/ATests.cpp', 'std::exit(0);'),
    ('exit', 'x/A.cpp', '_Exit(0);'),
    ('thread', 'x/A.cpp', '#include <thread>'),
    ('thread', 'x/A.cpp', 'std::thread t;'),
    ('thread', 'x/A.cpp', 'auto f = std::async(g);'),
    ('thread', 'x/A.cpp', 'std::this_thread::sleep_for(d);'),
    ('file', 'x/A.cpp', '#include <fstream>'),
    ('file', 'x/A.cpp', 'std::ifstream f(p);'),
    ('file', 'x/A.cpp', 'auto* f = fopen(p, "rb");'),
    ('clock', 'x/A.cpp', 'auto n = std::chrono::system_clock::now();'),
    ('clock', 'x/A.cpp', 'using Clock = std::chrono::steady_clock; auto n = Clock::now();'),
    ('clock', 'x/A.cpp', 'auto n = std::time(nullptr);'),
    ('clock', 'x/A.cpp', 'auto n = time(nullptr);'),
    ('random', 'x/A.cpp', 'std::random_device d;'),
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
const char* url = "http://x/*.cpp", *joined = "a \\
#include <windows.h>";
const char* raw = R"(
#include <windows.h>
)";
auto now = clock->now(), at = item.time(0); // core/common/*.cpp \\
#include <windows.h>
int smaller = 0, errors = 0, exited = 0; important(exited);
'''
TEST_LOOKALIKES = '''#include "common/tests/Check.h"
#include <fstream>
#include <thread>
std::thread t; std::ifstream f; auto n = std::chrono::steady_clock::now(); std::random_device d;
'''
SDK_LOOKALIKES = '''#include <SDK/foobar2000.h>
#include "fb2k/SdkServices.h"
#include "../../../shared/jl_beatgrid_api.h"
#include "../../../shared/jl_tidal_api.h"
'''
PLACES = [
    'CMakeLists.txt', 'check_layers.sh', 'tools/a.sh', 'common/CMakeLists.txt', 'common/sqlite/CMakeLists.txt',
    'common/sqlite/A.cpp', 'common/sqlite/tests/ATests.cpp', 'common/tools/make.mm', 'x/CMakeLists.txt',
    'x/services.txt', 'x/A.h', 'x/A.cpp', 'x/fb2k/A.cpp', 'x/fb2k/tests/ATests.cpp', 'x/fb2k/tests/Fake.h', 'x/tests/ATests.cpp', 'x/tests/ATests.mm', 'x/tests/Fake.h',
    'x/tools/make.py',
]


def main():
    root = os.path.realpath(sys.argv[1])
    failures = 0
    fake = {'common/Base.h', 'common/tests/Check.h', 'x/Own.h', 'x/Own.cpp', 'x/tests/fixtures/Table.h', 'y/Other.h',
            'fb2k/SdkServices.h', 'x/fb2k/Main.h'}
    for rule, rel, text in CONTROLS:
        got = {r for _, r, _ in check_file(rel, text, fake.__contains__)}
        if got != {rule}:
            failures += 1
            print(f'FAIL negative control for {rule}: {text!r} in {rel} gave {sorted(got) or "nothing"}')
    for rel, text in ('x/A.cpp', LOOKALIKES), ('x/tests/ATests.cpp', TEST_LOOKALIKES), ('x/fb2k/A.cpp', SDK_LOOKALIKES), \
            ('x/fb2k/tests/ATests.cpp', TEST_LOOKALIKES + '#include <SDK/foobar2000.h>\n#include "x/fb2k/Main.h"\n'):
        for line, rule, message in check_file(rel, text, fake.__contains__):
            failures += 1
            print(f'FAIL positive control: line {line} of {rel} refused by {rule}: {message}')
    for rel in PLACES:
        if check_place(rel):
            failures += 1
            print(f'FAIL positive control: the place {rel} refused by {check_place(rel)[0]}')

    files = 0
    for folder, folders, names in os.walk(root):
        inside = os.path.relpath(folder, root)
        folders[:] = sorted(d for d in folders if not is_skipped(os.path.normpath(os.path.join(inside, d))))
        for name in sorted(names):
            if name == '.DS_Store':
                continue
            path = os.path.join(folder, name)
            rel = os.path.relpath(path, root)
            text = ''
            if name.endswith(('.h', '.cpp')):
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
