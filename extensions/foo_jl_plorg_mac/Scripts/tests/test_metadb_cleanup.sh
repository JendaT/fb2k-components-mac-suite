#!/bin/bash
# Runs metadb_cleanup.sh against a small synthetic profile through its
# PLORG_FB2K_DIR seam. HOME and TMPDIR point into the mktemp folder, so the
# live profile is never the target and nothing is written outside the folder.
set -u
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/metadb_cleanup.sh"
T="$(mktemp -d -t plorgcleanuptest)"
trap 'chmod -R u+rwX "$T" 2>/dev/null; rm -rf "$T"' EXIT
PASS=0; FAIL=0
ck() { if [ "$2" = "$3" ]; then PASS=$((PASS+1)); echo "  ok   $1"; else FAIL=$((FAIL+1)); echo "  FAIL $1: expected '$3', got '$2'"; fi; }
has() { printf '%s\n' "$1" | grep -cF -- "$2"; }

LIVE=11111111-2222-3333-4444-555555555555     # referenced by a playlist: kept
DEAD1=AAAAAAAA-0000-1111-2222-333333333333    # unreferenced: deleted
DEAD2=BBBBBBBB-4444-5555-6666-777777777777    # added before the second run
IDX=metadb_index_C653739F_14B3_4EF2_819B_A3E2883230AE

mkprofile() {
    local d="$1"; rm -rf "$d" "$d.bk"; mkdir -p "$d/playlists-v2.0"
    sqlite3 "$d/metadb.sqlite" "
      CREATE TABLE metadb (name TEXT UNIQUE PRIMARY KEY NOT NULL, info BLOB);
      CREATE TABLE $IDX (key INTEGER NOT NULL, filename TEXT NOT NULL UNIQUE PRIMARY KEY);
      CREATE TABLE ${IDX}_data (key INTEGER NOT NULL PRIMARY KEY UNIQUE, value BLOB);
      INSERT INTO metadb VALUES ('0+mac-volume://$LIVE/a.flac', x'01'), ('0+mac-volume://$LIVE/b.flac', x'02'),
        ('0+mac-volume://$DEAD1/a.flac', randomblob(8192)), ('0+mac-volume://$DEAD1/b.flac', randomblob(8192));
      INSERT INTO $IDX VALUES (1, '0+mac-volume://$LIVE/a.flac'), (2, '0+mac-volume://$DEAD1/a.flac');
      INSERT INTO ${IDX}_data VALUES (1, x'aa'), (2, x'bb');"
    printf 'mac-volume://%s/a.flac\n' "$LIVE" > "$d/playlists-v2.0/playlist-1.fplite"
}
# clean PROFILE ARGS...
clean() { local p="$1"; shift; HOME="$T" TMPDIR="$T" PLORG_FB2K_DIR="$p" "$SCRIPT" "$@" 2>&1; }
rows() { sqlite3 "$1" "SELECT count(*) FROM metadb WHERE name LIKE '%$2%';"; }
lsbk() { ls -A "$1" 2>/dev/null | tr '\n' ' '; }
is_apfs() {
    local dev; dev="$(/usr/bin/stat -f %Sd "$1")"
    /sbin/mount | grep -q "^/dev/$dev on .* (apfs[,)]"
}

echo "=== 1. a backup folder is required for a run that writes ==="
P="$T/p1"; mkprofile "$P"; SUM="$(/sbin/md5 -q "$P/metadb.sqlite")"
OUT="$(clean "$P" --yes)"; rc=$?
ck "no --backup-dir, no --no-backup: exit 2" "$rc|$(has "$OUT" 'Name a backup folder with --backup-dir DIR')" "2|1"
OUT="$(clean "$P" --yes --no-backup --backup-dir "$T/bk")"; rc=$?
ck "--backup-dir with --no-backup: exit 2" "$rc" "2"
OUT="$(clean "$P" --dry-run)"; rc=$?
ck "dry run needs none" "$rc|$(has "$OUT" 'Dry run - no changes made.')" "0|1"
ck "nothing written" "$(/sbin/md5 -q "$P/metadb.sqlite")|$(ls "$P" | tr '\n' ' ')" "$SUM|metadb.sqlite playlists-v2.0 "

echo "=== 2. --backup-dir refused inside a profile or on another volume ==="
OUT="$(clean "$P" --yes --backup-dir "$P/bk")"; rc=$?
ck "inside the profile: refused" "$rc|$(has "$OUT" "ERROR: --backup-dir refused: $P/bk is inside the foobar2000 profile $P")" "1|1"
OUT="$(clean "$P" --yes --backup-dir "$P")"; rc=$?
ck "the profile itself: refused" "$rc|$(has "$OUT" 'is inside the foobar2000 profile')" "1|1"
ln -s "$P/playlists-v2.0" "$T/p1-pl"
OUT="$(clean "$P" --yes --backup-dir "$T/p1-pl/x/bk")"; rc=$?
ck "inside the profile through a symlink: refused" "$rc|$(has "$OUT" 'is inside the foobar2000 profile')" "1|1"
mkdir -p "$T/Library/foobar2000-v2"      # the live profile, as HOME=$T sees it
OUT="$(clean "$P" --yes --backup-dir "$T/Library/foobar2000-v2/bk")"; rc=$?
ck "inside the live profile: refused" "$rc|$(has "$OUT" "is inside the foobar2000 profile $T/Library/foobar2000-v2")" "1|1"
# /dev is devfs, a volume of its own on every Mac, and not writable.
OUT="$(clean "$P" --yes --backup-dir /dev/plorg-cleanup-test)"; rc=$?
ck "another volume: refused" "$rc|$(has "$OUT" 'is on another volume than')" "1|1"
OUT="$(clean "$P" --dry-run --backup-dir "$P/bk")"; rc=$?
ck "dry run checks it too" "$rc" "1"
ck "nothing written" "$(/sbin/md5 -q "$P/metadb.sqlite")|$(ls "$P" | tr '\n' ' ')|$(lsbk "$T/Library/foobar2000-v2")" \
   "$SUM|metadb.sqlite playlists-v2.0 |"

echo "=== 3. the backup goes to DIR/metadb.sqlite ==="
cp "$P/metadb.sqlite" "$T/p1-run1.sqlite"
OUT="$(clean "$P" --yes --backup-dir "$P.bk")"; rc=$?
ck "exit 0, Done" "$rc|$(printf '%s\n' "$OUT" | tail -1)" "0|Done."
ck "dead rows deleted, live kept" "$(rows "$P/metadb.sqlite" "$DEAD1")|$(rows "$P/metadb.sqlite" "$LIVE")" "0|2"
ck "integrity" "$(sqlite3 "$P/metadb.sqlite" 'PRAGMA quick_check;')" "ok"
cmp -s "$P.bk/metadb.sqlite" "$T/p1-run1.sqlite"; ck "backup = database before the run" "$?" "0"
ck "backup folder holds the backup only (no .new)" "$(lsbk "$P.bk")" "metadb.sqlite "
ck "nothing new in the profile" "$(ls "$P" | tr '\n' ' ')" "metadb.sqlite playlists-v2.0 "
if is_apfs "$T"; then
    ck "names the backup, APFS clone" "$(has "$OUT" "Backing up to $P.bk/metadb.sqlite (APFS clone) ...")" "1"
else
    ck "names the backup, copy" "$(has "$OUT" "Backing up to $P.bk/metadb.sqlite (copy) ...")" "1"
fi
ck "hint: where it is" "$(has "$OUT" "Backup kept at $P.bk/metadb.sqlite (the next run replaces it)")" "1"
ck "hint: how to delete it" "$(has "$OUT" "rm -f '$P.bk/metadb.sqlite' '$P.bk/metadb.sqlite-wal' '$P.bk/metadb.sqlite-shm'")" "1"

echo "=== 4. a second run replaces the backup ==="
sqlite3 "$P/metadb.sqlite" "INSERT INTO metadb VALUES ('0+mac-volume://$DEAD2/c.flac', randomblob(8192));"
cp "$P/metadb.sqlite" "$T/p1-run2.sqlite"
echo stale > "$P.bk/metadb.sqlite-wal"      # left by an earlier backup of a WAL database
echo half > "$P.bk/metadb.sqlite.new"       # left by an interrupted backup
OUT="$(clean "$P" --yes --backup-dir "$P.bk")"; rc=$?
ck "exit 0" "$rc|$(rows "$P/metadb.sqlite" "$DEAD2")" "0|0"
cmp -s "$P.bk/metadb.sqlite" "$T/p1-run2.sqlite"; ck "backup = database before the second run" "$?" "0"
ck "still one backup: stale -wal and .new gone" "$(lsbk "$P.bk")" "metadb.sqlite "

echo "=== 5. a failed cleanup names the backup in its restore hint ==="
sqlite3 "$P/metadb.sqlite" "INSERT INTO metadb VALUES ('0+mac-volume://$DEAD2/d.flac', x'03');"
chmod 444 "$P/metadb.sqlite"                 # sqlite3 can read it, not write it
OUT="$(clean "$P" --yes --backup-dir "$P.bk")"; rc=$?
chmod 644 "$P/metadb.sqlite"
ck "exit 1" "$rc|$(has "$OUT" 'ERROR: cleanup SQL run failed')" "1|1"
ck "hint: backup path" "$(has "$OUT" "  Backup: $P.bk/metadb.sqlite")" "1"
ck "hint: restore command" "$(has "$OUT" "  Restore: cp '$P.bk/metadb.sqlite' '$P/metadb.sqlite'")" "1"
ck "row still there" "$(rows "$P/metadb.sqlite" "$DEAD2")" "1"

echo "=== 6. --no-backup writes no backup ==="
P="$T/p2"; mkprofile "$P"
OUT="$(clean "$P" --yes --no-backup)"; rc=$?
ck "exit 0, rows deleted" "$rc|$(rows "$P/metadb.sqlite" "$DEAD1")" "0|0"
ck "no backup anywhere" "$(ls "$P" | tr '\n' ' ')|$(lsbk "$P.bk")|$(has "$OUT" 'Backup kept')" "metadb.sqlite playlists-v2.0 ||0"

echo; printf ' RESULT: %d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
