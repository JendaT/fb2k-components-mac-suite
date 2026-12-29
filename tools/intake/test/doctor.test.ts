// `intake doctor` (doc 03 "Setup commands", `doctor`, and "Setup command
// data"; amendment 005). Fake interpreters, a fake `beet` and fake tools in
// a temp folder; the fakes record that they were started. No token file but
// the test's own is read.

import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { chmodSync, existsSync, mkdirSync, readFileSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { cmdDoctor, type DoctorData, type DoctorDeps } from "../src/doctor.ts";
import { existingScript } from "../src/shimdir.ts";
import { childEnv, PKG, runCli, setupWorld, tree, type SetupWorld } from "./setup-helpers.ts";

let w: SetupWorld;
let bin: string; // the only dir on PATH
let env: Record<string, string>;

beforeEach(() => {
  w = setupWorld();
  bin = w.mkdir("bin");
  env = {
    PATH: bin,
    HOME: w.dir,
    INTAKE_CONFIG_FILE: join(w.dir, "config.toml"),
    INTAKE_DISCOGS_TOKEN_FILE: join(w.dir, "discogs_token"),
  };
});
afterEach(() => w.remove());

const startLog = () => join(w.dir, "starts");
/** The fakes that were started, by path. */
const started = (): string[] => (existsSync(startLog()) ? readFileSync(startLog(), "utf8").trim().split("\n") : []);

function exe(path: string, body: string): string {
  const p = w.file(path, `#!/bin/sh\n${body}\n`);
  chmodSync(p, 0o755);
  return p;
}

const ANSWER = { python: "3.12.1", beets: "2.5.0", mutagen: "1.47.0" };

/** An interpreter that records its start and then does `body` (default: answers). */
function fakePython(path: string, body = `echo 'intake-doctor:${JSON.stringify(ANSWER)}'`): string {
  return exe(path, `echo "$0" >> '${startLog()}'\n${body}`);
}

async function doctor(over: Record<string, string | undefined> = {}, deps: DoctorDeps = {}): Promise<DoctorData> {
  const r = await cmdDoctor({ env: { ...env, ...over }, interpreter: { extraDirs: [] }, ...deps });
  expect(r.errors).toEqual([]);
  expect(r.exitCode).toBe(0);
  return r.data;
}

test("everything there", async () => {
  const python = fakePython("py/python3.12");
  w.file("bin/beet", `#!${python}\nimport sys\n`);
  chmodSync(join(bin, "beet"), 0o755);
  for (const t of ["flac", "metaflac", "7zz", "7z", "unar"]) exe(`bin/${t}`, "exit 1");
  w.file("discogs_token", "not-a-real-token\n");
  chmodSync(join(w.dir, "discogs_token"), 0o600);
  expect(await doctor()).toEqual({
    python: { path: python, source: "beet", version: "3.12.1", error: null },
    beets: "2.5.0",
    mutagen: "1.47.0",
    scripts: { shim: join(PKG, "shim", "beets_identify.py"), tag_io: join(PKG, "shim", "tag_io.py") },
    shim_override: false,
    tools: { flac: join(bin, "flac"), metaflac: join(bin, "metaflac"), "7z": join(bin, "7zz"), unar: join(bin, "unar") },
    discogs_token: "ok",
    discogs_token_file: join(w.dir, "discogs_token"),
  });
  expect(started()).toEqual([python]); // once
});

test("nothing there: still exit 0, every key", async () => {
  expect(await doctor()).toEqual({
    python: { path: "python3", source: "default", version: null, error: "not_found" },
    beets: null,
    mutagen: null,
    scripts: { shim: expect.any(String), tag_io: expect.any(String) },
    shim_override: false,
    tools: { flac: null, metaflac: null, "7z": null, unar: null },
    discogs_token: "missing",
    discogs_token_file: join(w.dir, "discogs_token"),
  });
});

describe("python.path and source: the first that names one", () => {
  test("env, config, beet, default", async () => {
    const [a, b, c, d] = ["py/a", "py/b", "py/python3.10", "bin/python3"].map((p) => fakePython(p)) as [string, string, string, string];
    expect((await doctor()).python).toMatchObject({ path: d, source: "default" });
    exe("bin/beet", ""); // a shell script names no Python
    expect((await doctor()).python).toMatchObject({ path: d, source: "default" });
    w.file("bin/beet", `#!${c}\n`);
    expect((await doctor()).python).toMatchObject({ path: c, source: "beet" });
    w.file("config.toml", `python = "${b}"\n`);
    expect((await doctor()).python).toMatchObject({ path: b, source: "config" });
    expect((await doctor({ INTAKE_PYTHON: a })).python).toMatchObject({ path: a, source: "env" });
  });

  test("a bare name is looked up on PATH; not found, it stays bare", async () => {
    const p = fakePython("bin/python3.9");
    expect((await doctor({ INTAKE_PYTHON: "python3.9" })).python).toEqual({ path: p, source: "env", version: "3.12.1", error: null });
    expect((await doctor({ INTAKE_PYTHON: "python3.8" })).python).toEqual({ path: "python3.8", source: "env", version: null, error: "not_found" });
  });

  test("a path that is not there stays as given", async () => {
    const p = join(w.dir, "nope", "python3");
    expect((await doctor({ INTAKE_PYTHON: p })).python).toEqual({ path: p, source: "env", version: null, error: "not_found" });
  });

  test("beet is looked up after PATH in the extra dirs too", async () => {
    const p = fakePython("py/python3.11");
    w.file("extra/beet", `#!${p}\n`);
    chmodSync(join(w.dir, "extra", "beet"), 0o755);
    expect((await doctor({}, { interpreter: { extraDirs: [join(w.dir, "extra")] } })).python).toMatchObject({ path: p, source: "beet" });
  });
});

test("a config.toml that cannot be used: the next step names the interpreter, and a person is told", async () => {
  const python = fakePython("env/python3");
  for (const text of ['rules_dir = "/r\n', "rules_dir = 3\n"]) {
    w.file("config.toml", text);
    const r = await cmdDoctor({ env: { ...env, INTAKE_PYTHON: python }, interpreter: { extraDirs: [] } });
    expect(r).toMatchObject({ errors: [], exitCode: 0, data: { python: { path: python, source: "env" } } });
    expect(r.notices).toEqual([expect.stringContaining(join(w.dir, "config.toml"))]);
  }
});

describe("python.error", () => {
  const run = async (body: string, deps: DoctorDeps = {}) => doctor({ INTAKE_PYTHON: fakePython("py/python3", body) }, deps);
  const failed = { version: null, error: "failed" };

  test("failed: it exits with an error, or gives no usable answer", async () => {
    const bodies = [
      "exit 1",
      `echo 'intake-doctor:${JSON.stringify(ANSWER)}'; exit 3`,
      "echo Python 3.12.1",
      "echo 'intake-doctor:{'",
      "echo 'intake-doctor:null'",
      "echo 'intake-doctor:{\"python\": 3}'",
      "kill -9 $$",
    ];
    for (const body of bodies) {
      const d = await run(body);
      expect({ body, ...d.python }).toMatchObject({ body, ...failed });
      expect([d.beets, d.mutagen]).toEqual([null, null]);
    }
  });

  test("not_found: it cannot be started", async () => {
    const p = fakePython("py/python3");
    chmodSync(p, 0o644);
    expect((await doctor({ INTAKE_PYTHON: p })).python).toMatchObject({ version: null, error: "not_found" });
    expect(started()).toEqual([]);
  });

  test("timeout: no answer in time; the interpreter is gone then", async () => {
    const d = await run(`echo $$ > '${w.dir}/pid'; exec /bin/sleep 60`, { timeoutMs: 1500 });
    expect(d.python).toMatchObject({ version: null, error: "timeout" });
    expect([d.beets, d.mutagen]).toEqual([null, null]);
    const pid = Number(readFileSync(join(w.dir, "pid"), "utf8"));
    expect(() => process.kill(pid, 0)).toThrow();
  }, 15_000);

  test("placeholder: not started while the developer tools are missing, by any name", async () => {
    const placeholder = fakePython("usr/bin/python3");
    symlinkSync(placeholder, join(bin, "python3"));
    for (const over of [{}, { INTAKE_PYTHON: placeholder }]) {
      const d = await doctor(over, { placeholder, developerTools: () => false });
      expect(d.python).toMatchObject({ version: null, error: "placeholder" });
    }
    expect(started()).toEqual([]);
    expect((await doctor({}, { placeholder, developerTools: () => true })).python).toMatchObject({ version: "3.12.1", error: null });
    // Another interpreter does not ask for the developer tools.
    const other = fakePython("py/python3");
    const asked = () => { throw new Error("asked"); };
    expect((await doctor({ INTAKE_PYTHON: other }, { placeholder, developerTools: asked })).python.error).toBeNull();
  });

  test("what a module prints while imported does not matter", async () => {
    expect((await run(`echo noise; echo 'intake-doctor:${JSON.stringify(ANSWER)}'; echo more; echo err >&2`)).python.version).toBe("3.12.1");
  });
});

test("beets and mutagen: null when the interpreter has no such module", async () => {
  const python = fakePython("py/python3", `echo 'intake-doctor:${JSON.stringify({ python: "3.14.7", beets: null, mutagen: null })}'`);
  expect(await doctor({ INTAKE_PYTHON: python })).toMatchObject({ python: { version: "3.14.7", error: null }, beets: null, mutagen: null });
});

const REAL_PYTHON = Bun.which("python3");

describe.skipIf(REAL_PYTHON === null)("a real interpreter", () => {
  const run = (cwd: string, extra: Record<string, string>) => {
    const r = runCli(["doctor", "--json"], childEnv(w.dir, { INTAKE_PYTHON: REAL_PYTHON!, ...extra }), cwd);
    expect(r.code).toBe(0);
    return r.json().data as DoctorData;
  };

  test("the probe reads the modules' versions, writes no bytecode, and runs nothing from the working directory", () => {
    const site = w.mkdir("site");
    w.file("site/beets/__init__.py", "print('hello from beets')\n__version__ = '9.9.1'\n");
    w.file("site/mutagen/__init__.py", "version = (1, 2, 3)\nversion_string = '1.2.3'\n");
    const cwd = w.mkdir("cwd");
    for (const name of ["json.py", "beets.py", "mutagen.py"]) w.file(`cwd/${name}`, `open(${JSON.stringify(join(w.dir, "planted"))}, "a").write("x")\n`);
    const d = run(cwd, { PYTHONPATH: site });
    expect(d.python).toEqual({ path: REAL_PYTHON!, source: "env", version: expect.stringMatching(/^\d+\.\d+\.\d+$/), error: null });
    expect([d.beets, d.mutagen]).toEqual(["9.9.1", "1.2.3"]);
    expect(existsSync(join(w.dir, "planted"))).toBe(false);
    expect(tree(site).filter((p) => p.includes("__pycache__"))).toEqual([]);
  });

  test("a module that breaks on import counts as not importable; the rest is still read", () => {
    const site = w.mkdir("site");
    w.file("site/beets/__init__.py", "raise SystemExit(7)\n");
    w.file("site/mutagen/__init__.py", "version_string = '1.2.3'\n");
    const d = run(w.dir, { PYTHONPATH: site });
    expect(d).toMatchObject({ python: { error: null }, beets: null, mutagen: "1.2.3" });
  });
});

test("scripts: both are there when run from source; null for one that is missing", async () => {
  const { scripts } = await doctor();
  for (const p of Object.values(scripts)) expect(existsSync(p!)).toBe(true);
  w.file("shim/tag_io.py");
  w.mkdir("shim", "beets_identify.py");
  expect(existingScript("tag_io.py", join(w.dir, "shim"))).toBe(join(w.dir, "shim", "tag_io.py"));
  expect(existingScript("beets_identify.py", join(w.dir, "shim"))).toBeNull(); // not a file
  expect(existingScript("tag_io.py", join(w.dir, "nope"))).toBeNull();
});

test("shim_override: INTAKE_BEETS_SHIM set; python.path is unchanged by it", async () => {
  const python = fakePython("py/python3");
  const d = await doctor({ INTAKE_PYTHON: python, INTAKE_BEETS_SHIM: "/other/python /other/shim.py" });
  expect(d).toMatchObject({ shim_override: true, python: { path: python } });
  expect((await doctor({ INTAKE_BEETS_SHIM: "" })).shim_override).toBe(false);
});

test("tools: 7z is 7zz, else 7z; a file that cannot be run is not a tool", async () => {
  exe("bin/7z", "");
  w.file("bin/flac", "not executable");
  expect((await doctor()).tools).toEqual({ flac: null, metaflac: null, "7z": join(bin, "7z"), unar: null });
  exe("bin/7zz", "");
  expect((await doctor()).tools["7z"]).toBe(join(bin, "7zz"));
});

describe("the Discogs token", () => {
  const SECRET = "SECRET-not-a-real-token";
  const tokenFile = (text: string, mode: number) => {
    chmodSync(w.file("discogs_token", text), mode);
    return join(w.dir, "discogs_token");
  };
  const state = async (over: Record<string, string> = {}) => (await doctor(over)).discogs_token;

  test("ok, missing, file_mode", async () => {
    expect(await state()).toBe("missing");
    expect(await state({ DISCOGS_TOKEN: "  " })).toBe("missing");
    expect(await state({ DISCOGS_TOKEN: SECRET })).toBe("ok");
    tokenFile(`${SECRET}\nsecond line\n`, 0o600);
    expect(await state()).toBe("ok");
    tokenFile(`\n${SECRET}\n`, 0o600); // only the first line counts
    expect(await state()).toBe("missing");
    tokenFile("", 0o600);
    expect(await state()).toBe("missing");
    for (const mode of [0o644, 0o640, 0o604]) {
      tokenFile(SECRET, mode);
      expect(await state()).toBe("file_mode");
    }
    expect(await state({ DISCOGS_TOKEN: SECRET })).toBe("ok"); // the variable wins
    for (const mode of [0o400, 0o600, 0o700]) {
      tokenFile(SECRET, mode);
      expect(await state()).toBe("ok");
      chmodSync(join(w.dir, "discogs_token"), 0o600);
    }
  });

  test("discogs_token_file: INTAKE_DISCOGS_TOKEN_FILE, else the one in the home folder", async () => {
    expect((await doctor({ INTAKE_DISCOGS_TOKEN_FILE: join(w.dir, "elsewhere") })).discogs_token_file).toBe(join(w.dir, "elsewhere"));
    // Checked in a child with its own HOME; the file there does not exist.
    const { INTAKE_DISCOGS_TOKEN_FILE: _, ...rest } = childEnv(w.dir, { INTAKE_PYTHON: "/nonexistent/python" });
    const r = runCli(["doctor", "--json"], rest);
    expect(r.json().data).toMatchObject({ discogs_token: "missing", discogs_token_file: join(w.dir, ".config", "intake", "discogs_token") });
  });

  test("never printed, for a program or a person, from the variable or the file, nor given to the interpreter", () => {
    const file = tokenFile(SECRET, 0o600);
    const python = fakePython("py/python3", `/usr/bin/env >> '${w.dir}/seen-env'\necho "err $DISCOGS_TOKEN" >&2\necho "intake-doctor:{\\"python\\": \\"3.1.0 $DISCOGS_TOKEN\\"}"`);
    const given: Record<string, string>[] = [{ DISCOGS_TOKEN: SECRET }, { INTAKE_DISCOGS_TOKEN_FILE: file }];
    for (const extra of given) {
      for (const args of [["doctor"], ["doctor", "--json"], ["doctor", "--force", "--json"]]) {
        const r = runCli(args, childEnv(w.dir, { INTAKE_PYTHON: python, ...extra }));
        expect(r.stdout + r.stderr).not.toContain(SECRET);
        expect(r.stdout + r.stderr).toMatch(args.includes("--force") ? /E_BAD_ARGS/ : /"discogs_token": ?"ok"/);
      }
    }
    expect(readFileSync(join(w.dir, "seen-env"), "utf8")).not.toContain(SECRET);
  });
});

test("through the CLI: no rules folder needed, --dry-run accepted and ignored, nothing written", () => {
  const python = fakePython("py/python3", `echo 'intake-doctor:${JSON.stringify(ANSWER)}'`);
  mkdirSync(join(w.dir, "cwd"));
  const before = tree(w.dir);
  const call = (...args: string[]) => runCli(["doctor", "--json", ...args], childEnv(w.dir, { INTAKE_PYTHON: python, PATH: bin }), join(w.dir, "cwd"));
  const r = call();
  expect(r.code).toBe(0);
  expect(r.json()).toMatchObject({ ok: true, errors: [], data: { python: { version: "3.12.1", error: null }, discogs_token: "missing" } });
  expect(Object.keys(r.json().data).sort()).toEqual(
    ["beets", "discogs_token", "discogs_token_file", "mutagen", "python", "scripts", "shim_override", "tools"],
  );
  expect(call("--dry-run").json()).toEqual(r.json());
  expect(tree(w.dir).filter((p) => p !== "starts")).toEqual(before);
});
