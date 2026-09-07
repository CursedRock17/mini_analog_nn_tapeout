# Run after each functional or RTL change. Requires Python 3, Verilator,
# Icarus Verilog, make, and test/requirements.txt for the pin-level cocotb tests.
.PHONY: check lint test-model test-blocks test-top synth-check
check: lint test-model test-blocks test-top

lint:
	verilator --lint-only -Wall --top-module input_processor src/input_processor.v
	verilator --lint-only -Wall --top-module relu src/relu.v
	verilator --lint-only -Wall --top-module relu -GDATA_WIDTH=1 src/relu.v
	verilator --lint-only -Wall --top-module relu -GDATA_WIDTH=4 src/relu.v
	verilator --lint-only -Wall --top-module relu -GDATA_WIDTH=8 src/relu.v
	verilator --lint-only -Wall --top-module relu -GDATA_WIDTH=17 src/relu.v
	verilator --lint-only -Wall --top-module nn_engine src/nn_engine.v src/mac.v src/relu.v
	verilator --lint-only -Wall --top-module nn_engine -GACC_WIDTH=17 src/nn_engine.v src/mac.v src/relu.v
	verilator --lint-only -Wall --top-module nn_engine -GACC_WIDTH=8 src/nn_engine.v src/mac.v src/relu.v
	verilator --lint-only -Wall --top-module mac src/mac.v
	verilator --lint-only -Wall --top-module mac -GACC_WIDTH=17 src/mac.v
	verilator --lint-only -Wall --top-module mac -GACC_WIDTH=8 src/mac.v
	verilator --lint-only -Wall --top-module mac -GDATA_WIDTH=2 -GACC_WIDTH=8 src/mac.v
	verilator --lint-only -Wall --top-module mac -GDATA_WIDTH=8 -GACC_WIDTH=24 src/mac.v
	# Tiny Tapeout's template file name differs from its required module name.
	verilator --lint-only -Wall -Wno-DECLFILENAME --top-module tt_um_mini_nn src/project.v src/input_processor.v src/nn_engine.v src/mac.v src/relu.v

test-model:
	python3 -m unittest discover -s test -p test_reference_model.py -v
	python3 -m unittest discover -s test -p test_input_protocol.py -v

test-blocks:
	mkdir -p test/sim_build/input
	iverilog -g2012 -Wall -s tb_input_processor -o test/sim_build/input/test test/tb_input_processor.v src/input_processor.v
	vvp test/sim_build/input/test
	python3 -m unittest discover -s test -p test_relu_rtl.py -v
	$(MAKE) -f test/Makefile.mac
	python3 -m unittest discover -s test -p test_mac_rtl.py -v
	python3 -m unittest discover -s test -p test_engine_rtl.py -v

# Pin-level image and protocol integration; requires test/requirements.txt.
test-top:
	$(MAKE) -C test

# Optional portable sanity check, not SKY130 mapping or area/timing signoff.
# Example: make synth-check YOSYS=yowasp-yosys
YOSYS ?= yosys
synth-check:
	mkdir -p test/sim_build/synth
	$(YOSYS) -Q -T -q -l test/sim_build/synth/sanity.log -p 'read_verilog src/project.v src/input_processor.v src/nn_engine.v src/mac.v src/relu.v; hierarchy -check -top tt_um_mini_nn; synth -noabc -top tt_um_mini_nn; check -assert; stat; write_json test/sim_build/synth/netlist.json'
