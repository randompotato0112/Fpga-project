#!/usr/bin/env bash
set -euo pipefail
target=${1:-board}
mkdir -p build
case "$target" in
    pipeline)
        make pipeline-synth
        opts=(--out-of-context --json build/pipeline/ecp5.json --write build/pipeline-routed.json)
        ;;
    core)
        make bench synth N=8
        opts=(--out-of-context --json build/8/ecp5.json --write build/core-routed.json)
        ;;
    board)
        test -s build/mnist/weights.hex || { echo 'Run make mnist first'; exit 1; }
        yosys -ql build/board.log -p 'read_verilog -sv rtl/*.sv; synth_ecp5 -top fpga_uart_top -json build/board.json; check -assert'
        opts=(--json build/board.json --lpf scripts/ulx3s.lpf --textcfg build/board.config)
        ;;
    *) echo 'Expected core, pipeline or board'; exit 1 ;;
esac
nextpnr-ecp5 --85k --package CABGA381 --speed 6 --seed 417 --freq 25 \
    "${opts[@]}" --report build/"$target".json.report 2>&1 | tee build/"$target".timing.log
python3 scripts/timing.py "$target"
if [[ "$target" == board ]]; then
    ecppack --compress build/board.config build/board.bit
fi
