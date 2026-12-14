// The arguments of the setup commands, `init`, `bootstrap` and `doctor`
// (doc 03 "Setup commands", Arguments): each accepts only its own options,
// and anything else is E_BAD_ARGS. Every other command keeps the one lenient
// parser in src/cli.ts.

import { round2 } from "./util.ts";
import type { TreeSpec } from "./bootstrap.ts";
import type { JsonError } from "./types.ts";

export type SetupCommand = "init" | "bootstrap" | "doctor";

export interface SetupOpts {
  json: boolean;
  dryRun: boolean;
  force: boolean;
  rulesDir: string | null;
  spec: string | null;
  out: string | null;
  trees: TreeSpec[];
}

interface Accepted {
  flags: Record<string, "dryRun" | "force">;
  /** Options that take one value, given once. */
  values: Record<string, "rulesDir" | "spec" | "out">;
  /** `--tree` and `--prior-weight`, which repeat. */
  trees: boolean;
}

const ACCEPTED: Record<SetupCommand, Accepted> = {
  init: { flags: { "--dry-run": "dryRun" }, values: { "--rules-dir": "rulesDir", "--spec": "spec" }, trees: false },
  bootstrap: { flags: { "--dry-run": "dryRun", "--force": "force" }, values: { "--out": "out" }, trees: true },
  doctor: { flags: { "--dry-run": "dryRun" }, values: {}, trees: false },
};

export function isSetupCommand(cmd: string): cmd is SetupCommand {
  return Object.hasOwn(ACCEPTED, cmd);
}

/** A decimal number, as a whole: `parseFloat` would take "2x" as 2. */
const NUMBER_RE = /^\d*\.?\d+(e[+-]?\d+)?$/i;

/** Parse a setup command's arguments, `argv` without the command name. */
export function parseSetupArgs(cmd: SetupCommand, argv: readonly string[]): { opts: SetupOpts; errors: JsonError[] } {
  const accepted = ACCEPTED[cmd];
  const opts: SetupOpts = { json: false, dryRun: false, force: false, rulesDir: null, spec: null, out: null, trees: [] };
  const errors: JsonError[] = [];
  const bad = (msg: string) => errors.push({ code: "E_BAD_ARGS", msg, path: null });
  const weighted = new Set<TreeSpec>();

  let i = 0;
  /** The value of option `name`; null when there is none. An option in its place is not a value. */
  const value = (name: string): string | null => {
    const v = argv[i];
    if (v === undefined || v === "" || v.startsWith("--")) {
      if (v === "") i++;
      bad(`${name} needs an argument`);
      return null;
    }
    i++;
    return v;
  };

  while (i < argv.length) {
    const a = argv[i++]!;
    if (a === "--json") opts.json = true;
    else if (Object.hasOwn(accepted.flags, a)) opts[accepted.flags[a]!] = true;
    else if (Object.hasOwn(accepted.values, a)) {
      const key = accepted.values[a]!;
      const v = value(a);
      if (v === null) continue;
      if (opts[key] !== null) bad(`${a} given twice`);
      else opts[key] = v;
    } else if (accepted.trees && a === "--tree") {
      const v = value(a);
      if (v !== null) opts.trees.push({ path: v, weight: 1 });
    } else if (accepted.trees && a === "--prior-weight") {
      const v = value(a);
      if (v === null) continue;
      const tree = opts.trees.at(-1);
      const weight = NUMBER_RE.test(v) ? Number(v) : NaN;
      if (tree === undefined) bad("--prior-weight must follow a --tree");
      else if (weighted.has(tree)) bad(`--prior-weight given twice for --tree ${tree.path}`);
      // Counts are kept to two decimals (round2): a weight that rounds to 0
      // or overflows would publish maps the loader ignores or refuses.
      else if (!Number.isFinite(round2(weight)) || round2(weight) <= 0) bad(`--prior-weight must be a number above 0, got ${v}`);
      else {
        tree.weight = weight;
        weighted.add(tree);
      }
    } else if (a.startsWith("-")) bad(`unknown option for ${cmd}: ${a}`);
    else bad(`unexpected argument for ${cmd}: ${a}`);
  }
  return { opts, errors };
}
