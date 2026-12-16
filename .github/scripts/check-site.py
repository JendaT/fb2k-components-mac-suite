"""Check the exact Pages upload tree, including image metadata and binary files."""
import html
import re
import sys
from pathlib import Path

PRIVATE = re.compile(rb"/users/|/volumes/|music\.hq|ti_download|save\s+to\s+(?:library|folder)", re.I)
# Match offers about music, without joining unrelated release notes and download buttons.
ACTION = r"(?:download|export)(?:s|ed|ing)?"
MEDIA = r"(?:music|audio|tracks?|songs?|albums?|playlists?|files?|streams?|favorites?|content|releases?)"
OFFER = re.compile(
    rf"\b(?:"
    rf"{ACTION}\s+(?:(?:all|your|any|the|selected|a|an|lossless|hi-res)\s+)*tidal(?!\s+(?:component|plugin|v\d))"
    rf"|{ACTION}\s+(?:[\w-]+\s+){{0,5}}from\s+tidal"
    rf"|tidal(?:\s*[:–—-]\s*|\s+)(?:{MEDIA}\s+)?{ACTION}"
    rf"|tidal\s+(?:[\w-]+\s+){{0,4}}{MEDIA}\s+(?:can be |are |for |to )?{ACTION}"
    rf"|tidal\s+(?:supports?|offers?|enables?|allows?)\s+(?:offline |local )?{ACTION}"
    rf"|tidal\s+(?:[\w-]+\s+){{0,6}}{ACTION}\s+(?:[\w-]+\s+){{0,3}}{MEDIA}"
    rf")\b", re.I
)


def denied(data):
    if PRIVATE.search(data):
        return "private path or restricted wording"
    text = html.unescape(data.decode("utf-8", errors="replace"))
    text = re.sub(r"<[^<>]{1,512}>", " ", text)
    text = re.sub(r"\s+", " ", text)
    if OFFER.search(text) or re.search(r"save\s+to\s+(library|folder)\b", text, re.I):
        return "restricted publication wording"
    return None


if __name__ == "__main__":
    failed = False
    for file in sorted(Path("site").rglob("*")):
        if file.is_file() and (reason := denied(file.read_bytes())):
            print(f"{file}: {reason}", file=sys.stderr)
            failed = True
    sys.exit(failed)
