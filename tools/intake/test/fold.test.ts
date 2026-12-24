// fold and skeleton (tag plan, "Hint rules"): the comparison keys of the tag
// comparison. fold: NFC, NFKD with the marks dropped, casefold, typographic
// punctuation to ASCII, whitespace collapsed. skeleton: fold without any
// punctuation. Synthetic strings only.

import { expect, test } from "bun:test";
import * as F from "../src/fold.ts";

test("fold: NFKD drops the combining marks, also from NFD input", () => {
  expect(F.fold("Åpìs")).toBe("apis");
  expect(F.fold("Åpìs")).toBe("apis");
  expect(F.fold("Crème Brûlée")).toBe("creme brulee");
  expect(F.fold("Dvořák Łódź")).toBe("dvorak łodz"); // ł has no decomposition: it stays a letter
});

test("fold: casefold, including ß and final sigma", () => {
  expect(F.fold("EXAMPLE Artist")).toBe("example artist");
  expect(F.fold("Straße")).toBe(F.fold("STRASSE"));
  expect(F.fold("ΣΟΦΟΣ")).toBe(F.fold("σοφος"));
  expect(F.fold("İstanbul")).toBe("istanbul");
});

test("fold: typographic punctuation maps to ASCII", () => {
  expect(F.fold("Don’t Stop")).toBe("don't stop");
  expect(F.fold("Don‘t")).toBe("don't");
  expect(F.fold("“Quoted”")).toBe('"quoted"');
  expect(F.fold("Part 1 – Part 2 — End")).toBe("part 1 - part 2 - end");
  expect(F.fold("Wait…")).toBe("wait...");
  expect(F.fold("Don´t")).toBe("don't"); // U+00B4 would be a space and a mark under NFKD
  expect(F.fold("Don`t")).toBe("don't");
  expect(F.fold("ＥＸＡＭＰＬＥ！")).toBe("example!");
});

test("fold: whitespace collapsed and trimmed", () => {
  expect(F.fold("  Example \t Artist  Name \n")).toBe("example artist name");
});

test("skeleton: fold without any punctuation", () => {
  expect(F.skeleton("Don't Stop Me Now")).toBe("dont stop me now");
  expect(F.skeleton("DON’T STOP ME NOW")).toBe("dont stop me now");
  expect(F.skeleton("Title (Remix)")).toBe("title remix");
  expect(F.skeleton("Title Remix")).toBe("title remix");
  expect(F.skeleton("Example - Track")).toBe("example track");
  expect(F.skeleton("AB/CD")).toBe("abcd");
  expect(F.skeleton("Café Del Mar…")).toBe("cafe del mar");
  expect(F.skeleton("Track #1 & More!")).toBe("track 1 more");
  expect(F.skeleton("...")).toBe("");
});
