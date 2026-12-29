// Bootstrap (doc 02): one-off read-only scan of an existing canonical tree
// producing genre-map.yaml, label-map.yaml and naming-variants-report.md.
// Layout assumption: <tree>/<[Collection]>/<Artist>/<release dirs> with flat
// release dirs (or slot dirs like "[Releases]") parsed by grammar. A release
// dir may hold disc dirs (CD1, CD2 …): under an artist dir they are never
// looked at; directly under a collection (no artist level) the entry is one
// release, not an artist dir.
// Various Artists is never an artist entry: a VA credit (parsed from a release
// name, an artist dir named VA, or a flat-files dir) would otherwise vote in
// the assign engine's artist tier for every compilation. A VA release still
// counts as a release, in the grammar table, and for its label.
// Likewise a self-released or no-label credit (isNoLabel: "Self-Released",
// "Not On Label (…)", "No Label") is never a label entry: it would vote in the
// label tier for every self-released release. The release still counts as a
// release, in the grammar table, and for its artist.
//
// What cannot be read is never dropped silently (doc 03 "Setup commands",
// amendment 005): an unreadable tree root or collection folder, or a root
// that lists other collections at the end (a share that went away), makes
// the result unusable (`unreadable`, `changed`); any other unreadable entry
// is skipped and counted (`readErrors`).

import { readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { bareLabel, parseDirName } from "./naming.ts";
import type { GenreMap, LabelMap } from "./rules.ts";
import { DISC_DIR_RE, hasVariousArtistsPrefix, isJunkDir, isNoLabel, isVariousArtists, round2, sameList } from "./util.ts";

export interface TreeSpec {
  path: string;
  weight: number; // 1.0 for curated trees; <1 for legacy priors (doc 02)
}

export interface BootstrapResult {
  genre: GenreMap;
  labels: LabelMap;
  report: string;
  stats: { collections: number; artists: number; labels: number; releases: number; unparsed: number };
  /** Tree roots and collection folders that could not be listed. Not empty: nothing below them was walked. */
  unreadable: string[];
  /** Tree roots that could not be listed at the end, or listed other collection folders than at the start. */
  changed: string[];
  /** Other entries skipped because they could not be read, in walk order. */
  readErrors: string[];
}

/** What the walk reads; injected so tests can fail one read, or act between two. */
export interface WalkFs {
  readdir(dir: string): string[];
  /** Follows symlinks. */
  stat(path: string): { isDirectory(): boolean; isFile(): boolean };
}

export const DISK_WALK: WalkFs = { readdir: (dir) => readdirSync(dir), stat: (path) => statSync(path) };

/** A NAS's recycle bin and snapshots, beside the junk folders of doc 01 (isJunkDir). */
const NAS_JUNK_DIRS = new Set(["#recycle", "#snapshot"]);

/** At most this many unparsed names go into the report. */
const UNPARSED_SHOWN = 30;

/** Never read, at any level. */
function isSkipped(name: string): boolean {
  return name.startsWith(".") || isJunkDir(name) || NAS_JUNK_DIRS.has(name.toLowerCase());
}

/** A release holding disc dirs: most of its subdirs are disc dirs (the rest may be scans, artwork …). */
function isDiscSet(subs: string[]): boolean {
  const discs = subs.filter((n) => DISC_DIR_RE.test(n)).length;
  return discs > 0 && discs * 2 > subs.length;
}

/** A VA credit, plain ("VA", "Various Artists") or as a scene-name prefix ("VA  Title (2013) FLAC"). */
function isVaName(name: string): boolean {
  return isVariousArtists(name) || hasVariousArtistsPrefix(name);
}

interface Listing {
  dirs: string[];
  hasFiles: boolean;
}

export function bootstrapTrees(trees: readonly TreeSpec[], fs: WalkFs = DISK_WALK): BootstrapResult {
  const artists: Record<string, Record<string, number>> = {};
  const labels: Record<string, Record<string, number>> = {};
  const grammarCounts: Record<string, number> = {};
  const unparsed: string[] = [];
  let unparsedCount = 0;
  let releaseCount = 0;
  const collections = new Set<string>();
  const unreadable: string[] = [];
  const changed: string[] = [];
  const readErrors: string[] = [];

  /** A folder's entries, sorted; null when it cannot be listed. An entry whose stat fails goes to `failed`. */
  const list = (dir: string, failed: string[] = readErrors): Listing | null => {
    let names: string[];
    try {
      names = fs.readdir(dir);
    } catch {
      return null;
    }
    const out: Listing = { dirs: [], hasFiles: false };
    for (const name of names.sort()) {
      if (isSkipped(name)) continue;
      const path = join(dir, name);
      try {
        const st = fs.stat(path);
        if (st.isDirectory()) out.dirs.push(name);
        else if (st.isFile()) out.hasFiles = true;
      } catch {
        failed.push(path);
      }
    }
    return out;
  };

  /** As `list`, for a folder below a collection: one that cannot be listed is a read error, and empty. */
  const listBelow = (dir: string): Listing => {
    const listing = list(dir);
    if (listing !== null) return listing;
    readErrors.push(dir);
    return { dirs: [], hasFiles: false };
  };

  const bump = (map: Record<string, Record<string, number>>, key: string, collection: string, w: number) => {
    // hasOwn: a folder may be named "constructor".
    const counts = Object.hasOwn(map, key) ? map[key]! : {};
    counts[collection] = round2((Object.hasOwn(counts, collection) ? counts[collection]! : 0) + w);
    map[key] = counts;
  };

  const countRelease = (collection: string, artist: string | null, dirName: string, w: number) => {
    const parsed = parseDirName(dirName);
    if (parsed) grammarCounts[parsed.grammar] = (grammarCounts[parsed.grammar] ?? 0) + 1;
    else if (++unparsedCount <= UNPARSED_SHOWN) unparsed.push(dirName);
    releaseCount++;
    const who = artist ?? parsed?.artist;
    if (!who) return;
    if (!isVaName(who)) bump(artists, who, collection, w);
    if (!parsed?.label) return;
    const label = parsed.catno === null ? bareLabel(parsed.label) : parsed.label;
    if (!isNoLabel(label)) bump(labels, label, collection, w);
  };

  // Every tree root and collection folder first: one that cannot be listed
  // ends the run, and this way within seconds instead of after the walk.
  const roots = trees.map((tree) => {
    const names = list(tree.path)?.dirs ?? null;
    if (names === null) unreadable.push(tree.path);
    const listed: { name: string; dir: string; entries: string[] }[] = [];
    for (const name of names ?? []) {
      const dir = join(tree.path, name);
      const entries = list(dir)?.dirs ?? null;
      if (entries === null) unreadable.push(dir);
      else listed.push({ name, dir, entries });
    }
    return { tree, names: names ?? [], listed };
  });

  if (unreadable.length === 0) {
    for (const { tree, listed } of roots) {
      for (const { name: collection, dir, entries } of listed) {
        collections.add(collection);
        for (const entry of entries) {
          const entryDir = join(dir, entry);
          const parsed = parseDirName(entry);
          if (parsed?.artist && parsed.album) {
            // Flat release dir directly under the collection.
            countRelease(collection, null, entry, tree.weight);
          } else if (/^\[.*\]$/.test(entry)) {
            // Slot dir ([Releases], [Compilations], ...) holding flat releases.
            for (const rel of listBelow(entryDir).dirs) countRelease(collection, null, rel, tree.weight);
          } else {
            const { dirs: releases, hasFiles } = listBelow(entryDir);
            if (isDiscSet(releases)) {
              // Release with disc dirs and no artist level: one release. Its
              // artist comes only from a name parse, never from the dir name.
              countRelease(collection, null, entry, tree.weight);
              continue;
            }
            // Artist dir: subdirs are releases; flat files count as one release.
            for (const rel of releases) countRelease(collection, entry, rel, tree.weight);
            if (releases.length === 0 && hasFiles) {
              releaseCount++;
              if (!isVaName(entry)) bump(artists, entry, collection, tree.weight);
            }
          }
        }
      }
    }
    // A share that went away during the walk: its root is gone, or lists
    // what the local folder under the mount point holds.
    for (const { tree, names } of roots) {
      const now = list(tree.path, []);
      if (now === null || !sameList(now.dirs, names)) changed.push(tree.path);
    }
  }

  const lines = [
    "# Naming variants report",
    "",
    "Evidence for the naming-convention TBDs (doc 02). Generated by `intake bootstrap`.",
    "",
    "| grammar | releases |",
    "|---|---|",
    ...Object.entries(grammarCounts)
      .sort((a, b) => b[1] - a[1])
      .map(([g, n]) => `| ${g} | ${n} |`),
    "",
    `Unparsed release dir names: ${unparsedCount === 0 ? "none" : unparsedCount > UNPARSED_SHOWN ? `${unparsedCount}, the first ${UNPARSED_SHOWN}:` : ""}`,
    ...unparsed.map((n) => `- \`${n}\``),
    "",
  ];

  return {
    genre: { artists, feedback: {}, aliases: {}, exceptions: [] },
    labels: { labels },
    report: lines.join("\n"),
    stats: {
      collections: collections.size,
      artists: Object.keys(artists).length,
      labels: Object.keys(labels).length,
      releases: releaseCount,
      unparsed: unparsedCount,
    },
    unreadable,
    changed,
    readErrors,
  };
}
