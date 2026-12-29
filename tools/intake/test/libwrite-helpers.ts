// Fixtures of the library tag write tests (src/libwrite.ts; tag-apply on a
// release in the library): fake FLAC files whose audio_hash key is their
// STREAMINFO MD5 and whose "tags" are a JSON metadata block after it, so a fake
// tag_io rewrites real bytes in place of mutagen while the key stays the
// same; placed releases (a library dir, a sidecar or none, the journal's
// placed record); file flags; snapshots for "nothing changed". Synthetic
// names and temp dirs only.

import { existsSync, lstatSync, mkdirSync, readdirSync, readFileSync, utimesSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { appendJournal, nextSeq } from "../src/journal.ts";
import { serializeSidecar } from "../src/sidecar.ts";
import type { TagField, TagIoClient, TagValues, TagWriteFile, TagWriteJob } from "../src/tagio.ts";
import { sha1Hex } from "../src/util.ts";
import { nextId, readOf, sidecar, type World } from "./tagapply-helpers.ts";

/** 2020-01-02T03:04:05Z: every library file's mtime, so a write that does not keep it shows. */
export const OLD_MTIME_S = 1577934245.5;

const MAGIC = "TAGS";
const HEAD = 4 + 4 + 34;
/** The "audio frames", the same length whatever the tags. */
const FRAMES = Buffer.alloc(200, 0x5a);

/** What follows STREAMINFO: the last metadata block (MAGIC, the tags as JSON), then the frames. */
function tagsAndFrames(tags: TagValues): Buffer {
  const body = Buffer.from(MAGIC + JSON.stringify(tags), "utf8");
  const head = Buffer.alloc(4);
  head.writeUInt32BE(body.length);
  head[0] = 0x80 | 2; // last metadata block, type 2 (APPLICATION)
  return Buffer.concat([head, body, FRAMES]);
}

/** A fake FLAC: `fLaC`, one STREAMINFO block holding `md5`, the tags' block and the frames. */
export function fakeFlac(md5: string, tags: TagValues): Buffer {
  const head = Buffer.alloc(HEAD);
  head.write("fLaC", 0, "latin1");
  head[7] = 34;
  Buffer.from(md5, "hex").copy(head, 8 + 18);
  return Buffer.concat([head, tagsAndFrames(tags)]);
}

/** The tags of a fake FLAC. */
export function fakeTags(path: string): TagValues {
  const b = readFileSync(path);
  const start = HEAD + 4;
  if (b.subarray(start, start + 4).toString("latin1") !== MAGIC) throw new Error(`not a fake FLAC: ${path}`);
  return JSON.parse(b.subarray(start + 4, start + b.readUIntBE(HEAD + 1, 3)).toString("utf8"));
}

/** Rewrite a fake FLAC's tags (an edit made elsewhere, e.g. in foobar2000), keeping its STREAMINFO. */
export function editFakeTags(path: string, tags: TagValues): void {
  const b = readFileSync(path);
  writeFileSync(path, Buffer.concat([b.subarray(0, HEAD), tagsAndFrames(tags)]));
}

const nfcKey = (v: readonly string[] | undefined) => JSON.stringify((v ?? []).map((s) => s.normalize("NFC")));

export interface FileTagIo extends TagIoClient {
  reads: { base: string; paths: string[] }[];
  writes: TagWriteJob[];
}

export interface FileTagIoOptions {
  /** Runs on every read (before it). */
  onRead?: () => void;
  /** Change the STREAMINFO MD5 of every written file (a writer that touches audio). */
  corrupt?: boolean;
  /** A per-file error for these paths, file unchanged. */
  fileError?: Record<string, string>;
}

/**
 * A tag_io over fake FLAC files: read gives their JSON tags; write sets each
 * field whose current value equals expect (after NFC) and reports the others
 * as conflicts, keeping the STREAMINFO; a file with nothing to change is not
 * rewritten, as tag_io does.
 */
export function fileTagIo(o: FileTagIoOptions = {}): FileTagIo {
  const reads: FileTagIo["reads"] = [];
  const writes: TagWriteJob[] = [];
  return {
    reads,
    writes,
    async read(base, paths) {
      o.onRead?.();
      reads.push({ base, paths });
      return { tag_io: 2, mutagen: "fake", files: paths.map((p) => readOf(p, { fields: fakeTags(join(base, p)) })) };
    },
    async write(job) {
      writes.push(job);
      const files: TagWriteFile[] = job.files.map((f) => {
        const path = join(job.base_dir, f.path);
        const err = o.fileError?.[f.path];
        if (err) return { path: f.path, written: [], conflict: {}, error: err, detail: null };
        const tags = fakeTags(path);
        const written: TagField[] = [];
        const conflict: TagValues = {};
        for (const [k, value] of Object.entries(f.set) as [TagField, string[]][]) {
          if (nfcKey(tags[k]) !== nfcKey(f.expect[k])) {
            conflict[k] = tags[k] ?? [];
            continue;
          }
          if (nfcKey(tags[k]) === nfcKey(value)) continue;
          if (value.length === 0) delete tags[k];
          else tags[k] = value;
          written.push(k);
        }
        if (written.length > 0 || o.corrupt) {
          const b = readFileSync(path);
          if (o.corrupt) b[8 + 18] = b[8 + 18]! ^ 0xff;
          writeFileSync(path, Buffer.concat([b.subarray(0, HEAD), tagsAndFrames(tags)]));
        }
        return { path: f.path, written, conflict, error: null, detail: null };
      });
      return { tag_io: 2, mutagen: "fake", files };
    },
  };
}

// ---------------------------------------------------------------- placed releases

export interface Placed {
  id: string;
  /** The library dir. */
  dir: string;
  /** The income root holding the sidecar; null without one. */
  root: string | null;
  sidecarPath: string | null;
  /** path -> audio_hash key. */
  keys: Record<string, string>;
}

export interface PlaceOptions {
  /** Default true. */
  sidecar?: boolean;
  status?: "placed" | "gc_done";
  /** The release dir's name under the tier root's [Example]/[Releases]. */
  name?: string;
  /** Recorded keys to use instead of the files' own (e.g. an `fsha1:` key: not writable). */
  keys?: Record<string, string>;
}

/**
 * A release intake placed: fake FLAC files with `files`' tags in a library
 * dir under the temp tier root (mtime OLD_MTIME_S), a sidecar in an income
 * root (unless `sidecar: false`), and the journal's placed record.
 */
export function placeRelease(w: World, files: Record<string, TagValues>, o: PlaceOptions = {}): Placed {
  const n = ++w.seq;
  const dir = join(w.tierRoot, "[Example]", "[Releases]", o.name ?? `Example Artist [2004] Example Album ${n}`);
  const keys: Record<string, string> = {};
  for (const [p, tags] of Object.entries(files)) {
    const md5 = sha1Hex(`${w.tmp}:${n}:${p}`).slice(0, 32);
    mkdirSync(dirname(join(dir, p)), { recursive: true });
    writeFileSync(join(dir, p), fakeFlac(md5, tags));
    utimesSync(join(dir, p), OLD_MTIME_S, OLD_MTIME_S);
    keys[p] = o.keys?.[p] ?? `flacmd5:${md5}`;
  }
  const id = nextId(w);
  let root: string | null = null;
  let sidecarPath: string | null = null;
  if (o.sidecar !== false) {
    root = join(w.income, `Placed ${n}`);
    mkdirSync(root, { recursive: true });
    sidecarPath = join(root, ".intake.json");
    const sc = sidecar(id, Object.entries(keys).map(([path, hash]) => ({ path, hash })), { status: o.status ?? "placed" });
    writeFileSync(sidecarPath, serializeSidecar(sc));
  }
  appendJournal(w.journalPath, {
    seq: nextSeq(w.journalPath), ts: "2026-11-26T00:00:00+01:00", event: "placed", sidecar_id: id, audio_hashes: Object.values(keys),
    target_path: dir, cli_version: "0.3.0",
  });
  return { id, dir, root, sidecarPath, keys };
}

// ---------------------------------------------------------------- flags and snapshots

const UCHG = 0x2;

/** The flags of `p` itself (lstat-like). */
export function flagsOf(p: string): number {
  const proc = Bun.spawnSync(["/usr/bin/stat", "-f", "%f", p]);
  if (proc.exitCode !== 0) throw new Error(`stat failed: ${proc.stderr.toString()}`);
  return Number(proc.stdout.toString().trim());
}

export const hasUchg = (p: string): boolean => (flagsOf(p) & UCHG) !== 0;

export function setUchg(p: string, on: boolean): void {
  const proc = Bun.spawnSync(["/usr/bin/chflags", on ? "uchg" : "nouchg", p]);
  if (proc.exitCode !== 0) throw new Error(`chflags failed: ${proc.stderr.toString()}`);
}

/** Clear uchg on everything under `dir` (test cleanup). */
export function clearUchgTree(dir: string): void {
  Bun.spawnSync(["/usr/bin/chflags", "-R", "nouchg", dir]);
}

/**
 * Every entry under `dir` (sorted): "dir <mode> <flags>" or "file <mode>
 * <flags> <mtimeMs> <sha1>". Equal snapshots: nothing changed, bytes, mtime
 * and flags included.
 */
export function snapshot(dir: string): Record<string, string> {
  const out: Record<string, string> = {};
  const walk = (d: string) => {
    for (const n of readdirSync(d).sort()) {
      const p = join(d, n);
      const st = lstatSync(p);
      const mode = (st.mode & 0o7777).toString(8);
      const rel = relative(dir, p);
      if (st.isDirectory()) {
        out[rel] = `dir ${mode} ${flagsOf(p) & UCHG}`;
        walk(p);
      } else {
        out[rel] = `file ${mode} ${flagsOf(p) & UCHG} ${st.mtimeMs} ${sha1Hex(new Uint8Array(readFileSync(p)))}`;
      }
    }
  };
  walk(dir);
  return out;
}

/** The undo store's root dir: one dir per album (src/undo.ts). */
export const undoRoot = (journalPath: string): string => join(dirname(journalPath), "intake-undo");

/** Every record file in the undo store, by undo id: its path, `<root>/<sidecar id>/<undo id>.json`. */
export function undoFiles(journalPath: string): Map<string, string> {
  const root = undoRoot(journalPath);
  const out = new Map<string, string>();
  if (!existsSync(root)) return out;
  for (const album of readdirSync(root).sort()) {
    for (const n of readdirSync(join(root, album)).sort()) if (/^u_[0-9a-f]{12}\.json$/.test(n)) out.set(n.slice(0, -5), join(root, album, n));
  }
  return out;
}

/** The names in `dir` starting with `.intake-tmp-` (none when it cannot be listed). */
export function tempDirsIn(dir: string): string[] {
  try {
    return readdirSync(dir).filter((n) => n.startsWith(".intake-tmp-")).sort();
  } catch {
    return [];
  }
}
