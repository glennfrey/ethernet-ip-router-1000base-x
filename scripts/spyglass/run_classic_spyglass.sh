#!/usr/bin/env bash
# Run classic SpyGlass lint and constraint-backed PCS CDC analysis.
# Tool completion and design cleanliness are deliberately separate outcomes.
set -u -o pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
MODE=${1:-all}
DEFAULT_SPYGLASS=/home/server2/synopsys/tools/spyglass/W-2024.09-SP2-2/SPYGLASS_HOME/bin/spyglass
PREFLIGHT_TIMEOUT=${SPYGLASS_PREFLIGHT_TIMEOUT:-60}

case "$MODE" in
    all|lint|cdc|preflight) ;;
    *)
        echo "Usage: bash scripts/spyglass/run_classic_spyglass.sh [all|lint|cdc|preflight]" >&2
        exit 64
        ;;
esac

if [[ ! "$PREFLIGHT_TIMEOUT" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: SPYGLASS_PREFLIGHT_TIMEOUT must be a positive integer in seconds." >&2
    exit 64
fi

if ! command -v python3 >/dev/null 2>&1; then
    echo "ERROR: python3 is required for path resolution and report collection." >&2
    exit 127
fi

TOOL_SETTING=${SPYGLASS:-}
if [[ -z "$TOOL_SETTING" ]]; then
    if [[ -x "$DEFAULT_SPYGLASS" ]]; then
        TOOL_SETTING=$DEFAULT_SPYGLASS
    else
        TOOL_SETTING=spyglass
    fi
fi

if [[ "$TOOL_SETTING" == */* ]]; then
    if [[ ! -x "$TOOL_SETTING" ]]; then
        echo "ERROR: SPYGLASS is not executable: $TOOL_SETTING" >&2
        exit 127
    fi
    TOOL_PATH=$TOOL_SETTING
else
    TOOL_PATH=$(command -v "$TOOL_SETTING" 2>/dev/null || true)
    if [[ -z "$TOOL_PATH" ]]; then
        echo "ERROR: classic spyglass was not found on PATH." >&2
        echo "Set SPYGLASS to the full classic SpyGlass executable path." >&2
        exit 127
    fi
fi

if [[ -z "${SPYGLASS_HOME:-}" ]]; then
    SPYGLASS_HOME=$(CDPATH= cd -- "$(dirname -- "$TOOL_PATH")/.." && pwd)
fi
export SPYGLASS_HOME

if [[ -n "${SPYGLASS_RUN_ROOT:-}" ]]; then
    RUN_ROOT=$SPYGLASS_RUN_ROOT
else
    RUN_ID=$(date -u +%Y%m%dT%H%M%SZ)_$$
    RUN_ROOT=$REPO_ROOT/build/spyglass_classic/$RUN_ID
fi

if [[ -e "$RUN_ROOT" ]]; then
    echo "ERROR: run directory already exists; refusing to overwrite it: $RUN_ROOT" >&2
    exit 73
fi
mkdir -p "$RUN_ROOT" || exit 73
RUN_ROOT=$(CDPATH= cd -- "$RUN_ROOT" && pwd)

{
    echo "flow=classic_spyglass"
    echo "mode=$MODE"
    echo "repository=$REPO_ROOT"
    echo "tool=$TOOL_PATH"
    echo "spyglass_home=$SPYGLASS_HOME"
    echo "started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "note=Zero exit status means flow execution only, not lint or CDC sign-off."
} > "$RUN_ROOT/run_metadata.txt"

{
    if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        echo "git_head=$(git -C "$REPO_ROOT" rev-parse HEAD)"
        echo "--- git status --short ---"
        git -C "$REPO_ROOT" status --short
    else
        echo "git_head=not_available"
        echo "note=Remote ZIP checkouts normally have no Git metadata."
    fi
} > "$RUN_ROOT/source_state.txt"

SUMMARY=$RUN_ROOT/run_summary.tsv
printf 'run\tanalysis\ttop\tgoal\texit_code\toutcome\treport_directory\n' > "$SUMMARY"
FAILURES=0
COMPLETED=0

run_preflight() {
    local name=$1
    shift
    local log="$RUN_ROOT/preflight/$name.log"
    local rc

    printf '%q ' "$TOOL_PATH" "$@" > "$RUN_ROOT/preflight/$name.command.txt"
    printf '\n' >> "$RUN_ROOT/preflight/$name.command.txt"

    if command -v timeout >/dev/null 2>&1; then
        timeout "${PREFLIGHT_TIMEOUT}s" "$TOOL_PATH" "$@" > "$log" 2>&1
        rc=$?
    else
        "$TOOL_PATH" "$@" > "$log" 2>&1
        rc=$?
    fi
    echo "$rc" > "$RUN_ROOT/preflight/$name.exit_code.txt"
    return "$rc"
}

mkdir -p "$RUN_ROOT/preflight"
echo "=== PREFLIGHT: classic SpyGlass version ==="
run_preflight version -version
VERSION_RC=$?
echo "=== PREFLIGHT: classic SpyGlass command help ==="
run_preflight help -help
HELP_RC=$?

{
    echo "version_exit_code=$VERSION_RC"
    echo "help_exit_code=$HELP_RC"
    echo "timeout_seconds=$PREFLIGHT_TIMEOUT"
    if [[ $VERSION_RC -eq 0 && $HELP_RC -eq 0 ]]; then
        echo "status=PREFLIGHT_COMMANDS_COMPLETED"
        echo "note=This does not prove that every feature license is available."
    else
        echo "status=PREFLIGHT_FAILED"
        echo "note=Inspect preserved logs; a license or command failure is not a clean result."
    fi
} > "$RUN_ROOT/preflight_status.txt"

if [[ $VERSION_RC -ne 0 || $HELP_RC -ne 0 ]]; then
    {
        echo "finished_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "completed_runs=0"
        echo "execution_issues=1"
    } >> "$RUN_ROOT/run_metadata.txt"
    echo "RESULT: preflight failed; no design analysis is claimed." >&2
    echo "Inspect: $RUN_ROOT/preflight/" >&2
    echo "Package evidence with:" >&2
    echo "  bash scripts/spyglass/collect_results.sh \"$RUN_ROOT\"" >&2
    exit 2
fi

if [[ "$MODE" == "preflight" ]]; then
    {
        echo "finished_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "completed_runs=0"
        echo "execution_issues=0"
    } >> "$RUN_ROOT/run_metadata.txt"
    echo "RESULT: version and help commands completed; feature licenses are tested by actual goals."
    echo "Run directory: $RUN_ROOT"
    exit 0
fi

resolve_filelist() {
    local source_list=$1
    local destination=$2
    python3 - "$REPO_ROOT" "$source_list" "$destination" <<'PY'
from pathlib import Path
import sys

repo = Path(sys.argv[1]).resolve()
source = Path(sys.argv[2]).resolve()
destination = Path(sys.argv[3])
lines = ["# Absolute paths resolved from " + str(source)]
for number, raw in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
    entry = raw.strip()
    if not entry or entry.startswith("#"):
        continue
    if entry != raw.strip("# \t") or entry.startswith("-"):
        raise SystemExit(f"Unsupported filelist syntax at {source}:{number}: {raw}")
    path = Path(entry)
    if not path.is_absolute():
        path = repo / path
    path = path.resolve()
    if not path.is_file():
        raise SystemExit(f"Source file does not exist: {path}")
    lines.append(str(path))
destination.write_text("\n".join(lines) + "\n", encoding="utf-8")
PY
}

make_sgdc_wrapper() {
    local destination=$1
    python3 - "$SCRIPT_DIR/constraints/pcs_1000base_x.sgdc.in" \
        "$SCRIPT_DIR/../synopsys/constraints/pcs_1000base_x.sdc" "$destination" <<'PY'
from pathlib import Path
import sys

template = Path(sys.argv[1]).read_text(encoding="utf-8")
sdc = Path(sys.argv[2]).resolve()
if any(char in str(sdc) for char in "{}\r\n"):
    raise SystemExit(f"SDC path cannot be represented safely in SGDC: {sdc}")
Path(sys.argv[3]).write_text(template.replace("@SDC_FILE@", str(sdc)), encoding="utf-8")
PY
}

harvest_outputs() {
    local work_dir=$1
    local report_dir=$2
    local log_dir=$3
    python3 - "$work_dir" "$report_dir" "$log_dir" <<'PY'
from pathlib import Path
import shutil
import sys

work = Path(sys.argv[1]).resolve()
reports = Path(sys.argv[2]).resolve()
logs = Path(sys.argv[3]).resolve()
report_suffixes = {".rpt", ".txt", ".sgdc", ".out"}
inventory = []
report_count = 0

if work.is_dir():
    for source in sorted(work.rglob("*")):
        if not source.is_file() or source.is_symlink():
            continue
        suffix = source.suffix.lower()
        if suffix not in report_suffixes and suffix != ".log":
            continue
        relative = source.relative_to(work)
        if suffix == ".log":
            destination = logs / "tool_generated" / relative
        else:
            destination = reports / "tool_generated" / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, destination)
        inventory.append(str(destination.relative_to(reports.parent)))
        if suffix == ".rpt" and destination.stat().st_size > 0:
            report_count += 1

# Reports explicitly directed outside projectwdir are also inventoried.
for directory in (reports, logs):
    if directory.is_dir():
        for path in sorted(directory.rglob("*")):
            if path.is_file() and not path.is_symlink() and path.name != "report_inventory.txt":
                item = str(path.relative_to(reports.parent))
                if item not in inventory:
                    inventory.append(item)

(reports / "report_inventory.txt").write_text(
    "\n".join(sorted(inventory)) + "\n", encoding="utf-8"
)
print(f"nonempty_rpt_count={report_count}")
if report_count == 0:
    raise SystemExit(4)
PY
}

run_one() {
    local run_name=$1
    local analysis=$2
    local top=$3
    local goal=$4
    local source_list=$5
    local run_dir="$RUN_ROOT/$run_name"
    local work_dir="$run_dir/work"
    local report_dir="$run_dir/reports"
    local log_dir="$run_dir/logs"
    local constraint_dir="$run_dir/constraints"
    local project="$SCRIPT_DIR/$analysis.prj"
    local resolved_list="$run_dir/resolved_sources.f"
    local rc
    local harvest_rc
    local outcome
    local sgdc_file=""
    local translated_sgdc=""

    mkdir -p "$work_dir" "$report_dir" "$log_dir"
    if ! resolve_filelist "$source_list" "$resolved_list" > "$log_dir/setup.log" 2>&1; then
        echo "65" > "$run_dir/tool_exit_code.txt"
        printf '%s\t%s\t%s\t%s\t65\tSETUP_FAILED\t%s\n' \
            "$run_name" "$analysis" "$top" "$goal" "$report_dir" >> "$SUMMARY"
        FAILURES=$((FAILURES + 1))
        echo "=== SETUP ISSUE $run_name: inspect $log_dir/setup.log ===" >&2
        return
    fi

    if [[ "$analysis" == "cdc" ]]; then
        mkdir -p "$constraint_dir"
        sgdc_file=$constraint_dir/pcs_1000base_x.input.sgdc
        translated_sgdc=$report_dir/pcs_1000base_x.sdc2sgdc.out
        if ! make_sgdc_wrapper "$sgdc_file" >> "$log_dir/setup.log" 2>&1; then
            echo "65" > "$run_dir/tool_exit_code.txt"
            printf '%s\t%s\t%s\t%s\t65\tSETUP_FAILED\t%s\n' \
                "$run_name" "$analysis" "$top" "$goal" "$report_dir" >> "$SUMMARY"
            FAILURES=$((FAILURES + 1))
            echo "=== SETUP ISSUE $run_name: inspect $log_dir/setup.log ===" >&2
            return
        fi
    fi

    {
        echo "tool=$TOOL_PATH"
        echo "spyglass_home=$SPYGLASS_HOME"
        echo "project=$project"
        echo "top=$top"
        echo "goal=$goal"
        echo "original_filelist=$source_list"
        echo "resolved_filelist=$resolved_list"
        echo "work_directory=$work_dir"
        echo "project_work_directory=$work_dir/spyglass"
        if [[ "$analysis" == "cdc" ]]; then
            echo "sgdc_input=$sgdc_file"
            echo "translated_sgdc=$translated_sgdc"
            echo "sdc_generate_cfp=no"
        fi
        printf 'command='
        printf '%q ' "$TOOL_PATH" -batch -project "$project" -goal "$goal"
        printf '\n'
    } > "$run_dir/command.txt"

    echo "=== START $run_name ($goal, top=$top) ==="
    (
        cd "$work_dir" || exit 2
        export TOP_MODULE="$top"
        export RTL_FILELIST="$resolved_list"
        export PROJECT_WORK_DIR="$work_dir/spyglass"
        if [[ "$analysis" == "cdc" ]]; then
            export CDC_GOAL="$goal"
            export SGDC_FILE="$sgdc_file"
            export TRANSLATED_SGDC="$translated_sgdc"
        fi
        "$TOOL_PATH" -batch -project "$project" -goal "$goal"
    ) > "$log_dir/console.log" 2>&1
    rc=$?
    echo "$rc" > "$run_dir/tool_exit_code.txt"

    harvest_outputs "$work_dir" "$report_dir" "$log_dir" > "$log_dir/harvest.log" 2>&1
    harvest_rc=$?

    outcome=COMPLETED_REVIEW_REQUIRED
    if [[ $rc -ne 0 ]]; then
        outcome=FLOW_EXECUTION_FAILED
    elif [[ $harvest_rc -ne 0 ]]; then
        echo "ERROR: $run_name produced no nonempty .rpt report." >&2
        outcome=MISSING_FINAL_REPORT
    elif [[ "$analysis" == "cdc" && ! -s "$translated_sgdc" ]]; then
        echo "ERROR: $run_name produced no translated SGDC constraints." >&2
        outcome=MISSING_FINAL_REPORT
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$run_name" "$analysis" "$top" "$goal" "$rc" "$outcome" "$report_dir" >> "$SUMMARY"

    if [[ "$outcome" == "COMPLETED_REVIEW_REQUIRED" ]]; then
        COMPLETED=$((COMPLETED + 1))
        echo "=== COMPLETED $run_name: review required; this is not a pass claim ==="
    else
        FAILURES=$((FAILURES + 1))
        echo "=== EXECUTION ISSUE $run_name: inspect $log_dir/console.log ===" >&2
    fi
}

if [[ "$MODE" == "all" || "$MODE" == "lint" ]]; then
    run_one lint_mac lint eth_mac_1000base_x lint/lint_rtl \
        "$SCRIPT_DIR/../synopsys/filelists/mac.f"
    run_one lint_ipv4 lint ipv4_router_1x3 lint/lint_rtl \
        "$SCRIPT_DIR/../synopsys/filelists/ipv4.f"
    run_one lint_pcs lint pcs_1000base_x lint/lint_rtl \
        "$SCRIPT_DIR/../synopsys/filelists/pcs.f"
fi

if [[ "$MODE" == "all" || "$MODE" == "cdc" ]]; then
    run_one cdc_pcs_setup cdc pcs_1000base_x cdc/cdc_setup_check \
        "$SCRIPT_DIR/../synopsys/filelists/pcs.f"
    run_one cdc_pcs_struct cdc pcs_1000base_x cdc/cdc_verify_struct \
        "$SCRIPT_DIR/../synopsys/filelists/pcs.f"
fi

{
    echo "finished_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "completed_runs=$COMPLETED"
    echo "execution_issues=$FAILURES"
} >> "$RUN_ROOT/run_metadata.txt"

echo
echo "Run directory: $RUN_ROOT"
echo "Summary: $SUMMARY"
if [[ $FAILURES -ne 0 ]]; then
    echo "RESULT: one or more flows did not execute completely; no design pass is implied." >&2
    echo "Package the preserved evidence with:" >&2
    echo "  bash scripts/spyglass/collect_results.sh \"$RUN_ROOT\"" >&2
    exit 2
fi

echo "RESULT: requested classic SpyGlass commands completed and reports exist."
echo "NEXT: review every setup message and violation; tool completion is not sign-off."
echo "Package results with:"
echo "  bash scripts/spyglass/collect_results.sh \"$RUN_ROOT\""
exit 0
