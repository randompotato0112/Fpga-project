# INT8 systolic neural network accelerator

[![Accelerator](https://github.com/randompotato0112/Fpga-project/actions/workflows/ci.yml/badge.svg)](https://github.com/randompotato0112/Fpga-project/actions/workflows/ci.yml)

An output-stationary SystemVerilog accelerator for Lattice ECP5. The pipelined 8×8 design completes **one tile every 23 clocks** over a continuous 64-bit stream. A 784 → 64 → 10 MLP reached **97.55% accuracy on all 10,000 MNIST test images** in Verilator. All 100,000 logits matched Python INT8.

[Full accuracy report](reports/mnist.md) · [Engineering log](PROGRESS.md) · [Serialized release measurements](reports/upgrade.log)

## Try the accelerator offline

Run these commands from the project root with GNU Make, Verilator 5, G++, Python 3 and NumPy. The [demo](demo/README.md) includes a frozen model and ten examples. No board, retraining or dataset download is needed.

```sh
make digit DIGIT=7
make draw              # desktop with GTK 4, PyGObject and pycairo
make demo-test         # includes offscreen rendering via pycairo
```

![Single-image RTL simulation showing the prediction and all ten logits](demo/preview.png)

Draw a digit or load an example with the number keys. Each inference runs the same single-row RTL used by the board and checks every logit against Python. The drawing pad shows signed scores and simulated cycles. Use the terminal command on a headless machine.

## Data path

```mermaid
flowchart LR
    S["AXI-Stream input<br/>8 / 32 / 64 bits"] --> D["Lane masks<br/>and frame control"]
    D -->|Full frame only| W["Resident weights"]
    D --> A[Activations]
    W -->|Skew columns| G["N × N processing elements<br/>signed INT8 × INT8, INT32 sums"]
    A -->|Skew rows| G
    G --> M[Row-major lane selection]
    M --> Q["Bias → shift → ReLU → clip"]
    Q --> O[Packed INT8 output]
    M -->|RAW mode| R["INT32 partial sums<br/>for multi-tile layers"]
```

By default the controller serializes loading, computation and draining. At tick t, PE (i,j) accumulates the product at inner index t−i−j. Invalid indices inject zeros. The final product arrives at tick 3N−3.

### Tile latency and utilization

Unstalled clocks count from first input handshake through final output handshake, inclusive. Each 8×8 tile performs 512 useful MACs. Utilization is useful MACs divided by 64 PEs times elapsed clocks. Speedup assumes the same clock frequency.

| Width | Reuse | Weights | Inputs | Compute | Outputs | Total | PE utilization | Speedup |
|---:|:---:|---:|---:|---:|---:|---:|---:|---:|
| 8 | No | 64 | 64 | 22 | 64 | 214 | 3.74% | 1.00× |
| 8 | Yes | 0 | 64 | 22 | 64 | 150 | 5.33% | 1.43× |
| 32 | No | 16 | 16 | 22 | 16 | 70 | 11.43% | 3.06× |
| 32 | Yes | 0 | 16 | 22 | 16 | 54 | 14.81% | 3.96× |
| 64 | No | 8 | 8 | 22 | 8 | 46 | 17.39% | 4.65× |
| 64 | Yes | 0 | 8 | 22 | 8 | 38 | 21.05% | 5.63× |

For 4×4 the corresponding full/reuse totals are 58/42, 22/18 and 16/14. The default STREAM_WIDTH is 8 for N=4 and 64 for N=8. Use `make wide` to verify all six configurations.

### Overlapping consecutive tiles

Set `OVERLAP=1` to accept a new tile while computing the previous one and draining an older result. A staging bank retains the most recently loaded weights. Launch copies operands and configuration to the array bank. A result bank holds sums and configuration until the last output transfer. Stalling the sink eventually fills all three banks and lowers input ready. Reset discards all three tiles.

| 8×8 with 64-bit streams | First full tile | Clocks between full tiles | Clocks between reused tiles |
|---|---:|---:|---:|
| Default | 46 | 46 | 38 |
| Overlap | 48 | 23 | 23 |

With no stalls the 23-clock interval includes 22 compute clocks and one bank handoff. Steady-state utilization reaches 34.78%. For T consecutive full frames the total is 48 + 23 × (T−1). The serialized option saves registers and two clocks on isolated tiles.

Run `make pipeline` to check 12 combinations of N, width and RAW mode with a scalar scoreboard, including stalls and reset with all banks occupied. Run `make pipeline-synth` for resource counts or `bash scripts/pnr_ecp5.sh pipeline` for an out-of-context route.

### Interface contract

- Assert active-high synchronous `rst` across a rising edge. Transfer on rising edges with TVALID and TREADY high. Hold payload, qualifiers and TLAST stable during a stall.
- A full frame contains row-major W[k,j], then A[i,k]. Pack the first byte into bits 7:0. Each matrix occupies N²/(STREAM_WIDTH/8) beats. Assert TLAST only on the last activation beat.
- The first transfer samples `reuse_weights`, `cfg_bias` (32 bits per column), `cfg_shift` and `cfg_relu`. With reuse asserted, send activations alone. Load a full frame after reset before requesting reuse.
- Fixed-size tiles use positional masks. A cleared TKEEP or TSTRB substitutes zero in that lane without compacting subsequent bytes. Normal output beats have both masks high and TLAST on the final beat.
- Early or missing TLAST and cold reuse set sticky `frame_error`. Cold reuse substitutes zero weights. Counting continues at fixed length. Discard the result and reset to clear the error and abandon partial state.
- Add bias with signed 32-bit wrap, shift right arithmetically by 0–31, then clamp to [−128,127] or [0,127] with ReLU. Right shifts round negative values toward negative infinity. Accumulators cannot overflow on a single supported INT8 tile. Saturation occurs at INT8 conversion.
- Internal `RAW=1` bypasses postprocessing and emits one 32-bit sum per input lane. The private link uses one validity bit per sum. This preserves precision across inner blocks.

## Regression and development

From the project root, use GNU Make, Python 3 with NumPy, GCC/G++, Icarus Verilog with vvp, Verilator 5 and Yosys with ABC. The [workflow](.github/workflows/ci.yml) runs on pushes and pull requests.

```sh
make lint SIM=verilator N=8
make check SIM=iverilog
make stress SIM=verilator
make sim SIM=iverilog N=8 SEED=12345
make formal
make bench synth N=8
```

- The byte-stream compatibility bench compares 64 tiles per size and seed, including stalls, input gaps and boundary vectors. Two simulators × two sizes × three seeds give 30,720 output byte checks. The seeds change handshake timing. The separate Icarus edge and wide benches run under either stress target.
- `make edges` covers malformed TLAST, sticky errors, resets, control changes and 128 arithmetic configurations per size. `make wide` checks masks, packing, changing operands, cold reuse and stalls over 32 tiles per configuration.
- Four 20-step Yosys SAT checks on 2×2 cover handshake invariants and symbolic masked rows through identity weights and reuse, including FIFO ordering under overlapping traffic. The overlap checks split arbitrary sink stalls with symbolic data from independent source and sink stalls with fixed data. The proofs are bounded and do not establish general arithmetic correctness.
- `build/<N>/` contains local traces, logs and synthesis output. The checked-in size-specific reports and VCDs in `reports/` document the original byte-stream baseline. `make clean` removes all local build outputs, including trained models.

## MNIST inference

```mermaid
flowchart LR
    RX[UART RX] --> P[Image buffer]
    P --> T[8×8 tile controller]
    ROM[Weight ROM] --> T
    T --> G[Raw systolic core]
    G --> S[INT32 partial sums]
    S --> Q[Layer requantization]
    Q -->|Hidden activations| T
    Q --> L[10 logits]
    L --> TX[UART TX]
    C[Cycle counter] --> TX
```

```sh
make mnist       # downloads MNIST, trains, exports ROMs and runs Verilator
make inference   # rerun using build/mnist/model.npz
make mnist-full  # test all 10,000 images and generate build/mnist/full-results.md
make uart        # simulate two serial requests after inference
```

The NumPy MLP uses 60,000 training images, eight epochs, seed 417 and momentum SGD. Quantize normalized pixels and weights with scale 128, round to nearest even and clip to INT8. Bias multipliers are 16,384 and 2,048. Shift by 10 with ReLU for the hidden layer and by 9 for signed logits. Hidden and output values have four and two fractional bits respectively.

The [verified full test](reports/mnist.md) uses 125 groups of 80 images. All three models got 9,755 predictions right. Float32 and RTL made different predictions on 33 images. The Verilator run checked 100,000 logits and took **23,006,250 clocks**, excluding image staging. Useful PE utilization was 34.512%, or 34.773% counting the padded columns.

The controller sends a weight block once for each group, then reuses it across eight-image batches. A separate output counter retires tiles in order. A layer barrier prevents the second layer from reading incomplete hidden activations. The first layer needs 98 inner blocks per output block. The second needs eight and pads ten outputs to sixteen. Both layers combine partial sums before applying bias and shift.

| Configuration | Serialized clocks | Overlapped clocks | Reduction |
|---|---:|---:|---:|
| 104-image regression | 401,600 | 239,250 | 40.43% |
| One UART image, compute only | 36,800 | 18,450 | 49.86% |

Each group of B eight-image batches takes 800 × B × 23 + 50 clocks. The 50 extra clocks fill and drain the pipeline twice, once per layer. The UART configuration uses only the first row. Both the quick and full runs generate Markdown reports in `build/mnist/`. The full report also goes to the GitHub Actions job summary when a runner is available.

## Current synthesis footprint

Yosys 0.66 mapped the following designs for ECP5. Numbers count mapped primitives before placement. The 8×8 pipeline uses 3,597 more flip-flops to overlap tiles and keeps the multiplier count unchanged.

| Top level | LUT4 | Flip-flops | MULT18X18D | DP16KD |
|---|---:|---:|---:|---:|
| 4×4 default | 1,686 | 1,112 | 16 | 0 |
| 8×8 default | 7,444 | 4,247 | 64 | 0 |
| 8×8 overlap | 7,323 | 7,844 | 64 | 0 |
| Single-image UART top with idle recovery | 5,206 | 7,981 | 64 | 27 |

Use `make synth N=4`, `make synth N=8`, `make pipeline-synth` and `make board-synth` to regenerate the counts. The board requires trained ROMs. Clock frequency for this revision still needs a fresh route.

## Post-route timing for the serialized release

These measurements describe commit `61afd27`, before overlapping the layers’ tile streams. Re-run the following with nextpnr-ecp5, its device database and ecppack installed. The reference run used OSS CAD Suite 2026-12-13, LFE5U-85F, CABGA381, speed grade 6, seed 417 and a 25 MHz constraint.

```sh
bash scripts/pnr_ecp5.sh core
bash scripts/pnr_ecp5.sh pipeline
bash scripts/pnr_ecp5.sh board    # after make mnist
```

| Routed design | Fmax | LUT4 | FF | DSP | EBR | Clock-to-Q + logic + routing |
|---|---:|---:|---:|---:|---:|---|
| 8×8 core, out of context | 58.035 MHz | 9,984 | 4,245 | 64 | 0 | 0.525 + 7.204 + 9.502 ns |
| ULX3S UART and MLP | 54.681 MHz | 8,600 | 4,865 | 64 | 27 | 0.525 + 7.062 + 10.701 ns |

The board uses a specialized single-image engine and runs at 25 MHz. Fmax values are post-route timing estimates. See `build/*.json.report` for individual paths. Physical board operation remains unverified.

The hosted C benchmark measured 345.747 ns per 8×8 tile, best of five hot-cache runs. Matching that time requires 133.045 MHz for 46 clocks or 109.907 MHz for 38 clocks. At the core's estimated Fmax these take 792.626 ns and 654.778 ns. The CPU was faster in this comparison. Neither estimate includes host transfers.

## ULX3S demo

Install pyserial in the Python environment used for the host. Use the [v2.x or v3.0 pin mapping](scripts/ulx3s.lpf) on an 85F board. Build locally as above, or extract a matching `ulx3s-demo` CI artifact from the same firmware revision into `build/` so `board.bit` and `mnist/model.npz` come from the same run. Use a ULX3S programmer such as openFPGALoader.

```sh
openFPGALoader -b ulx3s build/board.bit
python3 python/fpga_host.py /dev/ttyUSB0 --index 0 --count 10
```

Select the USB serial port for your board. Send one 784-byte quantized image at 921,600 baud, 8N1. Wait for ten signed logit bytes and a little-endian 32-bit clock count before sending another image. LED0 indicates busy, LED1 flags errors and LED2 indicates completion. After an interrupted request leave the line idle for at least 100 ms and resend the whole image. A bad stop bit causes the receiver to discard trailing bytes until the idle gap. The receive error clears after a complete request. FIRE1 resets the whole engine.

The host checks each reply against the corresponding INT8 inference and rejects incompatible cycle counts. The optional `--count` argument sends consecutive test images one at a time and summarizes the median and 95th percentile round-trip times. The transport remains a fixed-length byte stream without a checksum. Use `make host-test` for the port-double tests, `make uart` for simulated serial faults and `make board-synth` for a synthesis-only check after training.

The UART simulation verified two requests at **18,450 clocks per image**, or 0.738 ms at 25 MHz excluding serial transfers. The host verifies every logit before printing the measured round-trip time, prediction, label and cycle count.
