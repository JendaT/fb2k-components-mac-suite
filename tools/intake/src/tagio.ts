// Client for the tag I/O helper shim/tag_io.py (mutagen): read and write the
// v1 tag fields through per-format alias sets, with compare-and-set writes.
// The protocol (commands, JSON replies, refusals) is described in the
// helper's docstring. It runs under the interpreter rule of src/python.ts
// (never INTAKE_BEETS_SHIM, which is the shim's full command), through
// runTool with a time limit; the write job goes on its stdin, so no temp
// file is left behind.
//
// The helper script missing or not starting, mutagen missing, a timeout,
// unparseable output, a reply in another protocol (TAG_IO_PROTOCOL) or a
// refused invocation throw a TagIoError; later commands report it as
// E_TAG_WRITER. Per-file outcomes (conflicts, id3_unsupported,
// unsupported_format, ...) are data in the reply, not errors.

import { dirname } from "node:path";
import { runTool, type ToolRun } from "./proc.ts";
import { pythonInterpreter, type InterpreterOptions } from "./python.ts";
import { IS_COMPILED, requirementsHint, scriptMissing, shimScript } from "./shimdir.ts";

export const TAG_IO_SCRIPT = shimScript("tag_io.py");

/**
 * The helper protocol this client speaks (shim/tag_io.py PROTOCOL): a reply
 * with another `tag_io` number is refused (`tag_io_protocol`). 2: read gives
 * `id3_version` and `tidal` per file.
 */
export const TAG_IO_PROTOCOL = 2;

/** One helper run's time limit: a whole release's files, possibly rewritten over SMB. */
export const TAG_IO_TIMEOUT_MS = 300_000;

export const TAG_FIELDS = [
  "ALBUM",
  "ALBUMARTIST",
  "DATE",
  "LABEL",
  "CATALOGNUMBER",
  "TITLE",
  "ARTIST",
  "TRACKNUMBER",
  "DISCNUMBER",
  "MUSICBRAINZ_ALBUMID",
  "MUSICBRAINZ_TRACKID",
  "DISCOGS_RELEASE_ID",
] as const;

export type TagField = (typeof TAG_FIELDS)[number];

/**
 * The fields the tag comparison lists once per release (tag plan, "Fields
 * (v1)"): the album fields and the album-level ID tags.
 */
export const ALBUM_FIELDS = [
  "ALBUM", "ALBUMARTIST", "DATE", "LABEL", "CATALOGNUMBER", "MUSICBRAINZ_ALBUMID", "DISCOGS_RELEASE_ID",
] as const satisfies readonly TagField[];

/** The fields the tag comparison lists per file: the track fields and the track-level ID tag. */
export const TRACK_FIELDS = ["TITLE", "ARTIST", "TRACKNUMBER", "DISCNUMBER", "MUSICBRAINZ_TRACKID"] as const satisfies readonly TagField[];

/** Values are always lists; [] means the field is absent. */
export type TagValues = Partial<Record<TagField, string[]>>;

// ---- the writable rule (tag plan, "Tag writer and hash safety") ----

/**
 * Question 1, working default: tags are written only to files whose
 * audio_hash key survives a tag write. Every other key (`fsha1:`, a
 * whole-file SHA1: m4a, ogg, ape, wv, dff and the FLAC decoder fallback)
 * changes with any tag change, so such a file is not writable.
 */
export const WRITABLE_KEY_PREFIXES: readonly string[] = ["flacmd5:", "mp3sha1:", "pcmsha1:"];

export type NotWritableReason = "fsha1_key" | "id3_unsupported" | "unsupported_format" | "unreadable";

/**
 * Why tags cannot be written to a file with audio_hash `key` that tag_io
 * read as `file`, or null when they can: the key (WRITABLE_KEY_PREFIXES),
 * then tag_io's refusal (stacked or unusual ID3, as execute), then a read
 * error (a format tag_io cannot write, a file mutagen could not parse).
 */
export function notWritableReason(key: string, file: Pick<TagReadFile, "refused" | "error">): NotWritableReason | null {
  if (!WRITABLE_KEY_PREFIXES.some((p) => key.startsWith(p))) return "fsha1_key";
  if (file.refused) return "id3_unsupported";
  if (file.error === "unsupported_format") return "unsupported_format";
  if (file.error) return "unreadable";
  return null;
}

/** The helper's protocol version and the mutagen version it runs (null when mutagen is missing). */
export interface TagIoInfo {
  tag_io: number;
  mutagen: string | null;
}

export interface TagFieldRead {
  /** The alias the values were read from (e.g. "ALBUM ARTIST", "TPE2", "APE:Year"); null when absent. */
  alias: string | null;
  values: string[];
  /** Every other alias of the field present in the file, with its values. */
  other_aliases: Record<string, string[]>;
}

export interface TagReadFile {
  path: string;
  /** flac, mp3, mp4, ogg, opus, wav, aiff, dsf; null for an unsupported extension. */
  format: string | null;
  /** Every field, null when the file could not be read (`error`). */
  fields: Record<TagField, TagFieldRead> | null;
  /** Set when a write would be refused: `id3_unsupported` with the provenance writer's reason. */
  refused: { reason: "id3_unsupported"; detail: string } | null;
  /**
   * The major version of the file's ID3v2 tag (an MP3's head tag, the ID3
   * chunk of a WAV or AIFF, a DSF's metadata block); null when it has none,
   * for every other format, and for any other version byte.
   */
  id3_version: 2 | 3 | 4 | null;
  /** The file carries TIDAL_TRACK_ID or TIDAL_ALBUM_ID (Vorbis comment, ID3 TXXX, MP4 freeform); false when not read. */
  tidal: boolean;
  /** `unsupported_format`, `unreadable`. */
  error: string | null;
  detail: string | null;
}

export interface TagReadReply extends TagIoInfo {
  files: TagReadFile[];
}

export interface TagWriteJobFile {
  /** Relative to the job's base_dir. */
  path: string;
  set: TagValues;
  /** The value each `set` field must still have; a set field without one is an error for the file. */
  expect: TagValues;
}

export interface TagWriteJob {
  base_dir: string;
  files: TagWriteJobFile[];
}

export interface TagWriteFile {
  path: string;
  written: TagField[];
  /** Fields not written because their value no longer equals `expect`: the current value. */
  conflict: TagValues;
  /** `missing_expect`, `id3_unsupported`, `unsupported_format`, `unreadable`, `bad_value`, `write_failed`; the file is then unchanged (except a failed save). */
  error: string | null;
  detail: string | null;
}

export interface TagWriteReply extends TagIoInfo {
  files: TagWriteFile[];
}

export type TagIoFailure =
  | "tag_io_unavailable" // the script is missing, or the interpreter could not be started or ran nothing usable
  | "mutagen_unavailable"
  | "tag_io_timeout"
  | "tag_io_bad_output"
  | "tag_io_protocol" // the helper speaks another protocol than TAG_IO_PROTOCOL
  | "tag_io_rejected"; // bad invocation: usage, unknown field, refused path

export class TagIoError extends Error {
  constructor(
    readonly failure: TagIoFailure,
    readonly detail: string,
    /** The helper's version info, when it got far enough to send it. */
    readonly info: TagIoInfo | null = null,
  ) {
    super(`${failure}: ${detail}`);
    this.name = "TagIoError";
  }
}

export interface TagIoClient {
  read(baseDir: string, files: string[]): Promise<TagReadReply>;
  write(job: TagWriteJob): Promise<TagWriteReply>;
}

/** The helper's command line: the src/python.ts interpreter and TAG_IO_SCRIPT. */
export function tagIoCommand(
  env: Record<string, string | undefined> = process.env,
  opts: InterpreterOptions = {},
): string[] {
  return [pythonInterpreter(env, opts), TAG_IO_SCRIPT];
}

function infoOf(doc: unknown): TagIoInfo | null {
  const d = doc as { tag_io?: unknown; mutagen?: unknown } | null;
  if (typeof d?.tag_io !== "number") return null;
  return { tag_io: d.tag_io, mutagen: typeof d.mutagen === "string" ? d.mutagen : null };
}

/** The reply of one run, or a TagIoError. */
function parseReply<T extends TagIoInfo>(run: ToolRun): T {
  let doc: unknown;
  try {
    doc = JSON.parse(run.stdout);
  } catch {
    // Not the helper talking: a Python too old to parse it, a stub
    // interpreter, a crash before the first reply.
    const detail = `exit ${run.code}: ${run.stderr.trim().slice(-200)}`;
    throw new TagIoError(run.code === 0 ? "tag_io_bad_output" : "tag_io_unavailable", detail);
  }
  const info = infoOf(doc);
  if (info === null) throw new TagIoError("tag_io_bad_output", "no tag_io version in the reply");
  if (info.tag_io !== TAG_IO_PROTOCOL)
    throw new TagIoError("tag_io_protocol", `helper protocol ${info.tag_io}, this CLI speaks ${TAG_IO_PROTOCOL}`, info);
  const error = (doc as { error?: unknown }).error;
  if (typeof error === "string") {
    throw new TagIoError(error === "mutagen_unavailable" ? "mutagen_unavailable" : "tag_io_rejected", error, info);
  }
  if (run.code !== 0 || !Array.isArray((doc as { files?: unknown }).files))
    throw new TagIoError("tag_io_bad_output", `exit ${run.code} without files`, info);
  return doc as T;
}

/** The tag_io_unavailable detail for a missing `script`; a compiled build's says what to check. */
export function scriptMissingDetail(script: string, compiled: boolean = IS_COMPILED): string {
  return `no helper script ${script}${compiled ? `; ${requirementsHint(dirname(script))}` : ""}`;
}

/**
 * The helper as a client, one run per call under `timeoutMs`. `cmd` is the
 * command line before the helper's arguments (tests pass `-I` there). When
 * it runs `script` and that file is missing, nothing is started:
 * `tag_io_unavailable`.
 */
export function subprocessTagIo(
  cmd: string[] = tagIoCommand(),
  timeoutMs: number = TAG_IO_TIMEOUT_MS,
  script: string = TAG_IO_SCRIPT,
): TagIoClient {
  async function run(args: string[], input?: Uint8Array): Promise<ToolRun> {
    if (scriptMissing(cmd, script)) throw new TagIoError("tag_io_unavailable", scriptMissingDetail(script));
    let r: ToolRun;
    try {
      r = await runTool([...cmd, ...args], timeoutMs, { captureStdout: true, env: { ...process.env }, input });
    } catch (e) {
      throw new TagIoError("tag_io_unavailable", e instanceof Error ? e.message : String(e));
    }
    if (r.timedOut) throw new TagIoError("tag_io_timeout", `no reply within ${timeoutMs} ms`);
    return r;
  }
  return {
    async read(baseDir, files) {
      return parseReply<TagReadReply>(await run(["read", baseDir, ...files]));
    },
    async write(job) {
      return parseReply<TagWriteReply>(await run(["write"], new TextEncoder().encode(JSON.stringify(job))));
    },
  };
}
