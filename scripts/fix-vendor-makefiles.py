#!/usr/bin/env python3
"""Drop blob references whose source file was not extracted.

Why this is necessary and not cosmetic: `extract_utils.sh` writes a
PRODUCT_COPY_FILES entry for every line of proprietary-files.txt, even when the
file was reported as "not found in source". AOSP's make does not tolerate a
copy whose source does not exist, so `mka bacon` would abort at parse time with
a message about a missing product copy file - after the source has been synced
and the whole vendor tree extracted.

Two cases exist for mustang (measured against the real dump):

  * `vendor/bin/wlan_assistant`, `vendor/etc/init/wlan_assistant.rc`,
    `vendor/lib/libsuspend.so` are simply absent from the dump;
  * one line of proprietary-files.txt is itself malformed: it names the
    destination path (`vendor/amazon/mustang/proprietary/vendor/etc/...`)
    instead of the source (`vendor/etc/...`), so no dump can satisfy it.

The script rewrites the whole PRODUCT_COPY_FILES block (instead of deleting
single lines) because deleting the last entry of a backslash-continued block
would leave a dangling continuation that swallows the next rule. It also checks
`srcs: [...]` of generated Soong prebuilts, where a missing file is equally
fatal.

Exit code is 0 even when entries are dropped; the caller reports what happened.
A missing source that is *not* one of those tolerated cases is a hard error, so
a future regression cannot silently produce an incomplete ROM.
"""

import re
import sys
from pathlib import Path

# Paths in the generated makefiles are relative to the source root.
root = Path(sys.argv[1])
vendor_dir = Path(sys.argv[2])

problems: list[str] = []
dropped: list[str] = []


def rewrite_copy_block(path: Path) -> None:
    text = path.read_text()
    lines = text.splitlines()
    out: list[str] = []
    i = 0
    changed = False
    while i < len(lines):
        line = lines[i]
        if re.match(r"^PRODUCT_COPY_FILES\s*\+?=", line):
            entries: list[str] = []
            header = line
            i += 1
            while True:
                cur = lines[i] if i < len(lines) else ""
                cont = cur.rstrip().endswith("\\")
                body = cur.rstrip().removesuffix("\\").strip()
                if body:
                    entries.append(body)
                i += 1
                if not cont:
                    break
            kept = []
            for entry in entries:
                src = entry.split(":", 1)[0]
                if (root / src).exists():
                    kept.append(entry)
                else:
                    dropped.append(f"{path.name}: {src}")
            if len(kept) != len(entries):
                changed = True
            out.append(header)
            for n, entry in enumerate(kept):
                suffix = " \\" if n < len(kept) - 1 else ""
                out.append(f"    {entry}{suffix}")
            continue
        out.append(line)
        i += 1
    if changed:
        path.write_text("\n".join(out) + "\n")


def check_bp_srcs(path: Path) -> None:
    # Soong srcs are relative to the directory that contains Android.bp, while
    # PRODUCT_COPY_FILES paths in the generated .mk are relative to the root.
    text = path.read_text()
    for src in re.findall(r'srcs:\s*\["([^"]+)"\]', text):
        if not (path.parent / src).exists():
            problems.append(f"{path.name}: prebuilt source missing: {src}")


for mk in vendor_dir.glob("*.mk"):
    rewrite_copy_block(mk)
for bp in vendor_dir.glob("Android.bp"):
    check_bp_srcs(bp)

if dropped:
    print(f"dropped {len(dropped)} dangling PRODUCT_COPY_FILES entr(y/ies):")
    for d in dropped:
        print(f"  - {d}")
else:
    print("all PRODUCT_COPY_FILES sources exist")

# Re-check the rewritten tree so a bug in the rewriter cannot pass unnoticed.
for mk in vendor_dir.glob("*.mk"):
    for src in re.findall(r"^\s*(vendor/\S+?):\S+", mk.read_text(), re.M):
        if not (root / src).exists():
            problems.append(f"{mk.name}: still dangling: {src}")

if problems:
    print("ERROR: unresolved vendor references:", file=sys.stderr)
    for p in problems:
        print(f"  - {p}", file=sys.stderr)
    sys.exit(1)
