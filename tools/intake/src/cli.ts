#!/usr/bin/env bun
// intake CLI entry. Command surface and conventions per
// docs/intake/intake-03-contract-spec.md; scan/resolve/status per doc 01.

import {
  cmdIncome, cmdResolve, cmdScan, cmdStatus, cmdVersion, finish,
  type CommandResult, type CommonOpts, type IncomeRow, type ResolveData, type ScanBlock,
} from "./commands.ts";
import { RulesError, runNotices } from "./config.ts";
import type { SidecarSummary } from "./sidecar.ts";
import { cmdAssign, cmdCollections, cmdIdentify, type AssignRow, type IdentifyRow } from "./commands-p2.ts";
import {
  cmdApprove, cmdExecute, cmdGc, cmdPropose, cmdReject,
  type ApproveRow, type ExecuteRow, type GcPath, type GcRow, type ProposeRow, type RejectRow,
} from "./commands-p3.ts";
import { cmdBootstrap, cmdInit } from "./commands-setup.ts";
import { cmdTagApply } from "./commands-tagapply.ts";
import { cmdTags } from "./commands-tags.ts";
import type { TreeSpec } from "./bootstrap.ts";
import { cmdDoctor } from "./doctor.ts";
import { isSetupCommand, NUMBER_RE, parseSetupArgs } from "./setupargs.ts";
import type { Envelope, JsonError } from "./types.ts";

/** The usage text of each command, in the order it is listed: `intake help <command>` prints one of them. */
const HELP: Record<string, string> = {
  scan: `
  scan       [<income>|--all] [--force]          discover, unpack archives, then resolve
                                                 --force: rebuild existing sidecars, as resolve does`,
  resolve: `
  resolve    <path> [--force]                    (re)detect release roots, write sidecars
                                                 --force: rebuild existing sidecars; identification,
                                                 proposal and approval are discarded`,
  identify: `
  identify   <root...> [--force]                 establish what each release is
                                                 --force: look up again a root already identified`,
  assign: `
  assign     <root...> [--force]                 rank genre-collection folders
                                                 --force: rank again a root that has a proposal
  assign     <root...> --collection <name> [--by user]
                                                 put it in this collection (your choice, remembered)`,
  propose: `
  propose    <root...>|--all-resolved            identify+assign+naming, flip to proposed
                                                 keeps an identification or proposal that exists; to
                                                 redo them, run identify --force, then assign --force`,
  approve: `
  approve    <root...>|--batch <file>            proposed -> approved
                                                 <file>: one id or path per line`,
  reject: `
  reject     <root...>|--batch <file> [--reason "<text>"]
                                                 new/resolved/proposed/approved -> rejected
                                                 (state change only; local files kept)`,
  execute: `
  execute    <root...>|--approved [--resume]     copy to target, verify, journal, place
                                                 --resume: finish interrupted (placing) roots`,
  gc: `
  gc         <root...>|--all [--age <days>] [--relocate-dj]
                                                 re-verify + delete local originals of placed roots
                                                 --age: only roots placed at least <days> days ago;
                                                 without it there is no age limit, so --all deletes
                                                 the originals of every placed root`,
  collections: `
  collections                                    genre map folder list (picker)`,
  income: `
  income                                         income folders from income.yaml {name, path, exists}`,
  bootstrap: `
  bootstrap  --tree <path> [--prior-weight <w>] [--tree ...] [--out <dir>] [--force]
                                                 build genre/label maps from library trees
                                                 --force: replace existing maps`,
  init: `
  init       --rules-dir <abs> --spec <file>     write a new rules folder from a spec file (JSON)`,
  doctor: `
  doctor                                         what the CLI needs: Python, beets, tools, Discogs token`,
  status: `
  status     [--filter k=v ...]                  sidecar inventory; filters on different keys all match
                                                 keys: id status needs_review income_folder source_type
                                                 tier (alias tier_eligible) virtual singles albumartist
                                                 album root_path`,
  version: `
  version                                        {cli, schema, engine, commands, features}`,
  tags: `
  tags       (<root...>|--release-dir <abs>) [--offline|--refresh] [--mb <mbid>] [--discogs <id>]
                                                 compare tags with MusicBrainz, Discogs, spelling list`,
  "tag-apply": `
  tag-apply  (<root>|--release-dir <abs>) (--choices <file>
             | --all-better [--fields F,...] [--mb <mbid>] [--discogs <id>] [--files-from income|library]
             | --clear | --undo <undo_id> | --recover) [--remember-artist] [--offline]
                                                 store tag choices before placement; in the library,
                                                 write them (with undo), undo a write, or recover`,
};

const COMMON_HELP = `
options of every command:
  --json      machine output (single JSON envelope on stdout)
  --dry-run   compute without writing anything
  --help      this text, or one command's; nothing is run
  Each command accepts only the options listed for it. <root> is a sidecar id or
  the album's folder; a path that starts with "-" is written ./-name.
`;

const USAGE = `usage: intake <command> [options]

commands:${Object.values(HELP).join("")}
${COMMON_HELP}`;

interface AllOpts extends CommonOpts {
  all: boolean;
  collection: string | null;
  by: string | null;
  trees: TreeSpec[];
  out: string | null;
  allResolved: boolean;
  batch: string | null;
  reason: string | null;
  approved: boolean;
  resume: boolean;
  age: number | null;
  relocateDj: boolean;
  offline: boolean;
  refresh: boolean;
  mb: string | null;
  discogs: string | null;
  releaseDir: string | null;
  choices: string | null;
  allBetter: boolean;
  fields: string | null;
  clear: boolean;
  rememberArtist: boolean;
  undo: string | null;
  recover: boolean;
  filesFrom: string | null;
  rulesDir: string | null;
  spec: string | null;
}

type Flag =
  | "all" | "force" | "allResolved" | "approved" | "resume" | "relocateDj" | "offline" | "refresh" | "allBetter" | "clear"
  | "rememberArtist" | "recover";

const FLAGS: Record<string, Flag> = {
  "--all": "all",
  "--force": "force",
  "--all-resolved": "allResolved",
  "--approved": "approved",
  "--resume": "resume",
  "--relocate-dj": "relocateDj",
  "--offline": "offline",
  "--refresh": "refresh",
  "--all-better": "allBetter",
  "--clear": "clear",
  "--remember-artist": "rememberArtist",
  "--recover": "recover",
};

/** The options that take one value, given once. */
const VALUE_OPTIONS: Record<
  string,
  "collection" | "by" | "batch" | "mb" | "discogs" | "releaseDir" | "choices" | "fields" | "undo" | "filesFrom"
> = {
  "--collection": "collection",
  "--by": "by",
  "--batch": "batch",
  "--mb": "mb",
  "--discogs": "discogs",
  "--release-dir": "releaseDir",
  "--choices": "choices",
  "--fields": "fields",
  "--undo": "undo",
  "--files-from": "filesFrom",
};

/** The setup commands' value options (src/setupargs.ts parses them): here only their values are skipped. */
const SETUP_VALUE_OPTIONS: ReadonlySet<string> = new Set(["--rules-dir", "--spec", "--out", "--tree", "--prior-weight"]);

/**
 * What each command but the setup ones accepts, besides `--json` and
 * `--dry-run` (which a read-only command ignores). `args`: the most
 * positional arguments it takes; absent, any number.
 */
const ACCEPTED: Record<string, { options: readonly string[]; args?: number }> = {
  scan: { options: ["--all", "--force"], args: 1 },
  resolve: { options: ["--force"], args: 1 },
  identify: { options: ["--force"] },
  assign: { options: ["--force", "--collection", "--by"] },
  propose: { options: ["--all-resolved"] },
  approve: { options: ["--batch"] },
  reject: { options: ["--batch", "--reason"] },
  execute: { options: ["--approved", "--resume"] },
  gc: { options: ["--all", "--age", "--relocate-dj"] },
  status: { options: ["--filter"], args: 0 },
  collections: { options: [], args: 0 },
  income: { options: [], args: 0 },
  version: { options: [], args: 0 },
  tags: { options: ["--release-dir", "--offline", "--refresh", "--mb", "--discogs"] },
  "tag-apply": {
    options: [
      "--release-dir", "--choices", "--all-better", "--fields", "--mb", "--discogs", "--files-from", "--clear", "--undo",
      "--recover", "--remember-artist", "--offline",
    ],
  },
};

const REJECT_OPTIONS: ReadonlySet<string> = new Set(["--json", "--dry-run", "--help", ...ACCEPTED.reject!.options]);

/**
 * Parse argv; `errors` holds malformed options (E_BAD_ARGS, reported before
 * dispatch). The setup commands have their own, strict arguments
 * (src/setupargs.ts).
 */
function parseArgs(argv: string[]): Parsed {
  const parsed = parseCommonArgs(argv);
  const { cmd, cmdAt, opts } = parsed;
  if (!isSetupCommand(cmd)) return parsed;
  const setup = parseSetupArgs(cmd, argv.toSpliced(cmdAt, 1));
  return { ...parsed, args: [], opts: { ...opts, ...setup.opts }, errors: setup.errors };
}

interface Parsed {
  cmd: string;
  /** Where in argv the command is, -1 without one. */
  cmdAt: number;
  args: string[];
  opts: AllOpts;
  /** `--help` or `-h` was given. */
  help: boolean;
  errors: JsonError[];
}

/** Every other command's arguments. */
function parseCommonArgs(argv: string[]): Parsed {
  const opts: AllOpts = {
    json: false,
    dryRun: false,
    force: false,
    all: false,
    filters: {},
    collection: null,
    by: null,
    trees: [],
    out: null,
    allResolved: false,
    batch: null,
    reason: null,
    approved: false,
    resume: false,
    age: null,
    relocateDj: false,
    offline: false,
    refresh: false,
    mb: null,
    discogs: null,
    releaseDir: null,
    choices: null,
    allBetter: false,
    fields: null,
    clear: false,
    rememberArtist: false,
    undo: null,
    recover: false,
    filesFrom: null,
    rulesDir: null,
    spec: null,
  };
  const args: string[] = [];
  const errors: JsonError[] = [];
  const badArgs = (msg: string) => errors.push({ code: "E_BAD_ARGS", msg, path: null });
  const used: string[] = []; // every option but --json and --dry-run, known or not
  let help = false;
  let cmd = "";
  let cmdAt = -1;
  let i = 0;
  /**
   * The value of option `name`, null when there is none. An option in its
   * place is not a value, so `--mb --json` still answers with an envelope and
   * `--batch --dry-run` stays a dry run.
   */
  const value = (name: string): string | null => {
    const v = argv[i + 1];
    if (v === undefined || v === "" || v.startsWith("--")) {
      if (v === "") i++;
      badArgs(`${name} needs an argument`);
      return null;
    }
    i++;
    return v;
  };
  for (; i < argv.length; i++) {
    const a = argv[i]!;
    if (a === "--json") opts.json = true;
    else if (a === "--dry-run") opts.dryRun = true;
    else if (a === "--help" || a === "-h") help = true;
    else if (a === "--version" && !cmd) {
      cmd = "version";
      cmdAt = i;
    } else if (!a.startsWith("-")) {
      if (cmd) args.push(a);
      else {
        cmd = a;
        cmdAt = i;
      }
    } else {
      if (!used.includes(a)) used.push(a);
      if (Object.hasOwn(FLAGS, a)) opts[FLAGS[a]!] = true;
      else if (Object.hasOwn(VALUE_OPTIONS, a)) {
        const v = value(a);
        const key = VALUE_OPTIONS[a]!;
        if (v !== null && opts[key] !== null) badArgs(`${a} given twice`);
        else if (v !== null) opts[key] = v;
      } else if (a === "--filter") {
        // Doc 03: one value per key. A malformed or repeated filter is an
        // error, never silently dropped or overwritten.
        const kv = argv[i + 1];
        if (kv === undefined || kv.startsWith("--")) {
          badArgs("--filter needs an argument: k=v");
          continue;
        }
        i++;
        const eq = kv.indexOf("=");
        if (eq <= 0) badArgs(`malformed --filter "${kv}": expected k=v`);
        else if (Object.hasOwn(opts.filters, kv.slice(0, eq))) badArgs(`--filter key given twice: ${kv.slice(0, eq)}`);
        else opts.filters[kv.slice(0, eq)] = kv.slice(eq + 1);
      } else if (a === "--reason") {
        // Free text, which may start with "--" (the component passes on what
        // was typed); only an option `reject` itself takes is not a reason.
        const v = argv[i + 1];
        if (v === undefined || REJECT_OPTIONS.has(v)) {
          badArgs("--reason needs an argument");
          continue;
        }
        i++;
        if (opts.reason !== null) badArgs("--reason given twice");
        else opts.reason = v;
      } else if (a === "--age") {
        const v = value(a);
        if (v === null) continue;
        const days = NUMBER_RE.test(v) ? Number(v) : NaN;
        if (!Number.isFinite(days)) badArgs(`--age must be a number of days, 0 or more, got ${v}`);
        else if (opts.age !== null) badArgs("--age given twice");
        else opts.age = days;
      } else if (SETUP_VALUE_OPTIONS.has(a)) {
        const next = argv[i + 1];
        if (next !== undefined && !next.startsWith("--")) i++;
      }
    }
  }
  const accepted = Object.hasOwn(ACCEPTED, cmd) ? ACCEPTED[cmd]! : null;
  if (accepted) {
    for (const o of used) if (!accepted.options.includes(o)) badArgs(`unknown option for ${cmd}: ${o}`);
    for (const extra of args.slice(accepted.args ?? args.length)) badArgs(`unexpected argument for ${cmd}: ${extra}`);
  }
  return { cmd, cmdAt, args, opts, help, errors };
}

function printStatus(rows: SidecarSummary[]): void {
  for (const s of rows) {
    const signals = s.review_signals.length > 0 ? `: ${s.review_signals.join(", ")}` : "";
    const flags = (s.needs_review ? ` [needs_review${signals}]` : "") +
      (s.placement_blocker ? ` [cannot be placed: ${s.placement_blocker}]` : "");
    const target = s.proposal?.target_path ? ` -> ${s.proposal.target_path}` : "";
    console.log(
      `${s.id}  ${s.status}${flags}  ${s.cluster.albumartist ?? "?"} — ${s.cluster.album ?? "?"}  (${s.root_path})${target}`,
    );
  }
  console.log(`${rows.length} sidecar(s)`);
}

function printBlocks(blocks: (ScanBlock | ResolveData)[]): void {
  for (const b of blocks) {
    if ("income" in b && b.income) console.log(`income: ${b.income} (${b.path})`);
    if ("archives" in b) {
      for (const a of b.archives) {
        const cp = a.code_page ? ` (names ${a.code_page.cp}, by ${a.code_page.by})` : "";
        console.log(`  archive ${a.action}: ${a.archive}${cp}`);
      }
    }
    for (const w of b.written) {
      const marks = [
        w.virtual ? "virtual" : null,
        w.singles ? "single" : null,
        w.needs_review ? "needs_review" : null,
      ].filter(Boolean).join(",");
      console.log(
        `  ${w.status} ${w.confidence} ${w.tier_eligible}${marks ? ` [${marks}]` : ""}  ` +
        `${w.albumartist ?? "?"} — ${w.album ?? "?"}  (${w.sidecar_path})`,
      );
    }
    for (const k of b.kept) console.log(`  kept: ${k}`);
    if ("deferred" in b) {
      for (const d of b.deferred) console.log(`  deferred (not unpacked by this scan; the next one takes it up): ${d}`);
    }
    if (b.dry_run) console.log("  (dry run: nothing written)");
  }
}

/** What a command did to one album, in words. */
const ROW_TEXT: Record<string, (row: never, dryRun: boolean) => string> = {
  identify: (r: IdentifyRow) =>
    r.kept ? `kept ${r.status}` : `${r.status}${r.needs_review ? " [needs_review]" : ""}  ${r.artist ?? "?"} — ${r.album ?? "?"}`,
  assign: (r: AssignRow) =>
    r.kept ? `kept ${r.target_collection}` : `assigned ${r.confidence}${r.needs_review ? " [needs_review]" : ""}  ${r.target_collection}`,
  propose: (r: ProposeRow) => (r.skipped ? `skipped, ${r.skipped}` : `proposed ${r.confidence}`),
  approve: (r: ApproveRow) => r.status,
  reject: (r: RejectRow) => r.status,
  execute: (r: ExecuteRow, dryRun) => r.resumed ? `resumed, ${r.resumed}` : `${dryRun ? "would place" : "placed"} ${r.files ?? 0} file(s)`,
  gc: (r: GcRow, dryRun) =>
    r.skipped
      ? `skipped, ${r.skipped}`
      : `${dryRun ? "would " : ""}${r.action === "relocate_dj" ? "relocate" : "delete"}${dryRun ? "" : "d"} ` +
        (r.files === undefined ? "the local files" : `${r.files} file(s)`),
};

/** One line per album (`<id>  <what>  (<folder>) -> <target>`), its details below it, and a closing count. */
function printRows(cmd: string, rows: Record<string, unknown>[], dryRun: boolean): void {
  const text = ROW_TEXT[cmd] as (row: unknown, dryRun: boolean) => string;
  for (const r of rows) {
    const target = r.target_path ?? r.dj_dest;
    console.log(`${r.id}  ${text(r, dryRun)}  (${r.root_path})${target ? ` -> ${target}` : ""}`);
    for (const issue of (r.issues as string[] | undefined) ?? []) console.log(`  issue: ${issue}`);
    for (const dir of (r.restructure_candidates as string[] | undefined) ?? []) console.log(`  now belongs in the artist folder: ${dir}`);
    for (const p of (r.paths as GcPath[] | undefined) ?? []) console.log(`  ${p.kind}: ${p.path}${p.to ? ` -> ${p.to}` : ""}`);
  }
  console.log(`${rows.length} album(s)${dryRun ? " (dry run: nothing written)" : ""}`);
}

function printHuman(cmd: string, result: CommandResult, dryRun: boolean): void {
  const { data, errors } = result;
  if (cmd === "status" && Array.isArray(data)) {
    printStatus(data as SidecarSummary[]);
  } else if (cmd === "income" && Array.isArray(data)) {
    for (const i of data as IncomeRow[]) console.log(`${i.name}  ${i.path}${i.exists ? "" : "  (missing)"}`);
  } else if (cmd === "scan" && Array.isArray(data)) {
    printBlocks(data as ScanBlock[]);
  } else if (cmd === "resolve" && data != null) {
    printBlocks([data as ResolveData]);
  } else if (Object.hasOwn(ROW_TEXT, cmd) && Array.isArray(data)) {
    printRows(cmd, data as Record<string, unknown>[], dryRun);
  } else if (data != null) {
    console.log(JSON.stringify(data, null, 2));
  }
  // Human mode only: the --json envelope never carries notices.
  for (const n of [...runNotices, ...(result.notices ?? [])]) console.error(`notice: ${n}`);
  for (const e of errors) console.error(`error ${e.code}: ${e.msg}${e.path ? ` (${e.path})` : ""}`);
}

type Handler = (args: string[], opts: AllOpts) => CommandResult | Promise<CommandResult>;

/**
 * The dispatch table: every command this CLI accepts (doc 03 command
 * surface; `tags` and `tag-apply` since CLI 0.4.0, amendment 004; `init` and
 * `doctor` since CLI 0.6.0, amendment 005).
 * `version` reports its keys as `commands` (doc 03 Versioning), so the list
 * cannot drift from what is dispatched. The developer switch
 * INTAKE_DEV_COMMANDS that gated the tag commands before 004 is gone: the
 * variable is no longer read.
 */
const COMMANDS: Record<string, Handler> = {
  scan: (args, opts) => cmdScan(args, opts),
  resolve: (args, opts) => cmdResolve(args, opts),
  identify: (args, opts) => cmdIdentify(args, opts),
  assign: (args, opts) => cmdAssign(args, opts),
  propose: (args, opts) => cmdPropose(args, opts),
  approve: (args, opts) => cmdApprove(args, opts),
  reject: (args, opts) => cmdReject(args, opts),
  execute: (args, opts) => cmdExecute(args, opts),
  gc: (args, opts) => cmdGc(args, opts),
  status: (args, opts) => cmdStatus(args, opts),
  collections: () => cmdCollections(),
  income: () => cmdIncome(),
  version: () => cmdVersion(Object.keys(COMMANDS), FEATURES),
  bootstrap: (_args, opts) => cmdBootstrap(opts),
  tags: (args, opts) => cmdTags(args, opts),
  "tag-apply": (args, opts) => cmdTagApply(args, opts),
  init: (_args, opts) => cmdInit(opts),
  doctor: () => cmdDoctor(),
};

/**
 * `version`'s `features` (doc 03 Versioning): behaviours that `commands`
 * cannot show. `bootstrap-safe`: `bootstrap` as amendment 005 defines it.
 */
const FEATURES: readonly string[] = ["bootstrap-safe"];

/** `help [<command>]`, `--help` and `-h`: text for a person, on stdout; nothing is run. */
function printHelp(cmd: string, json: boolean): number {
  if (json) {
    const msg = "help is text for a person and has no --json form";
    const envelope: Envelope = { ok: false, data: null, errors: [{ code: "E_BAD_ARGS", msg, path: null }] };
    console.log(JSON.stringify(envelope));
    return 2;
  }
  if (cmd === "") console.log(USAGE);
  else if (Object.hasOwn(HELP, cmd)) console.log(`usage: intake <command> [options]\n${HELP[cmd]}\n${COMMON_HELP}`);
  else {
    console.error(`unknown command: ${cmd}\n\n${USAGE}`);
    return 2;
  }
  return 0;
}

async function main(): Promise<number> {
  const { cmd, args, opts, help, errors: argErrors } = parseArgs(process.argv.slice(2));
  if (help || cmd === "help") return printHelp(cmd === "help" ? args[0] ?? "" : cmd, opts.json);
  let result: CommandResult;
  const handler = Object.hasOwn(COMMANDS, cmd) ? COMMANDS[cmd] : undefined;
  if (handler && argErrors.length > 0) {
    result = { data: null, errors: argErrors, exitCode: 2 };
  } else if (handler) {
    try {
      result = await handler(args, opts);
    } catch (e) {
      // A rules file the command loaded is unusable (config.ts RulesError).
      if (!(e instanceof RulesError)) throw e;
      result = finish([], [{ code: "E_BAD_RULES", msg: e.message, path: e.file }]);
    }
  } else {
    if (!opts.json) {
      console.error(USAGE);
      return 2;
    }
    result = { data: null, errors: [{ code: "E_BAD_ARGS", msg: `unknown command: ${cmd || "(none)"}`, path: null }], exitCode: 2 };
  }
  if (opts.json) {
    const envelope: Envelope = { ok: result.errors.length === 0, data: result.data, errors: result.errors };
    console.log(JSON.stringify(envelope));
  } else {
    printHuman(cmd, result, opts.dryRun);
  }
  return result.exitCode;
}

/**
 * Doc 03: every `--json` invocation emits exactly one envelope. An uncaught
 * throw (an I/O error; a malformed rules file is E_BAD_RULES, in main) must
 * not leave stdout empty, so it becomes `E_INTERNAL` with exit 2. Nothing is
 * printed before main() returns, so there is no partial output to collide
 * with.
 */
async function run(): Promise<number> {
  try {
    return await main();
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    if (process.argv.slice(2).includes("--json")) {
      const envelope: Envelope = { ok: false, data: null, errors: [{ code: "E_INTERNAL", msg, path: null }] };
      console.log(JSON.stringify(envelope));
    } else {
      console.error(`error E_INTERNAL: ${msg}`);
    }
    return 2;
  }
}

process.exit(await run());
