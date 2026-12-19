# MNIST verification report

The first 10,000 test images ran in 125 groups of 80. All 100,000 signed RTL logits matched the Python INT8 model.

| Model | Correct | Accuracy |
|---|---:|---:|
| Float32 | 9,755 | 97.55% |
| INT8 Python | 9,755 | 97.55% |
| INT8 Verilator | 9,755 | 97.55% |

Float32 and RTL agreed on 9,967 predictions. Ties select the lowest digit.

## Confusion matrix

Rows give true labels. Columns give RTL predictions.

| Digit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | Recall |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | 972 | 0 | 1 | 1 | 0 | 1 | 1 | 1 | 2 | 1 | 99.18% |
| 1 | 0 | 1122 | 4 | 0 | 0 | 1 | 3 | 2 | 3 | 0 | 98.85% |
| 2 | 5 | 4 | 1001 | 6 | 4 | 0 | 0 | 7 | 5 | 0 | 97.00% |
| 3 | 1 | 0 | 1 | 988 | 0 | 4 | 0 | 7 | 4 | 5 | 97.82% |
| 4 | 0 | 0 | 4 | 0 | 961 | 0 | 4 | 2 | 0 | 11 | 97.86% |
| 5 | 5 | 1 | 0 | 11 | 2 | 863 | 5 | 0 | 4 | 1 | 96.75% |
| 6 | 7 | 3 | 2 | 1 | 3 | 4 | 935 | 0 | 3 | 0 | 97.60% |
| 7 | 1 | 5 | 11 | 3 | 2 | 0 | 0 | 994 | 3 | 9 | 96.69% |
| 8 | 5 | 1 | 3 | 5 | 3 | 6 | 3 | 3 | 943 | 2 | 96.82% |
| 9 | 4 | 3 | 0 | 6 | 10 | 3 | 1 | 4 | 2 | 976 | 96.73% |

## Compute cost

Verilator counted 23,006,250 clocks excluding image staging and UART transfers (2,300.625 per image). The simulated hardware counter agreed for each group.
The 64 PEs achieved 34.512% useful MAC utilization or 34.773% counting the six padded output columns.

## Reproduction

Run `make mnist` followed by `make mnist-full` from the repository root. Seed 417 fixes data order. Floating-point kernels can vary by host.

The SHA-256 of w, b, u and c concatenated as little-endian INT32 is `46b2bd768c31a870242e87b947a3c77c225132d6d84245d1700b7c556dcd8a33`.
