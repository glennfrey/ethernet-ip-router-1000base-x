# Classic SpyGlass Lint and CDC flow

This directory targets **classic SpyGlass**, using `.prj` project files and
`spyglass -batch -project ... -goal ...`. It is separate from the VC Static
`vc_static_shell` flow in `scripts/synopsys/`; their commands are not
interchangeable.

No waivers, disabled rules, proprietary libraries, license details, or generated
commercial results are included.

## Analysis scope

| Run | Classic goal | Elaborated top | Sources |
|---|---|---|---|
| `lint_mac` | `lint/lint_rtl` | `eth_mac_1000base_x` | `scripts/synopsys/filelists/mac.f` |
| `lint_ipv4` | `lint/lint_rtl` | `ipv4_router_1x3` | `scripts/synopsys/filelists/ipv4.f` |
| `lint_pcs` | `lint/lint_rtl` | `pcs_1000base_x` | `scripts/synopsys/filelists/pcs.f` |
| `cdc_pcs_setup` | `cdc/cdc_setup_check` | `pcs_1000base_x` | PCS sources plus clock constraints |
| `cdc_pcs_struct` | `cdc/cdc_verify_struct` | `pcs_1000base_x` | PCS sources plus clock constraints |

The two CDC goals are separate classic-SpyGlass runs. They are not the VC Static
`check_cdc -type setup/integ/sync/struct` sequence and do not imply functional
CDC verification, RDC analysis, or reset-synchronization sign-off.

The integration top `eth_ip_router_1000base_x` is intentionally excluded because
it instantiates nonsynthesizable, real-valued behavioral PHY/PMA/channel models.
These files are outside the commercial RTL analysis scope:

- `rtl/phy/phy_1000base_x_behavioral.v`
- `rtl/phy/pma_components_behavioral.v`
- `rtl/phy/router_pma_behavioral.v`

## Prerequisites and preflight

The default executable is the classic installation discovered on the course
server:

```text
/home/server2/synopsys/tools/spyglass/W-2024.09-SP2-2/SPYGLASS_HOME/bin/spyglass
```

Override it when necessary:

```sh
SPYGLASS=/absolute/path/to/SPYGLASS_HOME/bin/spyglass \
    bash scripts/spyglass/run_classic_spyglass.sh preflight
```

`SPYGLASS_HOME` is derived from the executable when not already set. The runner
uses it to select `GuideWare/latest/block/rtl_handoff`.

Always start with preflight:

```sh
bash scripts/spyglass/run_classic_spyglass.sh preflight
```

This preserves the output and exit status of:

```sh
spyglass -version
spyglass -help
```

Preflight has a 60-second timeout per command when the system provides
`timeout`; override it with `SPYGLASS_PREFLIGHT_TIMEOUT`. A preflight failure
stops analysis and is not an empty or clean result. Successful version/help
commands still do not prove that the lint and CDC feature licenses are
available; the actual goal runs determine that.

Do not add license files, license-server credentials, environment dumps, tool
installations, or proprietary training material to the repository or a public
issue.

## Run

From the repository root:

```sh
# Three lint runs followed by two classic PCS CDC goals.
bash scripts/spyglass/run_classic_spyglass.sh all

# Or run only one application.
bash scripts/spyglass/run_classic_spyglass.sh lint
bash scripts/spyglass/run_classic_spyglass.sh cdc
```

Each invocation creates a new directory under `build/spyglass_classic/`. To
choose a new, nonexistent output directory explicitly:

```sh
SPYGLASS_RUN_ROOT="$PWD/build/spyglass_classic/my_first_run" \
    bash scripts/spyglass/run_classic_spyglass.sh all
```

The runner continues to later scopes after a goal failure, records every exit
code, and never overwrites an existing run directory.

## PCS CDC constraints

The flow reuses `scripts/synopsys/constraints/pcs_1000base_x.sdc` through a
run-local SGDC `sdc_data` wrapper. The SDC defines:

- `gmii_clk`: 8.000 ns nominal period (125 MHz).
- `pma_rx_bit_clk`: 0.800 ns nominal period (1.25 GHz).
- An asynchronous relationship between those two clocks.

These are block-level analysis constraints, not FPGA timing-closure or hardware
interoperability evidence.

The project enables SDC-to-SGDC translation and preserves the translated output
as `pcs_1000base_x.sdc2sgdc.out`. It sets `sdc_domain_mode` to `sta_scg` so the
clock-group declarations define the asynchronous domains. It deliberately sets
`sdc_generate_cfp` to `no`: asynchronous clock groups must not silently become
CDC false-path exceptions that hide structural crossings.

No reset declaration is guessed. First inspect `cdc/cdc_setup_check`, its clock
and reset findings, the translated SGDC, and the installed release's own SGDC
help/documentation. Add explicit reset intent only after its syntax and meaning
are confirmed. The parent system remains responsible for synchronous reset
deassertion in each domain.

Do not add a false path, waiver, or rule disable merely to make a finding
disappear. Any later exception requires a specific technical justification and
must remain visible in the review.

## Outputs and interpretation

A run has this general structure:

```text
build/spyglass_classic/<run_id>/
├── run_metadata.txt
├── source_state.txt
├── preflight_status.txt
├── preflight/
│   ├── version.log
│   ├── help.log
│   └── command and exit-code records
├── run_summary.tsv
├── lint_mac/
│   ├── command.txt
│   ├── tool_exit_code.txt
│   ├── resolved_sources.f
│   ├── logs/
│   │   ├── console.log
│   │   └── tool_generated/
│   ├── reports/
│   │   ├── report_inventory.txt
│   │   └── tool_generated/       # harvested .rpt and related text reports
│   └── work/                     # excluded from the review archive
├── lint_ipv4/
├── lint_pcs/
├── cdc_pcs_setup/
│   ├── constraints/              # generated SGDC input wrapper
│   └── reports/
│       └── pcs_1000base_x.sdc2sgdc.out
└── cdc_pcs_struct/
```

SpyGlass chooses its own internal report directory names, so the runner
harvests report files recursively rather than claiming a fixed installation-
specific path. A nonempty `.rpt` file is required for each completed goal; CDC
runs also require the translated SGDC output.

Run outcomes are:

- `COMPLETED_REVIEW_REQUIRED`: the command completed and required evidence
  exists. Violations and setup problems may still be present.
- `FLOW_EXECUTION_FAILED`: the executable returned nonzero. This may be a
  license, command, analysis, or tool failure; it is not a clean result.
- `MISSING_FINAL_REPORT`: the executable returned zero but required report or
  translated-constraint evidence is absent.
- `SETUP_FAILED`: a source or constraint input could not be prepared.

The runner's zero exit status means only that all requested goals completed
with the expected evidence. It is not a lint-clean, CDC-clean, RDC-clean,
protocol-compliance, or silicon-sign-off claim.

## Package results for review

After a run, pass its printed directory or let the collector select the latest
run:

```sh
bash scripts/spyglass/collect_results.sh
# Or:
bash scripts/spyglass/collect_results.sh build/spyglass_classic/<run_id>
```

The collector writes `<run_id>_results.tar.gz` beside the run directories. It
includes only run metadata, source-state metadata, preflight records, console
and tool logs, reports, generated constraint wrappers/translations, exit codes,
command metadata, and a SHA-256 manifest. It excludes `work/`, tool databases,
RTL snapshots, and environment-variable dumps.

Review local paths or site-specific details before public disclosure. Upload
the archive privately for diagnosis, including a failed first run: syntax and
license errors are needed to adapt the flow to the installed release. Do not
edit RTL or add waivers before reviewing those findings.
