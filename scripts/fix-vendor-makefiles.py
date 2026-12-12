#!/usr/bin/env python3
"""Drop blob references whose source file was not extracted.

Why this is necessary and not cosmetic: `extract_utils.sh` writes a
PRODUCT_COPY_FILES entry for every line of proprietary-files.txt, even when the
file was reported as "not found in source". AOSP's make does not tolerate a
copy whose source does not exist, so `mka bacon` would abort at parse time with
a message about a missing product copy file - after the source has been synced
and the whole vendor tree extracted.

Only the measured mustang cases below are tolerated (absent from the dump, or
a malformed proprietary-files.txt line no dump can satisfy). Any other missing
source is a hard error, so a future extraction regression cannot silently
produce an incomplete ROM.

The script rewrites the whole PRODUCT_COPY_FILES block (instead of deleting
single lines) because deleting the last entry of a backslash-continued block
would leave a dangling continuation that swallows the next rule. It also checks
`srcs: [...]` of generated Soong prebuilts, where a missing file is equally
fatal.
"""

import re
import sys
from pathlib import Path

# Paths in the generated makefiles are relative to the source root. The
# vendor directory may be passed relative to that root or as an absolute
# path; it must never be resolved against the caller's working directory
# (that once made this script find no makefiles at all and report success).
root = Path(sys.argv[1]).resolve()
vendor_arg = Path(sys.argv[2])
vendor_dir = vendor_arg if vendor_arg.is_absolute() else root / vendor_arg

TOLERATED_SUFFIXES = (
    "proprietary/vendor/bin/wlan_assistant",
    "proprietary/vendor/etc/init/wlan_assistant.rc",
    "proprietary/vendor/lib/libsuspend.so",
    "proprietary/vendor/etc/audio-algorithms/coefs_FilterBank_160.cfg",
)

problems: list[str] = []
dropped: list[str] = []


def resolve_src(src: str, mk_path: Path) -> Path:
    # $(LOCAL_PATH) in a generated makefile is the makefile's directory.
    if src.startswith("$(LOCAL_PATH)/"):
        return mk_path.parent / src.removeprefix("$(LOCAL_PATH)/")
    return root / src


def rewrite_copy_block(path: Path) -> None:
    lines = path.read_text().splitlines()
    out: list[str] = []
    i = 0
    changed = False
    while i < len(lines):
        line = lines[i]
        match = re.match(r"^(PRODUCT_COPY_FILES\s*\+?=)\s*(.*)$", line)
        if not match:
            out.append(line)
            i += 1
            continue
        header, rest = match.group(1), match.group(2)
        entries: list[str] = []
        comments: list[str] = []
        # Entries may start on the header line itself.
        pending = rest
        while True:
            cont = pending.rstrip().endswith("\\")
            body = pending.rstrip().removesuffix("\\").strip()
            if body.startswith("#"):
                comments.append(body)
            elif body:
                entries.extend(body.split())
            i += 1
            if not cont or i >= len(lines):
                break
            pending = lines[i]
        kept = []
        for entry in entries:
            src = entry.split(":", 1)[0]
            if resolve_src(src, path).exists():
                kept.append(entry)
            elif src.endswith(TOLERATED_SUFFIXES):
                dropped.append(f"{path.name}: {src}")
            else:
                problems.append(f"{path.name}: missing copy source: {src}")
                kept.append(entry)
        if len(kept) != len(entries):
            changed = True
        out.extend(comments)
        if kept:
            out.append(f"{header} \\")
            for n, entry in enumerate(kept):
                suffix = " \\" if n < len(kept) - 1 else ""
                out.append(f"    {entry}{suffix}")
        else:
            out.append(header)
    if changed:
        path.write_text("\n".join(out) + "\n")


def check_bp_srcs(path: Path) -> None:
    # Soong srcs are relative to the directory that contains Android.bp, while
    # PRODUCT_COPY_FILES paths in the generated .mk are relative to the root.
    text = path.read_text()
    for block in re.findall(r"srcs:\s*\[(.*?)\]", text, re.S):
        for src in re.findall(r'"([^"]+)"', block):
            if not (path.parent / src).exists():
                problems.append(f"{path.name}: prebuilt source missing: {src}")


mk_files = sorted(vendor_dir.glob("*.mk"))
if not mk_files:
    print(f"ERROR: no .mk files found in {vendor_dir}", file=sys.stderr)
    sys.exit(1)
for mk in mk_files:
    rewrite_copy_block(mk)
for bp in vendor_dir.glob("Android.bp"):
    check_bp_srcs(bp)

if dropped:
    print(f"dropped {len(dropped)} tolerated dangling PRODUCT_COPY_FILES entr(y/ies):")
    for d in dropped:
        print(f"  - {d}")
else:
    print("all PRODUCT_COPY_FILES sources exist")

if problems:
    print("ERROR: unresolved vendor references:", file=sys.stderr)
    for p in problems:
        print(f"  - {p}", file=sys.stderr)
    sys.exit(1)
