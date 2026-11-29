#!/usr/bin/env python3
"""Run the complete 1000BASE-X-oriented Ethernet/IP router simulation suite.

Usage: python3 scripts/run_regression.py
Requires Icarus Verilog. Optional nonstandard installation overrides:
IVERILOG, VVP, IVERILOG_B, VVP_M.
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
IVERILOG = os.environ.get("IVERILOG", "iverilog")
VVP = os.environ.get("VVP", "vvp")

CODEC = [
    "rtl/phy/pcs_8b10b_encoder.v",
    "rtl/phy/pcs_8b10b_decoder.v",
]
FIFO = ["rtl/phy/router_async_fifo_fwft.v"]
PCS = CODEC + FIFO + ["rtl/phy/pcs_1000base_x.v"]
PHY = CODEC + [
    "rtl/phy/router_async_fifo_fwft.v",
    "rtl/phy/pcs_1000base_x.v",
    "rtl/phy/pma_components_behavioral.v",
    "rtl/phy/router_pma_behavioral.v",
    "rtl/phy/phy_1000base_x_behavioral.v",
]
MAC = ["rtl/mac/eth_mac_1000base_x.v"]
IPV4 = ["rtl/ipv4/ipv4_router_1x3.v"]
TOP = ["rtl/eth_ip_router_1000base_x.v"]

TESTS = [
    ("codec_8b10b", "tb_pcs_8b10b", CODEC + ["tb/tb_pcs_8b10b.v"],
     "ALL 8B/10B TESTS PASSED"),
    ("async_fifo", "tb_async_fifo_fwft", FIFO + ["tb/tb_async_fifo_fwft.v"],
     "ALL ASYNC FIFO FWFT TESTS PASSED"),
    ("pcs_sync_hardening", "tb_pcs_sync_hardening",
     PCS + ["tb/tb_pcs_sync_hardening.v"],
     "ALL PCS SYNCHRONIZATION HARDENING TESTS PASSED"),
    ("pcs_1000base_x", "tb_pcs_1000base_x", PHY + ["tb/tb_pcs_1000base_x.v"],
     "ALL 1000BASE-X-ORIENTED PCS TESTS PASSED"),
    ("ethernet_mac", "tb_eth_mac_1000base_x", MAC + ["tb/tb_eth_mac_1000base_x.v"],
     "ALL ETHERNET MAC TESTS PASSED"),
    ("ipv4_router", "tb_ipv4_router_1x3", IPV4 + ["tb/tb_ipv4_router_1x3.v"],
     "ALL IPV4 1X3 ROUTER TESTS PASSED"),
    ("full_stack", "tb_eth_ip_router_full_stack",
     PHY + MAC + IPV4 + TOP + ["tb/tb_eth_ip_router_full_stack.v"],
     "ALL 1000BASE-X ETHERNET/IP FULL-STACK TESTS PASSED"),
]


def execute(command):
    return subprocess.run(
        command, cwd=str(ROOT), stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT, universal_newlines=True, timeout=180
    )


def main():
    BUILD.mkdir(exist_ok=True)
    for executable in (IVERILOG, VVP):
        found = Path(executable).is_file() if os.path.sep in executable else shutil.which(executable)
        if not found:
            print("ERROR: simulator executable not found: " + executable)
            return 2

    compile_prefix = [IVERILOG]
    run_prefix = [VVP]
    if os.environ.get("IVERILOG_B"):
        compile_prefix += ["-B", os.environ["IVERILOG_B"]]
    if os.environ.get("VVP_M"):
        run_prefix += ["-M", os.environ["VVP_M"]]

    for name, top, sources, pass_marker in TESTS:
        print("\n=== " + name + " ===", flush=True)
        image = BUILD / (name + ".vvp")
        command = compile_prefix + ["-g2012", "-Wall", "-s", top, "-o", str(image)] + sources
        result = execute(command)
        if result.stdout.strip():
            print(result.stdout, end="")
        if result.returncode != 0:
            print("FAIL: compilation of " + name)
            return 1

        result = execute(run_prefix + [str(image)])
        (BUILD / (name + ".log")).write_text(result.stdout)
        print(result.stdout, end="")
        if result.returncode != 0 or pass_marker not in result.stdout or "FAIL:" in result.stdout:
            print("FAIL: simulation checks for " + name)
            return 1

    print("\nALL " + str(len(TESTS)) + " ETHERNET/IP 1000BASE-X REGRESSION TESTS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
