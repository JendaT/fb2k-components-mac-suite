// `intake doctor` (doc 03 "Setup commands", amendment 005): what the CLI
// needs from the system, found the way the commands find it. Read-only, no
// network, always exit 0: a missing tool is a value. The Discogs token is
// never printed, only whether there is a usable one.

import { existsSync, realpathSync } from "node:fs";
import { resolve } from "node:path";
import type { CommandResult } from "./commands.ts";
import { configFile, readConfigToml, RulesError } from "./config.ts";
import { discogsTokenFile, loadDiscogsToken } from "./discogs.ts";
import { runTool, type ToolRun } from "./proc.ts";
import { findInterpreter, type InterpreterOptions, type InterpreterSource } from "./python.ts";
import { existingScript } from "./shimdir.ts";

export interface DoctorData {
  python: { path: string; source: InterpreterSource; version: string | null; error: PythonError | null };
  beets: string | null;
  mutagen: string | null;
  scripts: { shim: string | null; tag_io: string | null };
  shim_override: boolean;
  tools: { flac: string | null; metaflac: string | null; "7z": string | null; unar: string | null };
  discogs_token: "ok" | "missing" | "file_mode";
  discogs_token_file: string;
}

/** Why `python.version` is null: could not be started, no usable answer, none in time, macOS's placeholder. */
export type PythonError = "not_found" | "failed" | "timeout" | "placeholder";

/** Seams for the tests. */
export interface DoctorDeps {
  env?: Record<string, string | undefined>;
  interpreter?: InterpreterOptions;
  /** The time limit of the interpreter's one run. */
  timeoutMs?: number;
  /** macOS's placeholder for Python. */
  placeholder?: string;
  /** Whether the developer tools, which the placeholder needs, are installed. */
  developerTools?: () => boolean;
}

const PROBE_TIMEOUT_MS = 5000;

/** Starts the answer, so that anything a module prints while imported is not taken for it. */
const PROBE_MARK = "intake-doctor:";

/**
 * Prints the three versions. With `-c`, Python puts the current directory
 * first on its module path, where a file named json.py would be run: that
 * entry is dropped before anything is imported.
 */
const PROBE = `
import sys
if sys.path and sys.path[0] == "":
    del sys.path[0]
import json
def version(module, attribute):
    try:
        return str(getattr(__import__(module), attribute))
    except BaseException:
        return None
print("${PROBE_MARK}" + json.dumps({
    "python": ".".join(str(n) for n in sys.version_info[:3]),
    "beets": version("beets", "__version__"),
    "mutagen": version("mutagen", "version_string"),
}))
`;

interface Versions {
  python: string;
  beets: string | null;
  mutagen: string | null;
}

export async function cmdDoctor(deps: DoctorDeps = {}): Promise<CommandResult<DoctorData>> {
  const env = deps.env ?? process.env;
  const which = (name: string): string | null => {
    const found = Bun.which(name, { PATH: env.PATH ?? "" });
    return found === null ? null : resolve(found);
  };

  // A config.toml the commands refuse (E_BAD_RULES) has no field in the
  // report: a person gets a notice, and the next step names the interpreter.
  const file = deps.interpreter?.configFile ?? configFile(env);
  let broken: string | null = null;
  try {
    readConfigToml(file);
  } catch (e) {
    if (!(e instanceof RulesError)) throw e;
    broken = e.message;
  }
  const { python, source } = findInterpreter(env, broken === null ? deps.interpreter : { ...deps.interpreter, configFile: "" });
  // A name is looked up on PATH, as at a spawn; anything else is a path.
  const found = python.includes("/") ? (existsSync(python) ? resolve(python) : null) : which(python);
  const probe = found === null ? ("not_found" as const) : await probePython(found, env, deps);
  const versions = typeof probe === "string" ? null : probe;

  const data: DoctorData = {
    python: {
      path: found ?? python,
      source,
      version: versions?.python ?? null,
      error: typeof probe === "string" ? probe : null,
    },
    beets: versions?.beets ?? null,
    mutagen: versions?.mutagen ?? null,
    scripts: { shim: existingScript("beets_identify.py"), tag_io: existingScript("tag_io.py") },
    shim_override: Boolean(env.INTAKE_BEETS_SHIM),
    tools: { flac: which("flac"), metaflac: which("metaflac"), "7z": which("7zz") ?? which("7z"), unar: which("unar") },
    discogs_token: tokenState(env),
    discogs_token_file: resolve(discogsTokenFile(env)),
  };
  return { data, errors: [], exitCode: 0, ...(broken === null ? {} : { notices: [`commands that read it fail: ${broken}`] }) };
}

/** The versions an interpreter reports, or why it reports none. Starts it at most once. */
async function probePython(python: string, env: Record<string, string | undefined>, deps: DoctorDeps): Promise<Versions | PythonError> {
  if (isPlaceholder(python, deps.placeholder ?? "/usr/bin/python3") && !(deps.developerTools ?? hasDeveloperTools)())
    return "placeholder";
  let run: ToolRun;
  try {
    // -B: no .pyc file is written. The token is not the probe's business.
    run = await runTool([python, "-B", "-c", PROBE], deps.timeoutMs ?? PROBE_TIMEOUT_MS, {
      captureStdout: true,
      env: { ...env, DISCOGS_TOKEN: undefined },
    });
  } catch {
    return "not_found";
  }
  if (run.timedOut) return "timeout";
  return (run.code === 0 ? parseProbe(run.stdout) : null) ?? "failed";
}

function parseProbe(stdout: string): Versions | null {
  const line = stdout.split("\n").find((l) => l.startsWith(PROBE_MARK));
  if (line === undefined) return null;
  try {
    const doc = JSON.parse(line.slice(PROBE_MARK.length)) as Record<string, unknown> | null;
    if (typeof doc?.python !== "string") return null;
    const module = (v: unknown): string | null => (typeof v === "string" ? v : null);
    return { python: doc.python, beets: module(doc.beets), mutagen: module(doc.mutagen) };
  } catch {
    return null;
  }
}

function isPlaceholder(python: string, placeholder: string): boolean {
  if (python === placeholder) return true;
  try {
    return realpathSync.native(python) === placeholder;
  } catch {
    return false;
  }
}

/** Asking xcode-select opens no dialog; starting the placeholder without the tools does. */
function hasDeveloperTools(): boolean {
  try {
    const r = Bun.spawnSync(["/usr/bin/xcode-select", "-p"], { stdin: "ignore", stdout: "pipe", stderr: "ignore", timeout: 2000 });
    const dir = r.stdout.toString().trim();
    return r.exitCode === 0 && dir !== "" && existsSync(dir);
  } catch {
    return false;
  }
}

/** Whether the Discogs client would have a token (src/discogs.ts loadDiscogsToken); never the token. */
function tokenState(env: Record<string, string | undefined>): DoctorData["discogs_token"] {
  const lookup = loadDiscogsToken(env);
  if (lookup.token !== null) return "ok";
  return lookup.issue === "discogs_token_file_mode" ? "file_mode" : "missing";
}
