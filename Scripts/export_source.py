#!/usr/bin/env python3
"""Copy the public source tree to a new directory, without local state or xattrs."""
import argparse
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "Scripts/public-files.txt"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    dest = parser.parse_args().destination.resolve()
    if dest.exists():
        parser.error("destination already exists; use a new directory")
    files = set()
    for entry in MANIFEST.read_text(encoding="utf-8").splitlines():
        if not entry or entry.startswith("#"):
            continue
        matches = sorted(ROOT.glob(entry))
        if not matches:
            parser.error(f"missing public source: {entry}")
        for path in matches:
            parts = path.relative_to(ROOT).parts
            if (not path.is_file() or path != path.resolve()
                    or any(p.startswith(".") and p not in {".gitignore", ".github"} for p in parts)):
                parser.error(f"unexpected file in manifest: {path}")
            files.add(path.relative_to(ROOT))
    dest.mkdir(parents=True)
    for rel in sorted(files):
        target = dest / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / rel, target)
        target.chmod(0o755 if (ROOT / rel).stat().st_mode & 0o111 else 0o644)
    print(f"Exported {len(files)} public files to {dest}")


if __name__ == "__main__":
    main()
