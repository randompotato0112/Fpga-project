# INT8 systolic neural accelerator

A signed, output-stationary matrix engine for Lattice ECP5. Each PE owns one output, forwards two operands and accumulates one product per active clock. A shared requantizer delivers one result per accepted output beat.

**Verified results** · 12 randomized RTL runs · 30,720 byte comparisons · zero mismatches · 20-step bounded interface proof on a 2×2 instance.

## Results

| Tile | MACs | Compute clocks | Total clocks¹ | LUT4 | TRELLIS_FF | MULT18X18D |
|---|---:|---:|---:|---:|---:|---:|
| 4×4 | 64 | 10 | 58 | 1,572 | 1,108 | 16 |
| 8×8 | 512 | 22 | 214 | 4,567 | 4,247 | 64 |

¹ First weight handshake through last output handshake, inclusive, with continuous valid and ready. The testbench checks this on tile zero. Resource counts are Yosys ECP5 mapped primitives. Dedicated carry cells and muxes are listed separately in [4×4](reports/4/utilization.txt) and [8×8](reports/8/utilization.txt) reports.

| Tile | CPU ns/tile | CPU core cycles/tile | CPU cycles ÷ RTL clocks | FPGA break-even MHz |
|---|---:|---:|---:|---:|
| 4×4 | 34.725 | 158.23 | 2.73× | 1,670 |
| 8×8 | 263.414 | 1,163.80 | 5.44× | 812 |

The cycle ratios compare different clock domains. **No wall-time speedup or Fmax has been established.** For a routed clock of F MHz, ideal latency is `1000 × clocks / F` ns. At an illustrative 50 MHz, the two tiles would take 1,160 ns and 4,280 ns. Input and output serialization costs 192 of the 214 clocks for 8×8. Wider streams and double-buffered tiles are the highest-priority throughput experiments.

CPU runs used an Intel Core Ultra 9 386H, GCC 16.2.1 with `-O2`, and the minimum elapsed time of five samples of 1,280,000 hot-cache layers each. The C implementation checks every byte before timing. Linux perf measures user-mode cycles for the same sample, scaled by enabled/running time. x86 TSC ticks are reported separately. The benchmark omits file I/O, DMA and training. Results vary with scheduling, core type and frequency.

## Reproduce

Use Python 3 with NumPy, GNU Make, GCC/G++, and Verilator 5 or Icarus Verilog with vvp. Install Yosys with ABC for mapping and formal checks. GTKWave and nextpnr-ecp5 with its ECP5 device database are optional. A free [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build/releases) environment can supply HDL tools. This run used NumPy 2.5.5, Verilator 5.054, Icarus 13.0 and Yosys 0.66.

```sh
# CachyOS / Arch packages, if missing
sudo pacman -S --needed verilator iverilog yosys gtkwave python-numpy gcc make
git clone https://github.com/randompotato0112/Fpga-project.git ~/fpga-nn-accelerator
cd ~/fpga-nn-accelerator
make lint
make sim                      # auto-selects Verilator, then Icarus
make sim SIM=iverilog N=8 SEED=12345
make stress SIM=iverilog
make stress SIM=verilator
make formal
make synth N=4
make synth N=8
make bench N=4
make bench N=8
# The 8×8 capture is gzip-compressed. Extract it with gzip -dk reports/8/seed57005.vcd.gz
gtkwave reports/4/seed57005.vcd
```

`make check` runs both model sizes, stress with the selected simulator, formal, benchmark and synthesis. `make clean` removes build products and preserves captured reports. The Verilator flow uses `--binary --timing --trace --assert` with a generated C++ main. Icarus provides the four-state X/Z checks. Fresh waveforms appear at `build/<N>/<simulator>.vcd` and each run replaces that simulator's previous trace.

For standalone 4×4 synthesis use `mkdir -p build && yosys -s scripts/synth.ys`. The Makefile selects N and separate build directories. With nextpnr-ecp5 installed, run `make timing N=4 FREQ=50` or change N to 8. The target selects an 85K CABGA756 speed-grade 6 device with unconstrained pins, fixed seed 417, and writes a routed timing report. Inspect the final clock result in `build/<N>/timing.log`. This is a virtual experiment without board pin assignments. nextpnr was unavailable for the captured run.

## Architecture

```text
 s_axis (8 bits) ---> [ load FSM ] ---> [ weights ] ---> column skew
                           |                                  |
                           +----> [ activations ]             v
                                        |             +---------------+
                                        +-> row skew >| N x N PE grid |
                                                      +-------+-------+
 cfg_bias / shift / ReLU --> [ config registers ]             | INT32 sums
                                       |                      v
                                       +-----------> [ row-major mux ]
                                                              |
 m_axis (8 bits) <---- [ saturate ] <---- [ ReLU ] <---- [ bias + >>> ]
```

- Single clock, active-high synchronous reset. Assert reset across a rising edge. A transfer occurs on a rising edge with both TVALID and TREADY high. Payload and TLAST must remain stable through a stall.
- One input frame contains N² weight bytes W[k,j] then N² activation bytes A[i,k], each row-major, two's complement. TLAST belongs on the final activation only. An early or missing accepted TLAST sets sticky `frame_error`. Counting continues at fixed length. Reset to clear the error and abandon a partial frame.
- The first accepted weight captures `cfg_bias[32*j +: 32]` for every column, `cfg_shift[4:0]` and `cfg_relu`. Output is one row-major frame of N² bytes with TLAST on its final byte. The design reloads weights each tile.
- IDLE accepts weight zero and clears all PEs. LOAD_WEIGHTS and LOAD_ACTS advance only on handshakes. STREAM_COMPUTE injects A[i,t−i] and W[t−j,j] with zero padding. At PE (i,j) both operands share k = t−i−j. The last product arrives at t = 3N−3. DRAIN_OUTPUT freezes the array and steps the mux only on handshakes.
- Each tile needs 2N² load clocks, 3N−2 compute clocks and N² drain clocks without stalls. Consecutive tiles cannot overlap.

### Numerical contract

`python/train_and_quantize.py` fits a synthetic dense layer by least squares. The fixed input and weight scales are 1/64 and 1/128, with zero points of zero. Offline conversion rounds to nearest even and clips to signed INT8. Bias is stored in accumulator units of 1/8192. For trained tiles shift 9 gives output units of 1/16.

```text
acc[i,j] = sum_k A[i,k] * W[k,j]
v = wrap_signed_32(acc[i,j] + bias[j]) >>> shift
out[i,j] = clamp(v, relu ? 0 : -128, 127)
```

Right shift rounds negative values toward negative infinity. There is no added rounding offset. Each hex file contains one value per line, in frame order. Bias words are 32 bits. Config bit 5 enables ReLU and bits 4 through 0 encode shift. The first eight tiles use the fitted layer, eight exercise boundaries and 48 use random operands. Directed cases include −128 × −128, signed clipping, odd negative shifts, and shift 31.

## Verification evidence

The Python generator checks the vectorized model against scalar integer arithmetic and reads back the exported hex. `make model` also checks a register-by-register schedule. Each simulator ran both sizes with seeds 417, 12345 and 57005. Random streams differ by simulator. The testbench holds the final beat of the second tile for at least 12 clocks and randomizes input bubbles and output stalls. The explicitly instantiated assertion monitor checks both interfaces, including stalled payload, TLAST position and unknown data. See [Icarus](reports/4/iverilog-57005.log) and [Verilator](reports/8/verilator-57005.log) logs.

**Waveform walkthrough.** Open the supplied 4×4 VCD in GTKWave. Expand `tb_accelerator.dut` and add clk, rst, state, idx, tick, the two stream interfaces and sums. The first weight transfers at 45 ns. The last activation transfers at 355 ns. Compute runs from 365 through 455 ns, followed by output transfers from 465 through 615 ns. On the second tile, zoom into the stalled TLAST and check that data, idx and valid stay unchanged until ready rises.

**Formal scope.** [Yosys SAT log](reports/formal.log) covers 20 steps from initial reset on N=2. An independent beat counter supplies correctly framed input TLAST. Data, configuration, valid and ready are symbolic. Assertions check readiness, framing, absence of false frame errors and stalled output stability. The bound includes enough clocks for a complete unstalled tile. Arithmetic correctness, eventual progress under indefinite stalls and unbounded behavior remain outside this proof.
