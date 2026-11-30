#!/usr/bin/env bash
# Package an allowlisted set of classic SpyGlass evidence for review. Work
# databases, source snapshots, tool installations, and environment dumps are
# intentionally excluded.
set -u -o pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
RUN_DIR=${1:-}
ARCHIVE=${2:-}

if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: python3 is required to package results." >&2
    exit 127
fi

if [[ -z "$RUN_DIR" ]]; then
    RUN_DIR=$(python3 - "$REPO_ROOT" <<'PY'
from pathlib import Path
import sys

base = Path(sys.argv[1]) / "build" / "spyglass_classic"
runs = sorted(
    (p for p in base.iterdir() if p.is_dir() and (p / "run_summary.tsv").is_file()),
    key=lambda p: p.name,
) if base.is_dir() else []
if not runs:
    raise SystemExit("No classic SpyGlass run directory was found; pass RUN_DIR explicitly.")
print(runs[-1])
PY
    )
    if [[ -z "$RUN_DIR" ]]; then
        exit 1
    fi
fi

if [[ -z "$ARCHIVE" ]]; then
    ARCHIVE="$REPO_ROOT/build/spyglass_classic/$(basename "$RUN_DIR")_results.tar.gz"
fi

python3 - "$RUN_DIR" "$ARCHIVE" <<'PY'
from pathlib import Path
import hashlib
import sys
import tarfile

run = Path(sys.argv[1]).expanduser().resolve()
archive = Path(sys.argv[2]).expanduser().resolve()
if not run.is_dir() or not (run / "run_summary.tsv").is_file():
    raise SystemExit(f"Not a classic SpyGlass run directory: {run}")
if archive == run or run in archive.parents:
    raise SystemExit("The archive must be outside the run directory.")
if archive.exists():
    raise SystemExit(f"Refusing to overwrite existing archive: {archive}")

selected = []
for name in ("run_metadata.txt", "source_state.txt", "run_summary.tsv", "preflight_status.txt"):
    path = run / name
    if path.is_file() and not path.is_symlink():
        selected.append(path)

for path in run.rglob("*"):
    if not path.is_file() or path.is_symlink():
        continue
    relative = path.relative_to(run)
    if (
        "logs" in relative.parts
        or "reports" in relative.parts
        or "constraints" in relative.parts
        or "preflight" in relative.parts
        or path.name in {"command.txt", "tool_exit_code.txt"}
    ):
        selected.append(path)

selected = sorted(set(selected), key=lambda p: str(p.relative_to(run)))
if not selected:
    raise SystemExit("No preflight logs, reports, or run metadata were found.")

manifest = run / "package_manifest.sha256"
lines = []
for path in selected:
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    lines.append(f"{digest}  {path.relative_to(run)}")
manifest.write_text("\n".join(lines) + "\n", encoding="utf-8")
selected.append(manifest)

archive.parent.mkdir(parents=True, exist_ok=True)
with tarfile.open(archive, "w:gz") as bundle:
    for path in selected:
        relative = path.relative_to(run)
        bundle.add(path, arcname=str(Path(run.name) / relative), recursive=False)

size_mib = archive.stat().st_size / (1024 * 1024)
print(f"Packaged {len(selected)} files: {archive}")
print(f"Archive size: {size_mib:.2f} MiB")
print("Review local paths or site details in logs before public disclosure.")
print("Upload the archive for diagnosis; do not treat completion as a clean result.")
PY
