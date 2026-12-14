# Repository Guidelines

## Project Structure

Start with `rtl/accelerator_top.sv` for the streaming interface and control logic. The processing element, systolic array, and requantizer live in separate files under `rtl/`. The Python model generates inputs and expected outputs in `vectors/4/` and `vectors/8/`. Simulation checks live in `tb/`, and bounded proofs live in `formal/`.

The root Makefile includes `scripts/Makefile`. Keep local logs and waveforms in `build/`. Update `reports/` only when deliberately refreshing published results.

## Build and Development

Run commands from the project root with GNU Make, Python 3 and NumPy, and either Verilator or Icarus Verilog. Full checks also require GCC and Yosys with ABC.

- `make lint` checks the default 4×4 RTL. Add `N=8` for the larger array.
- `make sim SIM=iverilog N=8 SEED=12345` regenerates vectors, lints, and runs a reproducible simulation.
- `make synth N=4` maps the design to ECP5 and prints resource usage.
- `make check` runs the cycle model, stress tests, formal checks, CPU benchmarks, and synthesis.

## Coding Style

Use four spaces in SystemVerilog and Python. Match module names to filenames, use `snake_case` for signals and functions, and capitalize parameters and state names. Declare signed arithmetic widths explicitly. Use nonblocking assignments in `always_ff` blocks.

## Testing

Extend `tb/tb_accelerator.sv` for end-to-end checks. Preserve byte comparisons, first-tile latency checks, and coverage of at least 12 stalls and one input bubble per run. Run `make stress SIM=verilator` and `make stress SIM=iverilog` to exercise both sizes with three seeds each. For interface changes, run `make formal` to verify 20 steps on the 2×2 instance.

## Commits and Pull Requests

Follow the history’s imperative subjects, such as “Ignore local builds and synthesis tool history.” In pull requests, describe the behavior change, link related issues, and list commands run. Include before-and-after clock or resource counts for performance changes.
