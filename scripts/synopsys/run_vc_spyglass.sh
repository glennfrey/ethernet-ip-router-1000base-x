#!/usr/bin/env bash
# Run all requested VC SpyGlass analyses without interpreting violations as
# process failures or a zero tool exit code as design sign-off.
set -u -o pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
MODE=${1:-all}
TOOL_SETTING=${VC_STATIC_SHELL:-vc_static_shell}

case "$MODE" in
    all|lint|cdc) ;;
    *)
        echo "Usage: bash scripts/synopsys/run_vc_spyglass.sh [all|lint|cdc]" >&2
        exit 64
        ;;
esac

if [[ "$TOOL_SETTING" == */* ]]; then
    if [[ ! -x "$TOOL_SETTING" ]]; then
        echo "ERROR: VC_STATIC_SHELL is not executable: $TOOL_SETTING" >&2
        exit 127
    fi
    TOOL_PATH=$TOOL_SETTING
else
    TOOL_PATH=$(command -v "$TOOL_SETTING" 2>/dev/null || true)
    if [[ -z "$TOOL_PATH" ]]; then
        echo "ERROR: vc_static_shell was not found on PATH." >&2
        echo "Load the licensed Synopsys environment or set VC_STATIC_SHELL to its full path." >&2
        exit 127
    fi
fi

if [[ -n "${VC_SG_RUN_ROOT:-}" ]]; then
    RUN_ROOT=$VC_SG_RUN_ROOT
else
    RUN_ID=$(date -u +%Y%m%dT%H%M%SZ)_$$
    RUN_ROOT=$REPO_ROOT/build/vc_spyglass/$RUN_ID
fi

if [[ -e "$RUN_ROOT" ]]; then
    echo "ERROR: run directory already exists; refusing to overwrite it: $RUN_ROOT" >&2
    exit 73
fi
mkdir -p "$RUN_ROOT" || exit 73
RUN_ROOT=$(CDPATH= cd -- "$RUN_ROOT" && pwd)

{
    echo "mode=$MODE"
    echo "repository=$REPO_ROOT"
    echo "tool=$TOOL_PATH"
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
    fi
} > "$RUN_ROOT/source_state.txt"

SUMMARY=$RUN_ROOT/run_summary.tsv
printf 'run\tanalysis\ttop\texit_code\toutcome\treport_directory\n' > "$SUMMARY"
FAILURES=0
COMPLETED=0

run_one() {
    local run_name=$1
    local analysis=$2
    local top=$3
    local filelist=$4
    local constraints=$5
    local expected_reports=$6
    local run_dir="$RUN_ROOT/$run_name"
    local work_dir="$run_dir/work"
    local report_dir="$run_dir/reports"
    local log_dir="$run_dir/logs"
    local script="$SCRIPT_DIR/$analysis.tcl"
    local rc
    local outcome
    local report

    mkdir -p "$work_dir" "$report_dir" "$log_dir"
    {
        echo "tool=$TOOL_PATH"
        echo "script=$script"
        echo "top=$top"
        echo "filelist=$filelist"
        echo "constraints=$constraints"
        echo "work_directory=$work_dir"
    } > "$run_dir/command.txt"

    echo "=== START $run_name ($analysis, top=$top) ==="
    (
        cd "$work_dir" || exit 2
        export REPO_ROOT
        export TOP_MODULE="$top"
        export RTL_FILELIST="$filelist"
        export WORK_DIR="$work_dir"
        export OUTPUT_DIR="$report_dir"
        if [[ -n "$constraints" ]]; then
            export CONSTRAINT_FILE="$constraints"
        fi
        "$TOOL_PATH" -f "$script" -batch \
            -output_log_file "$log_dir/vc_static.log"
    ) > "$log_dir/console.log" 2>&1
    rc=$?
    echo "$rc" > "$run_dir/tool_exit_code.txt"

    outcome=COMPLETED_REVIEW_REQUIRED
    if [[ $rc -ne 0 ]]; then
        outcome=FLOW_EXECUTION_FAILED
    else
        for report in $expected_reports; do
            if [[ ! -s "$report_dir/$report" ]]; then
                echo "ERROR: $run_name did not produce $report" >&2
                outcome=MISSING_FINAL_REPORT
            fi
        done
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$run_name" "$analysis" "$top" "$rc" "$outcome" "$report_dir" >> "$SUMMARY"

    if [[ "$outcome" == "COMPLETED_REVIEW_REQUIRED" ]]; then
        COMPLETED=$((COMPLETED + 1))
        echo "=== COMPLETED $run_name: review required; this is not a pass claim ==="
    else
        FAILURES=$((FAILURES + 1))
        echo "=== EXECUTION ISSUE $run_name: inspect $log_dir/console.log ==="
    fi
}

if [[ "$MODE" == "all" || "$MODE" == "lint" ]]; then
    run_one lint_mac lint eth_mac_1000base_x \
        "$SCRIPT_DIR/filelists/mac.f" "" \
        "lint_summary.rpt lint_all_violations.rpt"
    run_one lint_ipv4 lint ipv4_router_1x3 \
        "$SCRIPT_DIR/filelists/ipv4.f" "" \
        "lint_summary.rpt lint_all_violations.rpt"
    run_one lint_pcs lint pcs_1000base_x \
        "$SCRIPT_DIR/filelists/pcs.f" "" \
        "lint_summary.rpt lint_all_violations.rpt"
fi

if [[ "$MODE" == "all" || "$MODE" == "cdc" ]]; then
    run_one cdc_pcs cdc pcs_1000base_x \
        "$SCRIPT_DIR/filelists/pcs.f" \
        "$SCRIPT_DIR/constraints/pcs_1000base_x.sdc" \
        "cdc_after_01_setup.rpt cdc_after_02_integ.rpt cdc_after_03_sync.rpt cdc_after_04_struct.rpt cdc_summary.rpt cdc_all_violations.rpt"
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
    echo "RESULT: one or more flows did not execute completely; no design pass is implied."
    echo "Package the preserved evidence with:"
    echo "  bash scripts/synopsys/collect_results.sh \"$RUN_ROOT\""
    exit 2
fi

echo "RESULT: requested analysis commands completed and reports exist."
echo "NEXT: review all violations and setup findings; tool completion is not sign-off."
echo "Package results with:"
echo "  bash scripts/synopsys/collect_results.sh \"$RUN_ROOT\""
exit 0
