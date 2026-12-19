# Engineering log

Current work lives in the repository root. The [README](README.md) describes the interfaces, reproducible commands and measured results. Prior route reports apply only to the revision recorded in them.

## Overlapping tile pipeline

[5c20895](https://github.com/randompotato0112/Fpga-project/commit/5c208950bab0139ade22a49b38f1e0ccc46581d7) adds independent input, compute and result banks. Set `OVERLAP=1` for continuous traffic. The default remains serialized.

| Local check | Result |
|---|---|
| `make check SIM=iverilog` | 57 PASS lines and four 20-step SAT proofs |
| `make stress SIM=verilator` | 32 PASS lines, including the Icarus companion benches |
| `make pipeline` | 12 combinations, 48 checked tiles per combination, plus reset while all banks are full |
| `make pipeline-synth` | 7,323 LUT4, 7,844 FF, 64 dedicated multipliers |

An 8×8 full tile now takes 48 clocks to fill and drain. Consecutive full or reused tiles complete 23 clocks apart over 64-bit streams. A combined proof exceeded the 90-second solver limit. The two new checks separately verify symbolic payload order under arbitrary output stalls and control flow with both interfaces stalled independently.

The [hosted run](https://github.com/randompotato0112/Fpga-project/actions/runs/50417022315) and retry ended before runner assignment. Neither provided test logs.

## Overlapped MNIST controller

The controller now issues tiles ahead of completion and waits at layer boundaries for all hidden activations. Both the offline smoke test and the 104-image MNIST run matched all 1,040 logits in 239,250 clocks. The trained RTL classified 103 images correctly. Two UART transactions matched the reference at 18,450 inference clocks each. The four original MNIST archives passed the repository checksums. Local training completed. The [full test-set report](reports/mnist.md) records 9,755 correct predictions and zero mismatches across 100,000 INT8 logits. Verilator counted 23,006,250 clocks across 125 groups, agreeing with the RTL counter in each group.

Run `make mnist`, then `make mnist-full` and `make uart`. The regression for 104 images remains separate so single-image serial testing can reuse its input and logit files. The full run uses a smaller group of 80 to divide 10,000 exactly. The RAM address widths now derive from group size.

The 104-image regression consumes 40.43% fewer clocks. Single-image computation consumes 49.86% fewer clocks. These ratios exclude transfers and assume equal clock frequency. Local ECP5 synthesis of the overlapped UART top reported 27 block RAMs and 64 multipliers. The earlier routed bitstream uses the serialized controller and its older clock count.

## Offline digit demo

[The MNIST commit](https://github.com/randompotato0112/Fpga-project/commit/d775fa9e5455f637740a559456f227c5b625fb6b) passed local checks. [GitHub Actions](https://github.com/randompotato0112/Fpga-project/actions/runs/50423607426) again stopped before allocating a runner. The offline demo uses a fixed model snapshot, the same single-image engine as the board, and independent Python arithmetic.

The first CLI run through `tb/digit_tb.sv` matched all ten reference logits for every bundled example. Sample 5 is an intentional error-analysis case. It is the first test-set five and both models classify it as six.

The [drawing pad](demo/README.md) uses the same model as the full run. All five demo tests passed locally, including offscreen rendering and simulated strokes. The terminal path ran without a display. A live GTK window needs a desktop session.

## Serial recovery

The UART changes preserve the raw 784-byte request and 14-byte response. A partial image expires after 100 ms of idle line time. Bad stop bits trigger a discard interval so trailing bytes cannot contaminate the next request.

Verilator rejected both a truncated request and a bad stop bit with 784 trailing bytes. Both subsequent valid images produced the expected ten logits and 18,450 clocks. Simulation uses a shorter idle threshold to speed up fault injection. Three Python host tests covered a multi-image sequence, short writes, truncated replies, mismatched firmware, wrong logits and invalid requests.

The [demo commit](https://github.com/randompotato0112/Fpga-project/commit/092c3bbbef1c66c07614d160d4596c7f7e268d7a) was also tested from an isolated export without the build cache or downloaded MNIST data. The terminal example and all five demo tests passed. The corresponding [hosted run](https://github.com/randompotato0112/Fpga-project/actions/runs/50424369785) received no runner.

The final board synthesis passed Yosys structural checks with 5,206 LUT4s, 7,981 flip-flops, 27 block RAMs and 64 multipliers. The updated design has no measured post-route frequency yet. Prior frequency estimates and bitstreams are historical. Physical serial testing requires a board.
