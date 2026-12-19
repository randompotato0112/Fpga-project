# Run in project root. Also support make -C scripts.
ifeq ($(notdir $(CURDIR)),scripts)
.DEFAULT_GOAL := sim
.PHONY: sim lint synth bench clean formal vectors check timing stress model
sim lint synth bench clean formal vectors check timing stress model:
	$(MAKE) -C .. $@
else
SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.DEFAULT_GOAL := sim
N ?= 4
SEED ?= 417
FREQ ?= 50
SIM ?= $(shell if command -v verilator >/dev/null; then echo verilator; elif command -v iverilog >/dev/null; then echo iverilog; else echo missing; fi)
RTL := rtl/pe.sv rtl/systolic_array.sv rtl/requantize.sv rtl/accelerator_top.sv
TB := tb/tb_accelerator.sv tb/sva_bind.sv
B := build/$(N)
ARGS := +DIR=vectors/$(N) +VCD=$(B)/$(SIM).vcd +SEED=$(SEED)
.PHONY: sim lint synth bench clean formal vectors check timing stress model
$(B):
	mkdir -p $@
vectors: | $(B)
	python3 python/train_and_quantize.py --n $(N)
lint: | $(B)
ifeq ($(SIM),verilator)
	verilator --lint-only -Wall --top-module accelerator_top -GN=$(N) $(RTL)
else
	iverilog -g2012 -Wall -tnull -s accelerator_top -Paccelerator_top.N=$(N) $(RTL)
endif
sim: vectors lint
ifeq ($(SIM),verilator)
	verilator --binary -j 4 -Wall --timing --trace --assert --top-module tb_accelerator -GN=$(N) --Mdir $(B)/obj $(RTL) $(TB)
	$(B)/obj/Vtb_accelerator $(ARGS) | tee $(B)/$(SIM)-$(SEED).log
else ifeq ($(SIM),iverilog)
	iverilog -g2012 -Wall -s tb_accelerator -Ptb_accelerator.N=$(N) -o $(B)/sim $(RTL) $(TB)
	vvp $(B)/sim $(ARGS) | tee $(B)/$(SIM)-$(SEED).log
else
	@echo "Install Verilator or Icarus Verilog"; exit 1
endif
stress: edges wide pipeline

	for size in 4 8; do for seed in 417 12345 57005; do $(MAKE) sim N=$$size SEED=$$seed; done; done
.PHONY: edges
edges:
	mkdir -p build
	for n in 4 8; do iverilog -g2012 -s edges -Pedges.N=$$n -o build/edges-$(SIM) $(RTL) tb/edges.sv; vvp build/edges-$(SIM); done
.PHONY: wide
wide:
	mkdir -p build
	for n in 4 8; do for w in 8 32 64; do iverilog -g2012 -s wide -Pwide.N=$$n -Pwide.W=$$w -o build/wide-$(SIM) $(RTL) tb/wide.sv; vvp build/wide-$(SIM); done; done
model:
	$(MAKE) vectors N=4
	$(MAKE) vectors N=8
	python3 python/check_schedule.py
formal: | $(B)
	sed "$$(yosys -Q -T -p 'help chformal' | grep -q -- -lower || echo '/chformal -lower/d')" formal/check.ys > build/check.ys
	yosys -ql build/formal.log build/check.ys
	grep SUCCESS build/formal.log
	sed "s/stream/packed/g;s/top packed/top packed_proof/" build/check.ys > build/packed.ys
	yosys -ql build/packed.log build/packed.ys
	grep SUCCESS build/packed.log
	sed "s/stream/overlap/g;s/top overlap/top overlap_proof/" build/check.ys > build/overlap.ys
	yosys -ql build/overlap.log build/overlap.ys
	grep SUCCESS build/overlap.log
	sed "/^prep/i chparam -set CONTROL 1 overlap_proof" build/overlap.ys > build/control.ys
	yosys -ql build/control.log build/control.ys
	grep SUCCESS build/control.log
synth: | $(B)
	[[ "$(N)" == 4 || "$(N)" == 8 ]]
	sed -e 's/-set N 4/-set N $(N)/' -e 's|build/|$(B)/|g' scripts/synth.ys > $(B)/synth.ys
	yosys -ql $(B)/synth.log $(B)/synth.ys
	cat $(B)/utilization.txt
timing:
	bash scripts/pnr_ecp5.sh core
bench: vectors
	gcc -std=gnu11 -O2 -Wall -Wextra -Werror -DN=$(N) scripts/benchmark_cpu.c -o $(B)/bench
	$(B)/bench | tee $(B)/bench.log
check: model stress formal host-test
	python3 scripts/structure.py
	for size in 4 8; do $(MAKE) bench synth N=$$size; done
clean:
	rm -rf build
endif

.PHONY: mnist inference
mnist:
	OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1 python3 python/mnist_quantize.py
	$(MAKE) inference
inference:
	python3 python/tile_inference.py --prepare
	verilator --binary -j 4 --timing --assert --top-module mnist_tb --Mdir build/mnist/obj $(RTL) rtl/mnist_engine.sv tb/mnist_tb.sv
	python3 python/tile_inference.py

.PHONY: uart
uart: inference
	verilator --binary -j 4 --timing --assert --top-module uart_tb --Mdir build/mnist/uart $(RTL) rtl/mnist_engine.sv rtl/fpga_uart_top.sv tb/uart_tb.sv
	build/mnist/uart/Vuart_tb

.PHONY: pipeline
pipeline:
	mkdir -p build
	for n in 4 8; do for w in 8 32 64; do for raw in 0 1; do \
		iverilog -g2012 -s pipeline -Ppipeline.N=$$n -Ppipeline.W=$$w -Ppipeline.RAW=$$raw \
			-o build/pipeline-$(SIM) $(RTL) tb/pipeline.sv; \
		vvp build/pipeline-$(SIM); \
	done; done; done

.PHONY: pipeline-lint pipeline-synth
pipeline-lint:
	verilator --lint-only -Wall --top-module accelerator_top -GN=8 "-GOVERLAP=1'b1" $(RTL)
pipeline-synth:
	mkdir -p build/pipeline
	sed -e 's/-set N 4/-set N 8 -set OVERLAP 1/' -e 's|build/|build/pipeline/|g' scripts/synth.ys > build/pipeline/synth.ys
	yosys -ql build/pipeline/synth.log build/pipeline/synth.ys
	cat build/pipeline/utilization.txt

.PHONY: mnist-full
mnist-full:
	python3 python/tile_inference.py --prepare --full
	verilator --binary -j 4 --timing --assert --top-module mnist_tb -GGROUPS=125 -GBATCHES=10 --Mdir build/mnist/full-obj $(RTL) rtl/mnist_engine.sv tb/mnist_tb.sv
	python3 python/tile_inference.py --full

DIGIT_SIM := build/digit/Vdigit_tb
DIGIT ?= 7
$(DIGIT_SIM): $(RTL) rtl/mnist_engine.sv tb/digit_tb.sv
	mkdir -p build/digit
	verilator --binary --timing --assert -j 4 --top-module digit_tb --Mdir build/digit $^

.PHONY: digit draw demo-test
digit: $(DIGIT_SIM)
	python3 python/digit_demo.py --sample $(DIGIT)
draw: $(DIGIT_SIM)
	python3 python/digit_demo.py --draw
demo-test: $(DIGIT_SIM)
	python3 python/test_demo.py

.PHONY: host-test board-synth
host-test:
	python3 python/test_host.py
board-synth:
	test -s build/mnist/weights.hex || { echo 'Run make mnist first'; exit 1; }
	yosys -ql build/board.log -p 'read_verilog -sv rtl/*.sv; synth_ecp5 -top fpga_uart_top -json build/board.json; check -assert'
