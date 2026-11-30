# VC SpyGlass Lint and CDC flow

This directory adds a commercial static-analysis flow without replacing the
existing simulation, Verilator, or Yosys regressions. It does not contain
waivers, rule disables, proprietary libraries, or tool-generated results.

## Analysis scope

| Run | Application | Elaborated top | Sources |
|---|---|---|---|
| `lint_mac` | Lint | `eth_mac_1000base_x` | `filelists/mac.f` |
| `lint_ipv4` | Lint | `ipv4_router_1x3` | `filelists/ipv4.f` |
| `lint_pcs` | Lint | `pcs_1000base_x` | `filelists/pcs.f` |
| `cdc_pcs` | CDC | `pcs_1000base_x` | `filelists/pcs.f` plus PCS SDC |

The full `eth_ip_router_1000base_x` integration top is intentionally not used:
it instantiates nonsynthesizable, real-valued behavioral PHY/PMA/channel models.
The following files are outside this commercial RTL analysis scope:

- `rtl/phy/phy_1000base_x_behavioral.v`
- `rtl/phy/pma_components_behavioral.v`
- `rtl/phy/router_pma_behavioral.v`

## Prerequisites

Use the licensed Synopsys environment supplied with your installation or course.
The VC SpyGlass Lint and CDC features, their licenses, and the VCS front end used
by `analyze -vcs` must be available. From the repository root, confirm:

```sh
command -v vc_static_shell
```

If the executable is installed but not on `PATH`, set its full path when running:

```sh
VC_STATIC_SHELL=/absolute/path/to/vc_static_shell \
    bash scripts/synopsys/run_vc_spyglass.sh all
```

Do not add license files, license-server credentials, tool installations, or
proprietary training material to this repository or to a public issue.

## Run

From the repository root:

```sh
# Three lint runs followed by the complete PCS CDC sequence.
bash scripts/synopsys/run_vc_spyglass.sh all

# Or run only one application.
bash scripts/synopsys/run_vc_spyglass.sh lint
bash scripts/synopsys/run_vc_spyglass.sh cdc
```

Each invocation creates a new directory under `build/vc_spyglass/`. To choose a
new, nonexistent output directory explicitly:

```sh
VC_SG_RUN_ROOT="$PWD/build/vc_spyglass/my_first_run" \
    bash scripts/synopsys/run_vc_spyglass.sh all
```

The driver does not stop after the first failing scope. It records each exit
code and continues where possible. Existing run directories are never
overwritten.

## CDC constraints and intent

`constraints/pcs_1000base_x.sdc` defines two asynchronous clocks:

- `gmii_clk`: 8.000 ns nominal period (125 MHz).
- `pma_rx_bit_clk`: 0.800 ns nominal period (1.25 GHz).

These periods express block-level analysis intent; they are not FPGA timing
closure or hardware interoperability evidence.

The PCS contains Gray-coded FIFO pointer crossings with two-stage
synchronizers and a two-stage `link_up_rx` synchronizer. The FIFO read reset
uses synchronized `link_up_sync2`, not the unsynchronized recovered-domain
`link_up_rx`. Global, link-enable, CDR-lock, and reset controls still require
review by the tool; this is not a claim of reset-domain-crossing sign-off.

The initial SDC deliberately avoids guessing a release-specific reset command.
First inspect `check_cdc -type setup` and the reset findings. If your installed
release needs explicit reset declarations, check its own command help and place
the validated additions in a separate local Tcl file, then run with:

```sh
VC_SG_EXTRA_CONSTRAINTS="$PWD/local_pcs_reset_constraints.tcl" \
    bash scripts/synopsys/run_vc_spyglass.sh cdc
```

Do not use `set_false_path`, a disabled rule, or a waiver merely to make a setup
or CDC message disappear. Any eventual exception needs a specific technical
justification and should remain visible in the review.

## Outputs

A run has this structure:

```text
build/vc_spyglass/<run_id>/
├── run_metadata.txt
├── source_state.txt
├── run_summary.tsv
├── lint_mac/
│   ├── command.txt
│   ├── tool_exit_code.txt
│   ├── logs/
│   │   ├── console.log
│   │   └── vc_static.log
│   ├── reports/
│   │   ├── lint_summary.rpt
│   │   ├── lint_all_violations.rpt
│   │   └── flow_status.txt
│   └── work/                  # excluded from the review archive
├── lint_ipv4/
├── lint_pcs/
└── cdc_pcs/
    └── reports/
        ├── cdc_after_01_setup.rpt
        ├── cdc_after_02_integ.rpt
        ├── cdc_after_03_sync.rpt
        ├── cdc_after_04_struct.rpt
        ├── cdc_summary.rpt
        ├── cdc_all_violations.rpt
        └── flow_status.txt
```

The four staged CDC reports are cumulative snapshots after `setup`, `integ`,
`sync`, and `struct`; their filenames do not mean that a stage passed.

### How to interpret completion

- `COMPLETED_REVIEW_REQUIRED`: the commands completed and expected reports
  exist. Violations may still be present.
- `FLOW_EXECUTION_FAILED`: a Tcl/tool/license/analysis command failed. This is
  not an empty or clean result.
- `MISSING_FINAL_REPORT`: the executable returned zero, but one or more required
  reports were absent. Treat the flow as incomplete.

The runner's zero exit status means only that every requested flow completed
with its expected reports. It is not a lint-clean, CDC-clean, RDC-clean,
protocol-compliance, or silicon-sign-off claim.

## Package results for review

After a run, either pass its printed directory or let the collector select the
latest run:

```sh
bash scripts/synopsys/collect_results.sh
# Or:
bash scripts/synopsys/collect_results.sh build/vc_spyglass/<run_id>
```

The collector writes `<run_id>_results.tar.gz` beside the run directories. It
includes only run metadata, source-state metadata, console/tool logs, reports,
exit codes, command metadata, and a SHA-256 manifest. It excludes `work/`,
tool databases, RTL snapshots, and environment-variable dumps. Review local
paths or site-specific details before public disclosure; do not post the archive
publicly merely to debug it.

Upload the archive together with the installed VC SpyGlass version. If the
first run stops on command syntax, include that failed run too—the error is
needed to adapt the script to the installed release. Do not edit RTL or add
waivers before the findings are reviewed.

For interactive command-help checks in `vc_static_shell`, useful commands are:

```tcl
help analyze
help configure_lint_setup
help check_lint
help report_lint
help read_sdc
help check_cdc
help report_cdc
```

Exact reset declaration syntax and reporting options should be checked the same
way if the supplied defaults differ in your release.
