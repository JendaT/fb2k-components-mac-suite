// Paths under /Volumes for the setup commands (doc 03 "Paths under /Volumes",
// amendment 005): nothing is created, written or read under a
// /Volumes/<name> that is missing or not a mount point. When a share is not
// mounted, /Volumes/<name> can still exist as a folder on the local disk
// (src/tierroot.ts makes the same check for placements).

import { readlinkSync } from "node:fs";
import { dirname, isAbsolute, join, resolve } from "node:path";
import { DISK_MOUNT_FS } from "./tierroot.ts";

/** Where volumes are mounted, and st_dev of a path; injected so tests never touch /Volumes. */
export interface VolumeFs {
  /** Canonical path of the folder that holds the mount points. */
  root: string;
  /** Other spellings of `root`: macOS also shows /Volumes as /System/Volumes/Data/Volumes. */
  aliases?: readonly string[];
  /** st_dev of a path (symlinks followed); null when it cannot be stat'ed. */
  dev(path: string): number | null;
}

export const DISK_VOLUMES: VolumeFs = { root: "/Volumes", aliases: ["/System/Volumes/Data/Volumes"], dev: DISK_MOUNT_FS.dev };

/** A symlink chain longer than this is a loop (the kernel's own limit is 32). */
const MAX_LINKS = 40;

/**
 * The `/Volumes/<name>` that `path` lies in (or is), when that is missing or
 * not a mount point; else null. Symlinks are followed one component at a
 * time, whether or not their target exists: a link into an unmounted share
 * is a path on that share. A symlink directly in /Volumes counts as the
 * volume it leads to.
 */
export function unmountedVolume(path: string, volumes: VolumeFs = DISK_VOLUMES): string | null {
  const todo = resolve(path).split("/").filter(Boolean);
  let dir = "/";
  let links = 0;
  while (todo.length > 0) {
    const name = todo.shift()!;
    if (name === "." || name === "") continue;
    if (name === "..") {
      dir = dirname(dir);
      continue;
    }
    const next = join(dir, name);
    // The boot volume is case-insensitive by default, so /volumes is /Volumes.
    if (isVolumesRoot(dir, volumes) && !isMounted(join(volumes.root, name), volumes)) return join(volumes.root, name);
    const target = linkTarget(next);
    if (target === null) {
      dir = next;
      continue;
    }
    if (++links > MAX_LINKS) return null;
    todo.unshift(...target.split("/"));
    if (isAbsolute(target)) dir = "/";
  }
  return null;
}

function isVolumesRoot(dir: string, volumes: VolumeFs): boolean {
  const d = dir.toLowerCase();
  return [volumes.root, ...(volumes.aliases ?? [])].some((r) => r.toLowerCase() === d);
}

function isMounted(volume: string, volumes: VolumeFs): boolean {
  const dev = volumes.dev(volume);
  const rootDev = volumes.dev(volumes.root);
  return dev !== null && rootDev !== null && dev !== rootDev;
}

/** A symlink's target; null when `path` is not a symlink or does not exist. */
function linkTarget(path: string): string | null {
  try {
    return readlinkSync(path);
  } catch {
    return null;
  }
}
