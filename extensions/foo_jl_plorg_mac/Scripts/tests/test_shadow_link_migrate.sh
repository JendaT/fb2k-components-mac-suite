#!/bin/bash
# Runs shadow_link_migrate.py against synthetic foobar2000 profiles built by
# shadow_link_fixture.py. A fake pgrep and a fake lsof on PATH stand in for
# running processes, and SHADOW_LINK_LIVE_PROFILE / SHADOW_LINK_MIGRATOR_DIRS
# and HOME keep the real profile, the real /tmp and the real home out of every
# case: nothing is written outside the mktemp folder. Each profile $T/pN keeps
# its backups in $T/pN.bk (--backup-dir).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
TOOL="$HERE/../shadow_link_migrate.py"
FIXTURE="$HERE/shadow_link_fixture.py"
PY=/usr/bin/python3                       # the interpreter the tool must run on
T="$(mktemp -d -t plorgshadow)"; HOLD=""
trap '[ -n "$HOLD" ] && kill "$HOLD" 2>/dev/null; chmod -R u+rwX "$T" 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
ck() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); echo "  ok   $1"; else FAIL=$((FAIL+1)); echo "  FAIL $1: expected '$3', got '$2'"; fi; }
has() { printf '%s\n' "$1" | grep -cF -- "$2"; }

A=AAAAAAAA-1111-2222-3333-444444444444
B=BBBBBBBB-5555-6666-7777-888888888888
D=DDDDDDDD-9999-AAAA-BBBB-CCCCCCCCCCCC
E=EEEEEEEE-0000-1111-2222-333333333333
LINK="$T/home/Music/NAS/music"
MDROOT="$T/md root/Volumes.noindex/Srv/music"
FROM_A="mac-volume://$A/"
FROM_MD="file://$MDROOT/"
PL="file://$LINK/"
BPMT=metadb_index_4C2B7E91_0A36_4F58_B1D4_8E5A27C91F03
STATT=metadb_index_C653739F_14B3_4EF2_819B_A3E2883230AE
UNKT=metadb_index_11111111_2222_3333_4444_555555555555

mkdir -p "$T/bin" "$T/mig" "$T/home/Music/NAS" "$T/share"
ln -s "$T/share" "$LINK"
cat > "$T/bin/pgrep" <<'SH'
#!/bin/bash
# Stand-in for pgrep: "finds" a process when the last argument matches $FAKE_PGREP_MATCH.
last="${@: -1}"
if [ -n "${FAKE_PGREP_MATCH:-}" ] && [[ "$last" =~ $FAKE_PGREP_MATCH ]]; then echo 4242; exit 0; fi
exit 1
SH
chmod +x "$T/bin/pgrep"
cat > "$T/bin/lsof" <<'SH'
#!/bin/bash
# Stand-in for lsof: no process has the file open, unless REAL_LSOF asks for the real one.
[ -n "${REAL_LSOF:-}" ] && exec /usr/sbin/lsof "$@"
exit 1
SH
chmod +x "$T/bin/lsof"
"$PY" "$FIXTURE" "$T/base" "$T/exp" "$LINK" "$MDROOT" || { echo "fixture build failed"; exit 1; }

fresh() { rm -rf "$1" "$1.bk"; cp -R "$T/base" "$1"; }
# tool PROFILE ARGS... ; LIVE=<dir treated as the live profile>, FAKE=<pgrep match>,
# FAILSWAP=<n> (swap step n fails), CRASH=<n> (the process dies at apply swap step n),
# CRASHROT=1 (the process dies between the two backup renames), NOCLONE=1 (copy, never
# clone), REAL_LSOF=1 (the real lsof instead of the stand-in)
tool() {
    local p="$1"; shift
    HOME="$T" PATH="$T/bin:$PATH" FAKE_PGREP_MATCH="${FAKE:-}" REAL_LSOF="${REAL_LSOF:-}" \
        SHADOW_LINK_LIVE_PROFILE="${LIVE:-$T/nolive}" SHADOW_LINK_MIGRATOR_DIRS="$T/mig" \
        SHADOW_LINK_TEST_FAIL_SWAP="${FAILSWAP:-}" SHADOW_LINK_TEST_CRASH_SWAP="${CRASH:-}" \
        SHADOW_LINK_TEST_CRASH_ROTATE="${CRASHROT:-}" SHADOW_LINK_TEST_NO_CLONE="${NOCLONE:-}" \
        "$PY" "$TOOL" --profile "$p" "$@" 2>&1
}
# migrate PROFILE MODE ARGS...: --apply gets --backup-dir ${BKD:-PROFILE.bk}
migrate() {
    local p="$1" m="$2"; shift 2
    if [ "$m" = "--apply" ]; then set -- --backup-dir "${BKD:-$p.bk}" "$@"; fi
    tool "$p" "$m" --link "$LINK" --from "$FROM_A" --from "$FROM_MD" "$@"
}
q() { sqlite3 "$1/metadb.sqlite" "$2"; }
sorted() { LC_ALL=C sort; }
last() { printf '%s\n' "$1" | tail -1; }
bkls() { ls -A "$1.bk" 2>/dev/null | tr '\n' ' '; }             # what the backup folder holds
inprofile() { ls -d "$1"/shadow-link-* 2>/dev/null | wc -l | tr -d ' '; }   # backups inside the profile
leftovers() { find "$1" -name '*shadow-link*' -not -path "$1/shadow-link-*" | wc -l | tr -d ' '; }
md5of() { /sbin/md5 -q "$1"; }
is_apfs() {
    local dev; dev="$(/usr/bin/stat -f %Sd "$1")"
    /sbin/mount | grep -q "^/dev/$dev on .* (apfs[,)]"
}

# treesum DIR [strict]: hash of names + contents. Default skips the tool's own
# shadow-link-* folders; strict covers everything and adds file and folder
# mtimes, so even a created-then-deleted temp file shows up.
treesum() {
    "$PY" - "$@" <<'PY'
import hashlib, os, sys
root, strict = sys.argv[1], len(sys.argv) > 2
h = hashlib.sha256()
for d, dirs, files in os.walk(root):
    dirs.sort()
    rel = os.path.relpath(d, root)
    if not strict and rel == ".":
        dirs[:] = [x for x in dirs if not x.startswith("shadow-link-")]
    h.update(("D %s %s\n" % (rel, os.stat(d).st_mtime_ns if strict else "")).encode())
    for f in sorted(files):
        p = os.path.join(d, f)
        with open(p, "rb") as fh:
            h.update(("F %s %s %s\n" % (os.path.join(rel, f), hashlib.sha256(fh.read()).hexdigest(),
                                        os.stat(p).st_mtime_ns if strict else "")).encode())
print(h.hexdigest())
PY
}

# Independent check of every unpack:// value: the archive span is everything up
# to the last '|' of its level (the inner names here hold no '|'), and its
# stored length must equal the span's length in UTF-8 bytes, which is how
# foobar2000 counts. Prints "<levels checked> <bad> <non-ASCII levels>".
unpack_counts() {
    "$PY" - "$1/metadb.sqlite" <<'PY'
import re, sqlite3, sys
db = sqlite3.connect(sys.argv[1])
vals = [r[0] for r in db.execute("SELECT name FROM metadb")]
for (t,) in db.execute("SELECT name FROM sqlite_master WHERE type='table' "
                       "AND name GLOB 'metadb_index_*' AND NOT name GLOB '*_data'"):
    vals += [r[0] for r in db.execute('SELECT filename FROM "%s"' % t)]
n = bad = wide = 0
for v in vals:
    loc = v.split("+", 1)[1]
    while loc.startswith("unpack://"):
        m = re.match(r"unpack://[^|]*\|(\d+)\|", loc)
        rest = loc[m.end():]
        span = rest[:rest.rindex("|")]
        n += 1
        if int(m.group(1)) != len(span.encode("utf-8")):
            bad += 1
        if len(span) != len(span.encode("utf-8")):
            wide += 1
        loc = span
print(n, bad, wide)
PY
}

# BPM key computed with md5(1) and bash arithmetic, not Python.
bpm_key_sh() {
    local h lo="" hi="" i
    h=$(printf '%s' "$1" | /sbin/md5 -q)
    for i in 14 12 10 8 6 4 2 0; do lo+="${h:$i:2}"; done
    for i in 30 28 26 24 22 20 18 16; do hi+="${h:$i:2}"; done
    echo $(( 0x$lo ^ 0x$hi ))
}

echo "=== 1. dry run: plan, self-checks, nothing written ==="
P="$T/p1"; fresh "$P"
ORIG="$(treesum "$P")"; STRICT="$(treesum "$P" strict)"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "exit 0" "$rc" "0"
ck "final OK line" "$(last "$OUT" | grep -c '^OK: dry run')" "1"
ck "playlist plan"  "$(has "$OUT" 'playlists: 3 scanned, 2 to change, 8 lines rewritten')" "1"
ck "metadb plan"    "$(has "$OUT" 'metadb: 18 rows, 14 under --from (9 direct, 5 archive): rewrite 12, conflicts 2')" "1"
ck "BPM plan"       "$(has "$OUT" 're-key 11 rows; grids: 10 stored, move 7, keep 1 in place')" "1"
ck "BPM formula verified on every row" "$(has "$OUT" 'key formula verified on 15 of 15 rows')" "1"
ck "archive self-check" "$(has "$OUT" 'archive self-check: 5 rewritten rows ok')" "2"
ck "unknown index reported" "$(has "$OUT" 'index 11111111-2222-3333-4444-555555555555 (unknown index)')" "1"
ck "every conflict listed" "$(has "$OUT" 'conflicts: 7')" "1"
ck "tie conflict explained" "$(has "$OUT" 'same file under an earlier --from kept')" "3"
ck "tree untouched (contents + mtimes)" "$(treesum "$P" strict)" "$STRICT"

echo "=== 2. apply (copy profile, foobar2000 'running' elsewhere) ==="
OUT="$(FAKE='^foobar2000$' migrate "$P" --apply)"; rc=$?
ck "exit 0" "$rc" "0"
ck "final OK line" "$(last "$OUT" | grep -c '^OK: migrated 8 playlist lines, 43 metadb values')" "1"
for f in aaa bbb ccc; do
    cmp -s "$P/playlists-v2.0/playlist-$f.fplite" "$T/exp/playlists/playlist-$f.fplite"; ck "playlist-$f as expected (BOM, endings, other lines)" "$?" "0"
done
ck "BOM kept" "$(head -c 3 "$P/playlists-v2.0/playlist-aaa.fplite" | xxd -p)" "efbbbf"
ck "CRLF kept" "$(grep -c $'\r$' "$P/playlists-v2.0/playlist-ccc.fplite")" "3"
cmp -s "$P/playlists-v2.0/backup_volume_sync_2026-01-01_000000/playlist-aaa.fplite" \
       "$T/base/playlists-v2.0/backup_volume_sync_2026-01-01_000000/playlist-aaa.fplite"; ck "sub-folder playlist untouched" "$?" "0"
cmp -s "$P/playlists-v2.0/index.txt" "$T/base/playlists-v2.0/index.txt"; ck "index.txt untouched" "$?" "0"
ck "metadb names" "$(q "$P" 'SELECT name FROM metadb' | sorted)" "$(sorted < "$T/exp/metadb_names.txt")"
ck "play-stats rows: filenames rewritten, keys kept" \
   "$(q "$P" "SELECT key||'|'||filename FROM $STATT" | sorted)" "$(sorted < "$T/exp/stats_rows.txt")"
ck "play-stats data untouched" "$(q "$P" "SELECT key, hex(value) FROM ${STATT}_data ORDER BY key")" \
   "$(q "$T/base" "SELECT key, hex(value) FROM ${STATT}_data ORDER BY key")"
ck "BPM rows re-keyed" "$(q "$P" "SELECT key||'|'||filename FROM $BPMT" | sorted)" "$(sorted < "$T/exp/bpm_rows.txt")"
ck "BPM grids moved / kept" "$(q "$P" "SELECT key||'|'||lower(hex(value)) FROM ${BPMT}_data" | sorted)" \
   "$(sorted < "$T/exp/bpm_data.txt")"
ck "unknown index: filenames rewritten, keys kept" \
   "$(q "$P" "SELECT key||'|'||filename FROM $UNKT" | sorted)" "$(sorted < "$T/exp/unknown_rows.txt")"
ck "unknown index data untouched" "$(q "$P" "SELECT count(*) FROM ${UNKT}_data")" "3"
ck "unpack counts = UTF-8 bytes, every level (9 non-ASCII)" "$(unpack_counts "$P")" "20 0 9"
span="${PL}music.local/Dvořák/Šárka.rar"; loc="unpack://rar|$(printf '%s' "$span" | wc -c | tr -d ' ')|$span|(04) Píseň.flac"
ck "non-ASCII archive path: byte count (wc -c)" "$(q "$P" "SELECT count(*) FROM metadb WHERE name='0+$loc'")" "1"
ck "non-ASCII archive path: grid at its new key (md5 in bash)" \
   "$(q "$P" "SELECT value FROM ${BPMT}_data WHERE key=$(bpm_key_sh "$loc|0")")" "grid-rar_cz"
inner="${PL}music.local/Žluťoučký kůň/outer.zip"
mid="unpack://zip|$(printf '%s' "$inner" | wc -c | tr -d ' ')|$inner|vnitřní.rar"
loc="unpack://rar|$(printf '%s' "$mid" | wc -c | tr -d ' ')|$mid|(05) Hluboko.flac"
ck "nested non-ASCII archive paths: byte counts (wc -c)" "$(q "$P" "SELECT count(*) FROM $STATT WHERE filename='0+$loc'")" "1"
loc="${PL}music.hq/Artist/one.flac"
ck "BPM key of one.flac (md5 in bash)" "$(q "$P" "SELECT key FROM $BPMT WHERE filename='0+$loc'")" "$(bpm_key_sh "$loc|0")"
loc="${PL}music.hq/Artist/both.flac"
ck "tie loser's grid moved into the winner's empty key" \
   "$(q "$P" "SELECT value FROM ${BPMT}_data WHERE key=$(bpm_key_sh "$loc|0")")" "grid-both_md"
ck "row data kept on rename" "$(q "$P" "SELECT info FROM metadb WHERE name='0+${PL}music.hq/Artist/one.flac'")" "info-one"
ck "metadb config table untouched" "$(q "$P" "SELECT key||'='||value FROM config ORDER BY key" | tr '\n' ' ')" "uniNormFix=1 version=3 "
ck "integrity" "$(q "$P" 'PRAGMA integrity_check;')" "ok"
cmp -s "$P/config.sqlite" "$T/base/config.sqlite"; ck "config.sqlite never written" "$?" "0"
cmp -s "$P/library-v2.0/folders" "$T/exp/folders"; ck "folders: one link root, trailing bytes kept" "$?" "0"
cmp -s "$P/library-v2.0/0123456789ABCDEF/content.sqlite" "$T/base/library-v2.0/0123456789ABCDEF/content.sqlite"; ck "library dir untouched" "$?" "0"
ck "backup folder holds one backup, nothing else" "$(bkls "$P")" "shadow-link "
ck "no backup inside the profile" "$(inprofile "$P")" "0"
B1="$P.bk/shadow-link"
ck "output names it" "$(has "$OUT" "backup: $B1")" "2"
ck "undo hint names it" "$(has "$OUT" "--rollback '$B1'")" "1"
cmp -s "$B1/metadb.sqlite" "$T/base/metadb.sqlite"; ck "backup metadb = original" "$?" "0"
ck "backup holds playlists, config, library, manifest" \
   "$(ls "$B1/playlists-v2.0" | tr '\n' ' ')$(ls "$B1" | tr '\n' ' ')" \
   "playlist-aaa.fplite playlist-bbb.fplite playlist-ccc.fplite config.sqlite library-v2.0 manifest.json metadb.sqlite playlists-v2.0 "
ck "no staged leftovers" "$(leftovers "$P")" "0"

echo "=== 3. second apply finds nothing ==="
M1="$(md5of "$B1/manifest.json")"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "exit 0" "$rc" "0"
ck "nothing to change" "$(last "$OUT")" "OK: nothing to change"
ck "backup left as it was" "$(bkls "$P")|$(md5of "$B1/manifest.json")" "shadow-link |$M1"

echo "=== 4. --check: clean, then drift under the <share>/<share>-N rule ==="
OUT="$(tool "$P" --check --link "$LINK" --share-name music)"; rc=$?
ck "clean: exit 0" "$rc" "0"
ck "clean: OK" "$(last "$OUT")" "OK: no drift"
ck "share IDs from the registry (music-1, Music; not music-backup, music/sub)" \
   "$(has "$OUT" "share 'music': $A (/Volumes/music-1), $D (/Volumes/Music)")" "1"
DL="$(echo "$D" | tr 'A-F' 'a-f')"
q "$P" "INSERT INTO metadb (name) VALUES ('0+mac-volume://$D/music.hq/new.flac'),
        ('0+mac-volume://$DL/music.hq/new2.flac'), ('0+mac-volume://$E/x.flac');"
printf 'mac-volume://%s/music.hq/new.flac\n' "$D" >> "$P/playlists-v2.0/playlist-bbb.fplite"
OUT="$(tool "$P" --check --link "$LINK" --share-name music)"; rc=$?
ck "drift: exit 1" "$rc" "1"
ck "drift counted (any UUID case)" "$(has "$OUT" "drift under mac-volume://$D/: playlist lines 1, metadb rows 2,")" "1"
ck "drift playlist named" "$(has "$OUT" "playlists: playlist-bbb.fplite")" "1"
ck "not-ours volume not drift" "$(has "$OUT" "drift under mac-volume://$E/")" "0"
ck "FAILED line suggests the fold" "$(last "$OUT" | grep -c "^FAILED: drift found: 3 values under 1 prefix.*--from 'mac-volume://$D/'")" "1"

echo "=== 5. rollback restores byte-identical files ==="
ck "manifest records the rewritten playlists" \
   "$("$PY" -c 'import json, sys; print(" ".join(json.load(open(sys.argv[1]))["rewritten"]))' "$B1/manifest.json")" \
   "playlists-v2.0/playlist-aaa.fplite playlists-v2.0/playlist-ccc.fplite"
OUT="$(tool "$P" --rollback "$B1")"; rc=$?
ck "exit 0" "$rc" "0"
ck "final OK line" "$(last "$OUT" | grep -c '^OK: rolled back')" "1"
ck "warns: metadb changed since the migration" "$(has "$OUT" 'WARNING: changed since the migration: metadb.sqlite.')" "1"
ck "unchanged rewritten playlists not in the warning" "$(printf '%s\n' "$OUT" | grep WARNING | grep -c "playlist-")" "0"
ck "only the rewritten playlists restored" "$(has "$OUT" 'restoring the 2 playlists the migration rewrote; the other 1 are left')" "1"
ck "untouched playlist keeps its post-migration edit" \
   "$(tail -1 "$P/playlists-v2.0/playlist-bbb.fplite")" "mac-volume://$D/music.hq/new.flac"
cp "$T/base/playlists-v2.0/playlist-bbb.fplite" "$P/playlists-v2.0/playlist-bbb.fplite"   # drop that edit
ck "everything else = pre-apply state" "$(treesum "$P")" "$ORIG"
ASIDE="$P.bk/pre-rollback"
ck "replaced files kept aside, next to the backup" "$(sqlite3 "$ASIDE/metadb.sqlite" "SELECT count(*) FROM metadb WHERE name LIKE '%new.flac'")" "1"
ck "output names the aside" "$(has "$OUT" "the files they replaced are in $ASIDE;")" "1"
ck "backup folder: backup + aside" "$(bkls "$P")" "pre-rollback shadow-link "
ck "no staged leftovers" "$(leftovers "$P")" "0"

echo "=== 6. a failed swap step restores every item from the backup ==="
P="$T/p2"; fresh "$P"
OUT="$(FAILSWAP=3 migrate "$P" --apply)"; rc=$?
ck "exit 1" "$rc" "1"
ck "FAILED, all restored" "$(last "$OUT")" "FAILED: swap failed; all 4 items restored from the backup, byte-identical"
ck "profile byte-identical to before" "$(treesum "$P")" "$ORIG"
ck "no staged leftovers" "$(leftovers "$P")" "0"
ck "backup kept" "$(bkls "$P")|$(ls "$P.bk/shadow-link" | grep -c manifest.json)" "shadow-link |1"

echo "=== 7. a failed rollback swap is undone ==="
P="$T/p3"; fresh "$P"
migrate "$P" --apply >/dev/null; B3="$P.bk/shadow-link"
POST="$(treesum "$P")"
OUT="$(FAILSWAP=2 tool "$P" --rollback "$B3")"; rc=$?
ck "exit 1" "$rc" "1"
ck "FAILED, undone" "$(last "$OUT")" "FAILED: rollback swap failed; the profile is as it was before the rollback"
ck "profile = post-apply state" "$(treesum "$P")" "$POST"
ck "no staged leftovers" "$(leftovers "$P")" "0"
ck "no aside left behind" "$(bkls "$P")" "shadow-link "
OUT="$(tool "$P" --rollback "$B3")"; rc=$?
ck "retry succeeds" "$rc" "0"
ck "nothing changed since the migration: no warning" "$(has "$OUT" 'WARNING')" "0"
ck "profile = pre-apply state" "$(treesum "$P")" "$ORIG"

echo "=== 8. live profile: refused while foobar2000 runs ==="
P="$T/p4"; fresh "$P"; STRICT="$(treesum "$P" strict)"
OUT="$(LIVE="$P" FAKE='^foobar2000$' migrate "$P" --apply)"; rc=$?
ck "apply exit 1" "$rc" "1"
ck "says why" "$(last "$OUT" | grep -c 'foobar2000 is running')" "1"
ln -s "$P" "$T/p4link"
OUT="$(LIVE="$P" FAKE='^foobar2000$' migrate "$T/p4link" --apply)"; rc=$?
ck "same profile by another path: refused" "$(last "$OUT" | grep -c 'foobar2000 is running')" "1"
OUT="$(LIVE="$P" FAKE='^foobar2000$' tool "$P" --rollback "$B3")"; rc=$?
ck "rollback refused too" "$(last "$OUT" | grep -c 'rollback refused: foobar2000 is running')" "1"
OUT="$(LIVE="$P" FAKE='^foobar2000$' migrate "$P" --dry-run)"; rc=$?
ck "dry run still allowed, with a note" "$rc|$(has "$OUT" 'note: --apply would refuse: foobar2000 is running')" "0|1"
ck "nothing written" "$(treesum "$P" strict)" "$STRICT"

echo "=== 9. refused while plorg's migrator is pending or running ==="
touch "$T/mig/plorg_metadb_migration_4242.sql"
OUT="$(LIVE="$P" migrate "$P" --apply)"; rc=$?
ck "staged SQL: exit 1" "$rc" "1"
ck "staged SQL: says why" "$(last "$OUT" | grep -c "migrator is pending or running (staged migration SQL")" "1"
OUT="$(migrate "$P" --dry-run)"
ck "other profile: only a note" "$(has "$OUT" "note: plorg's metadb migrator is pending for the live profile")" "1"
rm -f "$T/mig/plorg_metadb_migration_4242.sql"
OUT="$(LIVE="$P" FAKE='plorg_metadb_migration_' migrate "$P" --apply)"; rc=$?
ck "migrator process: refused" "$rc|$(last "$OUT" | grep -c 'migrator process(es) running')" "1|1"
ck "nothing written" "$(treesum "$P" strict)" "$STRICT"
touch "$P/metadb.sqlite.plorg-work"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "migrator work file in the profile: refused" "$rc|$(last "$OUT" | grep -c 'plorg-work exists')" "1|1"
rm -f "$P/metadb.sqlite.plorg-work"

echo "=== 10. non-empty WAL refused ==="
printf 'x' > "$P/metadb.sqlite-wal"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "exit 1" "$rc|$(last "$OUT" | grep -c 'metadb.sqlite-wal is not empty')" "1|1"
ck "no backup made" "$(bkls "$P")" ""
rm -f "$P/metadb.sqlite-wal"

echo "=== 11. malformed folders file refused ==="
P="$T/p5"; fresh "$P"; printf '\0' >> "$P/library-v2.0/folders"; STRICT="$(treesum "$P" strict)"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "dry run exit 1" "$rc|$(last "$OUT" | grep -c 'does not have the expected layout (5 bytes after the entries')" "1|1"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "apply exit 1" "$rc" "1"
ck "nothing written" "$(treesum "$P" strict)" "$STRICT"

echo "=== 12. BPM formula mismatch aborts ==="
P="$T/p6"; fresh "$P"
q "$P" "UPDATE $BPMT SET key = key + 1 WHERE filename LIKE '%/one.flac'"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "exit 1, says why" "$rc|$(last "$OUT" | grep -c 'does not match the path-hash formula')" "1|1"

echo "=== 12b. BPM key under another registry volume ID: accepted and re-keyed ==="
# plorg's migrator renamed rows to a new volume ID without re-keying them: the
# key (and its grid) is still the hash of the same path under the old ID, D.
P="$T/p6b"; fresh "$P"
old="mac-volume://$A/music.hq/Artist/one.flac"; sib="mac-volume://$D/music.hq/Artist/one.flac"
new="${PL}music.hq/Artist/one.flac"
KO="$(bpm_key_sh "$old|0")"; KS="$(bpm_key_sh "$sib|0")"
q "$P" "UPDATE $BPMT SET key = $KS WHERE filename = '0+$old'; UPDATE ${BPMT}_data SET key = $KS WHERE key = $KO"
ck "fixture: row and grid now at the sibling key" \
   "$(q "$P" "SELECT count(*) FROM $BPMT WHERE key=$KS")|$(q "$P" "SELECT value FROM ${BPMT}_data WHERE key=$KS")" "1|grid-one"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "dry run exit 0" "$rc|$(last "$OUT" | grep -c '^OK: dry run')" "0|1"
ck "sibling ID reported" "$(has "$OUT" "keyed under $D: 1 rows")" "1"
ck "formula line counts it" \
   "$(has "$OUT" 'key formula verified on 15 of 15 rows (all rewritten rows match, 1 of them under another volume ID)')" "1"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "apply exit 0" "$rc|$(last "$OUT" | grep -c '^OK: migrated 8 playlist lines, 43 metadb values')" "0|1"
ck "row re-keyed to the link path (md5 in bash)" "$(q "$P" "SELECT key FROM $BPMT WHERE filename='0+$new'")" "$(bpm_key_sh "$new|0")"
ck "grid moved to the new key" "$(q "$P" "SELECT value FROM ${BPMT}_data WHERE key=$(bpm_key_sh "$new|0")")" "grid-one"
ck "no grid left at the sibling key" "$(q "$P" "SELECT count(*) FROM ${BPMT}_data WHERE key=$KS")" "0"
ck "BPM rows = normal run" "$(q "$P" "SELECT key||'|'||filename FROM $BPMT" | sorted)" "$(sorted < "$T/exp/bpm_rows.txt")"
ck "BPM grids = normal run" "$(q "$P" "SELECT key||'|'||lower(hex(value)) FROM ${BPMT}_data" | sorted)" \
   "$(sorted < "$T/exp/bpm_data.txt")"

echo "=== 13. unpack self-check ==="
P="$T/p7"; fresh "$P"
span="mac-volume://$A/music.local/x/__prep.rar"; n=${#span}
q "$P" "UPDATE metadb SET name = replace(name, 'rar|$n|', 'rar|$((n + 1))|') WHERE name LIKE '%(02) Track.flac'"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "wrong length: exit 1" "$rc|$(last "$OUT" | grep -c 'unpack self-check failed .* does not end on a')" "1|1"
# A length that fits only when counted in characters (non-ASCII archive path):
# foobar2000 counts bytes, so such a row is malformed.
chars() { "$PY" -c 'import sys; print(len(sys.argv[1]))' "$1"; }
P="$T/p8"; fresh "$P"
other="mac-volume://$B/Dvořák/a.rar"
q "$P" "INSERT INTO metadb (name) VALUES ('0+unpack://rar|$(chars "$other")|$other|t.flac')"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "character count outside --from: warning only" "$rc|$(has "$OUT" 'warning: 1 archive rows outside the --from prefixes')" "0|1"
mine="mac-volume://$A/music.local/Dvořák/a.rar"
q "$P" "INSERT INTO metadb (name) VALUES ('0+unpack://rar|$(chars "$mine")|$mine|t.flac')"
OUT="$(migrate "$P" --dry-run)"; rc=$?
ck "character count under --from: refused" "$rc|$(last "$OUT" | grep -c 'fits only when counted as characters, but foobar2000 counts UTF-8 bytes')" "1|1"

echo "=== 14. WAL-mode metadb (empty -wal/-shm left behind, as macOS SQLite does) ==="
mkwal() { fresh "$1"; "$PY" -c "import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute('PRAGMA journal_mode=wal'); c.execute('PRAGMA wal_checkpoint(TRUNCATE)'); c.close()" "$1/metadb.sqlite"; }
P="$T/p9"; mkwal "$P"; WALORIG="$(treesum "$P")"
OUT="$(FAILSWAP=2 migrate "$P" --apply)"; rc=$?
ck "failed swap at the sidecar step: exit 1" "$rc" "1"
ck "restored byte-identical, sidecars included" "$(treesum "$P")" "$WALORIG"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "apply exit 0" "$rc" "0"
ck "old sidecars gone, no staged leftovers" "$(ls "$P" | grep -c 'metadb.sqlite-')|$(leftovers "$P")" "0|0"
ck "backup has the sidecars" "$(ls "$P.bk/shadow-link/" | grep -c 'metadb.sqlite-')" "2"
ck "still WAL mode" "$(xxd -s 18 -l 2 -p "$P/metadb.sqlite")" "0202"
ck "metadb names" "$(q "$P" 'SELECT name FROM metadb' | sorted)" "$(sorted < "$T/exp/metadb_names.txt")"
P="$T/p10"; mkwal "$P"; rm -f "$P/metadb.sqlite-wal" "$P/metadb.sqlite-shm"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "WAL database without sidecars: apply exit 0" "$rc" "0"

echo "=== 15. rollback after config.sqlite changed (volume registry pruned) ==="
prune_a() { sqlite3 "$1/config.sqlite" "DELETE FROM configStrings WHERE name LIKE 'mac.volume.$A.%';
                                          DELETE FROM configBlobs WHERE name LIKE 'mac.volume.$A.%';"; }
P="$T/p11"; fresh "$P"; migrate "$P" --apply >/dev/null; B="$P.bk/shadow-link"
prune_a "$P"; PRUNED="$(/sbin/md5 -q "$P/config.sqlite")"; STRICT="$(treesum "$P" strict)"
OUT="$(tool "$P" --rollback "$B")"; rc=$?
ck "no flag: refused" "$rc|$(last "$OUT" | grep -c 'config.sqlite differs from the backup.*--restore-config.*--keep-config')" "1|1"
ck "no flag: nothing written" "$(treesum "$P" strict)" "$STRICT"
OUT="$(tool "$P" --rollback "$B" --keep-config)"; rc=$?
ck "--keep-config: exit 0 with a WARNING" "$rc|$(has "$OUT" 'WARNING: config.sqlite differs from the backup and is kept')" "0|1"
ck "--keep-config: config untouched" "$(/sbin/md5 -q "$P/config.sqlite")" "$PRUNED"
cmp -s "$P/metadb.sqlite" "$T/base/metadb.sqlite"; ck "--keep-config: metadb restored" "$?" "0"
P="$T/p12"; fresh "$P"; migrate "$P" --apply >/dev/null; B="$P.bk/shadow-link"
prune_a "$P"
printf 'tidal://track/999\n' >> "$P/playlists-v2.0/playlist-aaa.fplite"   # a rewritten playlist, edited since
OUT="$(tool "$P" --rollback "$B" --restore-config)"; rc=$?
ck "--restore-config: exit 0" "$rc|$(last "$OUT" | grep -c '^OK: rolled back')" "0|1"
ck "warns: edited rewritten playlist" "$(has "$OUT" 'WARNING: changed since the migration: playlists-v2.0/playlist-aaa.fplite.')" "1"
ck "its current version kept aside" "$(tail -1 "$P.bk/pre-rollback/playlists-v2.0/playlist-aaa.fplite")" "tidal://track/999"
cmp -s "$P/config.sqlite" "$T/base/config.sqlite"; ck "--restore-config: config byte-identical to the backup" "$?" "0"
ck "--restore-config: pruned config kept aside" \
   "$(sqlite3 "$P.bk/pre-rollback/config.sqlite" "SELECT count(*) FROM configStrings WHERE name LIKE 'mac.volume.$A.%'")" "0"
ck "--restore-config: profile = pre-apply state" "$(treesum "$P")" "$ORIG"
tool "$P" --dry-run --link "$LINK" --from "$FROM_A" --keep-config >/dev/null; rc=$?
ck "config flag without --rollback is a usage error" "$rc" "2"

echo "=== 16. crash during the swap: --apply refuses, --rollback cleans up and restores ==="
P="$T/p13"; fresh "$P"
OUT="$(CRASH=3 migrate "$P" --apply)"; rc=$?
ck "process died mid-swap" "$rc" "70"
ck "it left staged files" "$(leftovers "$P")" "2"
B="$P.bk/shadow-link"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "apply refuses and names the rollback" "$rc|$(last "$OUT" | grep -c "Run --rollback '$B': it removes them")" "1|1"
OUT="$(tool "$P" --rollback "$B")"; rc=$?
ck "rollback removes the leftovers and succeeds" "$rc|$(has "$OUT" 'removed leftover of an unfinished run')" "0|2"
ck "no post-swap record: says so" "$(has "$OUT" 'no record of the profile right after the migration')" "1"
ck "profile byte-identical to before" "$(treesum "$P")" "$ORIG"
ck "no staged leftovers" "$(leftovers "$P")" "0"

echo "=== 17. argument checks ==="
OUT="$(tool "$T/p1" --dry-run --link "$LINK" --from "mac-volume://$A")"; rc=$?
ck "prefix without trailing slash refused" "$rc|$(last "$OUT" | grep -c 'must be mac-volume')" "1|1"
OUT="$(tool "$T/p1" --dry-run --link "$LINK" --from "file://$T/home/")"; rc=$?
ck "prefix overlapping the link refused" "$rc|$(last "$OUT" | grep -c 'overlaps the link')" "1|1"
tool "$T/p1" --apply --link "$LINK" >/dev/null; rc=$?
ck "missing --from is a usage error" "$rc" "2"
OUT="$(tool "$T/p1" --apply --link "$LINK" --from "$FROM_A")"; rc=$?
ck "--apply without --backup-dir is a usage error" "$rc|$(has "$OUT" 'needs --backup-dir')" "2|1"
tool "$T/p1" --check --backup-dir "$T/p1.bk" >/dev/null; rc=$?
ck "--backup-dir with --check is a usage error" "$rc" "2"

echo "=== 18. one backup: the next apply that changes something replaces it ==="
P="$T/p14"; fresh "$P"
migrate "$P" --apply >/dev/null
M1="$(md5of "$P.bk/shadow-link/manifest.json")"
q "$P" "INSERT INTO metadb (name) VALUES ('0+${FROM_A}music.hq/late.flac')"
cp "$P/metadb.sqlite" "$T/p14-before2.sqlite"
OUT="$(migrate "$P" --apply)"; rc=$?
ck "second apply: exit 0" "$rc|$(last "$OUT" | grep -c '^OK: migrated 0 playlist lines, 1 metadb values')" "0|1"
ck "still one backup, no .new or .old" "$(bkls "$P")" "shadow-link "
cmp -s "$P.bk/shadow-link/metadb.sqlite" "$T/p14-before2.sqlite"; ck "it holds the state before the second run" "$?" "0"
ck "manifest replaced" "$([ "$(md5of "$P.bk/shadow-link/manifest.json")" != "$M1" ] && echo yes)" "yes"
ck "nothing inside the profile" "$(inprofile "$P")|$(leftovers "$P")" "0|0"
OUT="$(tool "$P" --rollback "$P.bk")"; rc=$?
ck "--rollback given the backup folder: points at the backup" "$rc|$(last "$OUT" | grep -c "(the backup is $P.bk/shadow-link)")" "1|1"

echo "=== 19. crash between the two backup renames ==="
q "$P" "INSERT INTO metadb (name) VALUES ('0+${FROM_A}music.hq/late2.flac')"
STRICT="$(treesum "$P" strict)"
OUT="$(CRASHROT=1 migrate "$P" --apply)"; rc=$?
ck "process died between the renames" "$rc" "70"
ck "left .new and .old, no backup in place" "$(bkls "$P")" "shadow-link.new shadow-link.old "
ck "profile not written" "$(treesum "$P" strict)" "$STRICT"
q "$P" "DELETE FROM metadb WHERE name LIKE '%/late2.flac'"    # so the next run stops after the recovery
OUT="$(migrate "$P" --apply)"; rc=$?
ck "next apply: exit 0, nothing to change" "$rc|$(last "$OUT")" "0|OK: nothing to change"
ck "it put the previous backup back" "$(has "$OUT" "put the previous backup back in place (a run stopped between two renames): $P.bk/shadow-link")" "1"
ck "and removed the unfinished one" "$(has "$OUT" "removed an unfinished backup: $P.bk/shadow-link.new")" "1"
ck "one backup again" "$(bkls "$P")" "shadow-link "
cmp -s "$P.bk/shadow-link/metadb.sqlite" "$T/p14-before2.sqlite"; ck "it is the previous backup" "$?" "0"
cp -R "$P.bk/shadow-link" "$P.bk/shadow-link.old"     # a crash after the second rename
OUT="$(migrate "$P" --apply)"; rc=$?
ck "a leftover .old next to the backup is removed" "$rc|$(has "$OUT" 'removed a replaced backup')|$(bkls "$P")" "0|1|shadow-link "

echo "=== 20. a failed backup keeps the previous one ==="
q "$P" "INSERT INTO metadb (name) VALUES ('0+${FROM_A}music.hq/late3.flac')"
M2="$(md5of "$P.bk/shadow-link/manifest.json")"; STRICT="$(treesum "$P" strict)"
chmod 000 "$P/library-v2.0/0123456789ABCDEF/content.sqlite"
OUT="$(migrate "$P" --apply)"; rc=$?
chmod 644 "$P/library-v2.0/0123456789ABCDEF/content.sqlite"
ck "exit 1, says so" "$rc|$(last "$OUT" | grep -c "^FAILED: backup failed (.*); nothing was changed, $P.bk/shadow-link is as it was")" "1|1"
ck "previous backup kept, no .new left" "$(md5of "$P.bk/shadow-link/manifest.json")|$(bkls "$P")" "$M2|shadow-link "
ck "profile not written" "$(treesum "$P" strict)" "$STRICT"

echo "=== 21. --backup-dir refused inside a profile or on another volume ==="
P="$T/p15"; fresh "$P"; STRICT="$(treesum "$P" strict)"
OUT="$(BKD="$P/bk" migrate "$P" --apply)"; rc=$?
ck "inside the profile: refused" "$rc|$(last "$OUT" | grep -c "^FAILED: --backup-dir refused: $P/bk is inside the profile")" "1|1"
OUT="$(BKD="$P" migrate "$P" --apply)"; rc=$?
ck "the profile itself: refused" "$rc|$(last "$OUT" | grep -c "is inside the profile")" "1|1"
ln -s "$P/playlists-v2.0" "$T/p15-pl"
OUT="$(BKD="$T/p15-pl/bk" migrate "$P" --apply)"; rc=$?
ck "inside the profile through a symlink: refused" "$rc|$(last "$OUT" | grep -c "is inside the profile")" "1|1"
mkdir -p "$T/livep"
OUT="$(LIVE="$T/livep" BKD="$T/livep/x/bk" migrate "$P" --apply)"; rc=$?
ck "inside the live profile: refused" "$rc|$(last "$OUT" | grep -c "is inside the live foobar2000 profile $T/livep")" "1|1"
# /dev is devfs, a volume of its own on every Mac: a real second volume, and
# not writable, so even a broken check could not leave anything there.
OUT="$(BKD="/dev/plorg-shadow-link-test" migrate "$P" --apply)"; rc=$?
ck "another volume: refused" "$rc|$(last "$OUT" | grep -c "is on another volume than the profile")" "1|1"
ck "nothing written" "$(treesum "$P" strict)|$(ls "$T/livep" | wc -l | tr -d ' ')|$(bkls "$P")" "$STRICT|0|"
OUT="$(migrate "$P" --dry-run --backup-dir "$P/bk")"; rc=$?
ck "dry run: a note, exit 0" "$rc|$(has "$OUT" "note: --apply would refuse: --backup-dir $P/bk is inside the profile")" "0|1"

echo "=== 22. backups are APFS clones; the fallback copies ==="
P="$T/p16"; fresh "$P"
OUT="$(migrate "$P" --apply)"; rc=$?
if is_apfs "$T"; then
    ck "clone: exit 0, backup cloned" "$rc|$(has "$OUT" "backup: $P.bk/shadow-link (7 files, cloned)")" "0|1"
else
    echo "  (skip) $T is not on APFS: clone not checked"
fi
P2="$T/p17"; fresh "$P2"
OUT="$(NOCLONE=1 migrate "$P2" --apply)"; rc=$?
ck "fallback: exit 0, backup copied" "$rc|$(has "$OUT" "backup: $P2.bk/shadow-link (7 files, copied)")" "0|1"
files_of() { "$PY" -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))["files"], sort_keys=True))' "$1/manifest.json"; }
ck "both backups hold the same files" "$(files_of "$P.bk/shadow-link")" "$(files_of "$P2.bk/shadow-link")"
ck "both migrate the same" "$(treesum "$P")" "$(treesum "$P2")"
OUT="$(NOCLONE=1 tool "$P2" --rollback "$P2.bk/shadow-link")"; rc=$?
ck "fallback rollback: byte-identical" "$rc|$(treesum "$P2")" "0|$ORIG"

echo "=== 23. rollback aside: replaces the older one, survives a failed rollback ==="
P="$T/p18"; fresh "$P"
migrate "$P" --apply >/dev/null
tool "$P" --rollback "$P.bk/shadow-link" >/dev/null
touch "$P.bk/pre-rollback/marker-first"
migrate "$P" --apply >/dev/null
POST="$(treesum "$P")"
OUT="$(FAILSWAP=2 tool "$P" --rollback "$P.bk/shadow-link")"; rc=$?
ck "failed rollback: undone" "$rc|$(treesum "$P")" "1|$POST"
ck "older aside survives it" "$(ls "$P.bk/pre-rollback" | grep -c marker-first)" "1"
ck "no pre-rollback.new left" "$(bkls "$P")" "pre-rollback shadow-link "
mkdir "$P.bk/pre-rollback.new"
OUT="$(tool "$P" --rollback "$P.bk/shadow-link")"; rc=$?
ck "leftover pre-rollback.new: refused" "$rc|$(last "$OUT" | grep -c "pre-rollback.new exists: an earlier rollback did not finish")" "1|1"
ck "nothing written" "$(treesum "$P")" "$POST"
rmdir "$P.bk/pre-rollback.new"
OUT="$(tool "$P" --rollback "$P.bk/shadow-link")"; rc=$?
ck "retry: exit 0" "$rc|$(treesum "$P")" "0|$ORIG"
ck "older aside replaced" "$(ls "$P.bk/pre-rollback" | grep -c marker-first)|$(bkls "$P")" "0|pre-rollback shadow-link "
ck "new aside holds the migrated metadb" "$(sqlite3 "$P.bk/pre-rollback/metadb.sqlite" "SELECT count(*) FROM metadb WHERE name LIKE '%$PL%'")" "$(q "$T/p16" "SELECT count(*) FROM metadb WHERE name LIKE '%$PL%'")"

echo "=== 24. rollback from a backup in the old layout (inside the profile) ==="
P="$T/p19"; fresh "$P"
migrate "$P" --apply >/dev/null
OLD="$P/shadow-link-backup-20260101-000000"
mv "$P.bk/shadow-link" "$OLD"
"$PY" - "$OLD/manifest.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
m["profile"] = "/nonexistent/old/profile"   # only its place inside the profile vouches for it
del m["post_swap"]
json.dump(m, open(sys.argv[1], "w"))
PY
OUT="$(tool "$P" --rollback "$OLD")"; rc=$?
ck "old layout: exit 0" "$rc|$(last "$OUT" | grep -c '^OK: rolled back')" "0|1"
ck "aside next to that backup" "$(has "$OUT" "the files they replaced are in $P/pre-rollback;")" "1"
mv "$P/pre-rollback" "$T/p19-aside"
ck "profile = pre-apply state" "$(treesum "$P")" "$ORIG"

echo "=== 25. rollback after the profile was renamed ==="
P="$T/p20"; fresh "$P"
migrate "$P" --apply >/dev/null
mv "$P" "$T/p20-renamed"
OUT="$(tool "$T/p20-renamed" --rollback "$P.bk/shadow-link")"; rc=$?
ck "accepted by the post-swap metadb fingerprint" "$rc|$(has "$OUT" "accepted because $T/p20-renamed/metadb.sqlite is still the metadb that migration swapped in")" "0|1"
ck "profile = pre-apply state" "$(treesum "$T/p20-renamed")" "$ORIG"
P="$T/p21"; fresh "$P"
migrate "$P" --apply >/dev/null
mv "$P" "$T/p21-renamed"
q "$T/p21-renamed" "INSERT INTO metadb (name) VALUES ('0+tidal://track/1')"
STRICT="$(treesum "$T/p21-renamed" strict)"
OUT="$(tool "$T/p21-renamed" --rollback "$P.bk/shadow-link")"; rc=$?
ck "metadb changed since: refused" "$rc|$(last "$OUT" | grep -c "was made for .*/p21, not $T/p21-renamed")" "1|1"
ck "nothing written" "$(treesum "$T/p21-renamed" strict)" "$STRICT"

echo "=== 26. another profile: refused while a process has its metadb open (real lsof) ==="
P="$T/p22"; fresh "$P"; STRICT="$(treesum "$P" strict)"
( exec 9<"$P/metadb.sqlite"; exec sleep 30 ) & HOLD=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do /usr/sbin/lsof -t -w -- "$P/metadb.sqlite" >/dev/null && break; sleep 0.2; done
OUT="$(REAL_LSOF=1 migrate "$P" --apply)"; rc=$?
ck "apply refused, names the process" "$rc|$(last "$OUT" | grep -c "^FAILED: apply refused: $P/metadb.sqlite is open in process $HOLD")" "1|1"
OUT="$(REAL_LSOF=1 migrate "$P" --dry-run)"; rc=$?
ck "dry run: a note" "$rc|$(has "$OUT" "note: --apply would refuse: $P/metadb.sqlite is open in process $HOLD")" "0|1"
OUT="$(REAL_LSOF=1 LIVE="$P" migrate "$P" --dry-run)"
ck "live profile: pgrep only, no lsof" "$(has "$OUT" "is open in process")" "0"
kill "$HOLD" 2>/dev/null; wait "$HOLD" 2>/dev/null
ck "nothing written" "$(treesum "$P" strict)" "$STRICT"
OUT="$(REAL_LSOF=1 migrate "$P" --apply)"; rc=$?
ck "once it is closed: apply exit 0" "$rc" "0"

echo; printf ' RESULT: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
