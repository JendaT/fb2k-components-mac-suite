#!/bin/bash
# Smoke test of a compiled CLI (scripts/compile.ts):
#   smoke_compiled.sh <exe> <shim dir>
# <shim dir> is where <exe> is expected to find its Python helper scripts
# (src/shimdir.ts). It is not passed on: that <exe> finds it is tested here.
# Needs neither bun nor Python: a fake interpreter (INTAKE_PYTHON) records
# which script it was started with. Everything runs on copies of fixtures in
# a temp dir, with an emptied environment and the PATH of a program started
# from the Finder.
set -u

fail() {
  echo "smoke: FAILED: $1" >&2
  exit 1
}

if [ $# -ne 2 ]; then
  echo "usage: smoke_compiled.sh <exe> <shim dir>" >&2
  exit 2
fi
exe=$1
shim=$2
[ -x "$exe" ] || fail "not an executable file: $exe"
exe="$(cd "$(dirname "$exe")" && pwd)/$(basename "$exe")"
fixtures="$(cd "$(dirname "${BASH_SOURCE[0]}")/../fixtures/income" && pwd)" || fail "no fixtures"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/intake-smoke.XXXXXX")" || fail "no temp dir"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/home" "$tmp/cwd"

# The helper scripts' replies: identify finds nothing, tag_io read lists no
# file. The protocol number is the shipped tag_io.py's, so a helper from
# another version than <exe> fails the tags call (tag_io_protocol).
protocol="$(sed -n 's/^PROTOCOL = \([0-9][0-9]*\).*/\1/p' "$shim/tag_io.py" 2>/dev/null)"
cat > "$tmp/python" <<EOF
#!/bin/bash
printf '%s\n' "\$1" >> '$tmp/scripts'
case "\$1" in
  */beets_identify.py) echo '{"candidates": []}' ;;
  */tag_io.py) echo '{"tag_io": ${protocol:-0}, "mutagen": "fake", "files": []}' ;;
  *) exit 9 ;;
esac
EOF
chmod +x "$tmp/python"

# run <args>...: the CLI's envelope in $out; fails unless the call succeeded.
run() {
  out="$(cd "$tmp/cwd" && env -i HOME="$tmp/home" TMPDIR="$tmp" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    INTAKE_PYTHON="$tmp/python" INTAKE_CACHE_DIR="$tmp/cache" \
    INTAKE_CONFIG_FILE="$tmp/no-config.toml" INTAKE_DISCOGS_TOKEN_FILE="$tmp/no-token" \
    "$exe" "$@" --json 2>"$tmp/stderr")"
  local code=$?
  [ $code -eq 0 ] || fail "$1: exit $code: $out $(cat "$tmp/stderr")"
  case "$out" in
    '{"ok":true,'*) ;;
    *) fail "$1: no success envelope: $out" ;;
  esac
}

# expect <what> <text>: $out contains <text>.
expect() {
  case "$out" in
    *"$2"*) ;;
    *) fail "$1: no $2 in $out" ;;
  esac
}

run version
version="$(printf '%s' "$out" | sed -n 's/.*"cli":"\([^"]*\)".*/\1/p')"
[ -n "$version" ] || fail "version: no cli version in $out"

# resolve reads the tags: the dir names say nothing, so the artist and album
# can only come from music-metadata's FLAC and MP3 parsers.
cp -R "$fixtures/downloads/Aes Dana [2012] Pollen (Ultimae Records; inre042)" "$tmp/a" || fail "no FLAC fixture"
cp -R "$fixtures/slsk/Solar Fields/Solar Fields - Movements (2009)" "$tmp/b" || fail "no MP3 fixture"
run resolve "$tmp/a"
expect "resolve (FLAC)" '"albumartist":"Aes Dana","album":"Pollen"'
run resolve "$tmp/b"
expect "resolve (MP3)" '"albumartist":"Solar Fields","album":"Movements"'

run identify "$tmp/a"
expect identify '"issues":[]'
run tags "$tmp/a" --offline

for name in beets_identify.py tag_io.py; do
  script="$(grep "/$name\$" "$tmp/scripts" 2>/dev/null | head -1)"
  [ -n "$script" ] || fail "$name was not run"
  [ -f "$script" ] || fail "$name: no such file: $script"
  [ "$script" -ef "$shim/$name" ] || fail "$name: ran $script, expected the one in $shim"
done

# init writes templates that are inside the program; doctor sees the scripts
# outside it. pwd: no "//" in the paths, which init refuses.
dir="$(cd "$tmp" && pwd)"
mkdir "$dir/income" "$dir/library" || fail "no folders for init"
cat > "$dir/spec.json" <<EOF
{"income": [{"name": "downloads", "path": "$dir/income", "source_type": "web"}],
 "library": "$dir/library", "journal_path": "$dir/intake-journal.ndjson"}
EOF
run init --rules-dir "$dir/rules" --spec "$dir/spec.json"
expect init "\"files\":[\"$dir/rules/structure.yaml\",\"$dir/rules/styles.yaml\",\"$dir/rules/income.yaml\"]"
grep -qF "$dir/income" "$dir/rules/income.yaml" || fail "init: income.yaml does not name $dir/income"
run doctor
expect doctor "/tag_io.py\""

echo "smoke: OK (intake $version, scripts in $shim)"
