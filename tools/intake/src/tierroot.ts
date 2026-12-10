// Tier root availability. A placement must never land on a tier root that is
// missing, nor on a stale mount point: when a share is not mounted,
// /Volumes/<share> can still exist as an empty dir on the local disk, and
// execute would write the library copy there (and propose would read every
// collection there as empty). Nor may a root configured under
// /Volumes/<share> resolve anywhere but onto that mounted share: a symlink
// (in the root or any of its components) pointing at the local disk, at
// another share, or at a local dir mounted or linked inside the share would
// put the library copy somewhere other than the share the config names.
// propose and execute refuse such a root with E_NO_TARGET, per root.

import { realpathSync, statSync } from "node:fs";
import { resolve } from "node:path";
import type { TierDef } from "./types.ts";

/** The filesystem facts the check needs; injected so tests never touch /Volumes. */
export interface MountFs {
  /** Canonical path of an existing directory; null when it does not exist or is not a directory. */
  realDir(path: string): string | null;
  /** st_dev of a path; null when it cannot be stat'ed. */
  dev(path: string): number | null;
}

export const DISK_MOUNT_FS: MountFs = {
  realDir(p) {
    try {
      const real = realpathSync.native(p);
      return statSync(real).isDirectory() ? real : null;
    } catch {
      return null;
    }
  },
  dev(p) {
    try {
      return statSync(p).dev;
    } catch {
      return null;
    }
  },
};

const VOLUMES = "/Volumes";

/** The configured tier whose root holds `target` (the longest matching root). */
export function tierOf(target: string, tiers: Record<string, TierDef>): { name: string; root: string } | null {
  const t = resolve(target);
  let best: { name: string; root: string } | null = null;
  for (const [name, def] of Object.entries(tiers)) {
    const root = resolve(def.root);
    if ((t === root || t.startsWith(root + "/")) && (!best || root.length > best.root.length)) best = { name, root };
  }
  return best;
}

/** The `/Volumes/<name>` dir that `path` lies in (or is), or null. */
function volumeOf(path: string): string | null {
  const m = /^\/Volumes\/([^/]+)(?:\/|$)/.exec(path);
  return m ? `${VOLUMES}/${m[1]}` : null;
}

/** True when `path` is `dir` or lies under it. */
function within(path: string, dir: string): boolean {
  return path === dir || path.startsWith(dir + "/");
}

/**
 * Why tier `name` (root `root`) cannot take placements, or null when it can.
 * Refused:
 * - the root does not exist (or is not a directory);
 * - the volume dir /Volumes/<share> is not a mount point (same st_dev as
 *   /Volumes), i.e. a leftover dir on the local disk where a share should be
 *   mounted. <share> is the one the configured root names when it is
 *   configured under /Volumes, else the one its real path lies in;
 * - a root configured under /Volumes/<share> whose real path leaves that
 *   share: it must stay under /Volumes/<share> (canonical, itself a dir in
 *   /Volumes) and have the share's st_dev, the same mounted filesystem.
 * A root not configured under /Volumes may resolve anywhere: only the
 * mount point check applies, to the volume its real path lies in.
 * An empty tier root on a mounted share is fine.
 */
export function tierRootProblem(name: string, root: string, fs: MountFs = DISK_MOUNT_FS): string | null {
  const real = fs.realDir(root);
  if (real === null) return `tier ${name} root not found: ${root}`;
  const configuredShare = volumeOf(resolve(root));
  const mount = configuredShare ?? volumeOf(real);
  if (mount === null) return null;
  const volumesDev = fs.dev(VOLUMES);
  const mountDev = fs.dev(mount);
  if (volumesDev !== null && mountDev !== null && volumesDev === mountDev) {
    return `tier ${name} root ${root} is not on a mounted volume (${mount} is not a mount point)`;
  }
  if (configuredShare !== null) {
    const realShare = fs.realDir(configuredShare);
    const onShare =
      realShare !== null &&
      volumeOf(realShare) === realShare &&
      within(real, realShare) &&
      mountDev !== null &&
      fs.dev(real) === mountDev;
    if (!onShare) {
      return `tier ${name} root ${root} resolves to ${real}, which is not on the volume mounted at ${configuredShare}`;
    }
  }
  return null;
}

/** tierRootProblem for the tier holding `target`; null when no configured tier holds it. */
export function targetTierProblem(target: string, tiers: Record<string, TierDef>, fs: MountFs = DISK_MOUNT_FS): string | null {
  const tier = tierOf(target, tiers);
  return tier ? tierRootProblem(tier.name, tier.root, fs) : null;
}
