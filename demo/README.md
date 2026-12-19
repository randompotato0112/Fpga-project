# Single-image demo

Run `make digit DIGIT=7` from the repository root. The first run compiles the Verilator model. Each request runs the actual single-image RTL, checks the hardware timer and verifies all ten signed output bytes against NumPy.

The ROMs are a snapshot of the model in the [10,000-image report](../reports/mnist.md). The demo remains reproducible without a network connection. Rebuild the snapshot deliberately with `python3 python/export_demo.py` after training. Normal training, verification and cleanup leave the snapshot unchanged.

| File | Layout |
|---|---|
| `weights.hex` | 6,400 words of eight signed bytes in output-block order |
| `bias.hex` | Ten words with eight signed 32-bit bias values each |
| `samples.hex` | Ten images with 98 words of eight Q7 pixels each |

Each word places its first lane in the low byte. Samples use the first occurrence of each true label from the original MNIST test split. In digit order their zero-based indices are 3, 2, 1, 18, 4, 8, 11, 0, 61 and 7.

Try `make digit DIGIT=5` for an example where the model makes a mistake. It predicts 6 with a score of 27, while the score for 5 is 22. Both implementations agree on the numbers. A correct implementation can still misclassify a digit.

## Drawing pad

`make draw` uses GTK 4, PyGObject with Cairo integration and pycairo. Drag in the dark square. Mouse release centers the ink on a 28×28 grid and invokes Verilator. Add another stroke to continue the same digit. Press C to clear or 0–9 to load a labeled example. The bars show signed integer scores. Larger is better. These values are not probabilities.

![Offline demo showing the Verilated result for a handwritten seven](preview.png)

For scripted inputs, save a 28×28 integer array with values from 0 to 127 as a NumPy file. Run `make digit` once to compile, then `python3 python/digit_demo.py --image path/to/input.npy`.

Run `make demo-test` to verify the frozen parameter digest, bundled samples, boundary pixels, normalization and simulated pen strokes. The test uses Cairo offscreen and needs no display. Update the expected digest and predictions deliberately if you change the frozen model.
