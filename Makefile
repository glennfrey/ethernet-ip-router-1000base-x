PYTHON   ?= python3
VERILATOR ?= verilator
YOSYS     ?= yosys

BUILD := build
LINT_BUILD := $(BUILD)/lint
SYNTH_BUILD := $(BUILD)/synth

PCS_SOURCES := rtl/phy/pcs_8b10b_encoder.v \
               rtl/phy/pcs_8b10b_decoder.v \
               rtl/phy/router_async_fifo_fwft.v \
               rtl/phy/pcs_1000base_x.v
MAC_SOURCE  := rtl/mac/eth_mac_1000base_x.v
IPV4_SOURCE := rtl/ipv4/ipv4_router_1x3.v

LINT_FLAGS := --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-SYNCASYNCNET
SYNTH_FLOW := proc; opt; memory; opt; flatten; opt; techmap; opt; check -assert; stat

.PHONY: all ci test lint lint-mac lint-ipv4 lint-pcs \
        synth synth-mac synth-ipv4 synth-pcs clean

all: ci

ci: test lint synth

test:
	$(PYTHON) scripts/run_regression.py

lint: lint-mac lint-ipv4 lint-pcs

lint-mac: | $(LINT_BUILD)
	@$(VERILATOR) $(LINT_FLAGS) --top-module eth_mac_1000base_x \
		$(MAC_SOURCE) > $(LINT_BUILD)/mac.log 2>&1 || \
		{ cat $(LINT_BUILD)/mac.log; exit 1; }
	@echo "PASS: Verilator lint eth_mac_1000base_x"

lint-ipv4: | $(LINT_BUILD)
	@$(VERILATOR) $(LINT_FLAGS) --top-module ipv4_router_1x3 \
		$(IPV4_SOURCE) > $(LINT_BUILD)/ipv4.log 2>&1 || \
		{ cat $(LINT_BUILD)/ipv4.log; exit 1; }
	@echo "PASS: Verilator lint ipv4_router_1x3"

lint-pcs: | $(LINT_BUILD)
	@$(VERILATOR) $(LINT_FLAGS) --top-module pcs_1000base_x \
		$(PCS_SOURCES) > $(LINT_BUILD)/pcs.log 2>&1 || \
		{ cat $(LINT_BUILD)/pcs.log; exit 1; }
	@echo "PASS: Verilator lint pcs_1000base_x and asynchronous FIFO"

synth: synth-mac synth-ipv4 synth-pcs

synth-mac: | $(SYNTH_BUILD)
	@$(YOSYS) -l $(SYNTH_BUILD)/mac.log -p \
		'read_verilog -sv $(MAC_SOURCE); hierarchy -check -top eth_mac_1000base_x; $(SYNTH_FLOW)' \
		> /dev/null || { cat $(SYNTH_BUILD)/mac.log; exit 1; }
	@echo "PASS: generic synthesis eth_mac_1000base_x (build/synth/mac.log)"

synth-ipv4: | $(SYNTH_BUILD)
	@$(YOSYS) -l $(SYNTH_BUILD)/ipv4.log -p \
		'read_verilog -sv $(IPV4_SOURCE); hierarchy -check -top ipv4_router_1x3; $(SYNTH_FLOW)' \
		> /dev/null || { cat $(SYNTH_BUILD)/ipv4.log; exit 1; }
	@echo "PASS: generic synthesis ipv4_router_1x3 (build/synth/ipv4.log)"

synth-pcs: | $(SYNTH_BUILD)
	@$(YOSYS) -l $(SYNTH_BUILD)/pcs.log -p \
		'read_verilog -sv $(PCS_SOURCES); hierarchy -check -top pcs_1000base_x; $(SYNTH_FLOW)' \
		> /dev/null || { cat $(SYNTH_BUILD)/pcs.log; exit 1; }
	@echo "PASS: generic synthesis pcs_1000base_x (build/synth/pcs.log)"

$(LINT_BUILD):
	mkdir -p $@

$(SYNTH_BUILD):
	mkdir -p $@

clean:
	rm -rf $(BUILD)
