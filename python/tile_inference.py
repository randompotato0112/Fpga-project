"""Pack output block / inner block / row and verify every RTL output byte."""
import argparse
from hashlib import sha256
import re
import subprocess

import numpy as np
from mnist_quantize import ROOT


def words(path, rows, bits=8):
    with (ROOT / path).open('w') as f:
        for row in rows:
            print(''.join(f'{int(v) % (1 << bits):0{bits//4}x}' for v in row[::-1]), file=f)


def blocks(matrix):
    for j in range(0, matrix.shape[1], 8):
        yield from matrix[:, j:j+8]


def write_report(path, model, rtl, cycles, batches):
    y = model['y'][:len(rtl)]
    pred = rtl.argmax(1)
    fp = model['fp'][:len(y)].argmax(1)
    matrix = np.zeros((10, 10), dtype=int)
    np.add.at(matrix, (y, pred), 1)
    correct = np.trace(matrix)
    agreement = (pred == fp).sum()
    useful = len(y) * (784*64 + 64*10)
    scheduled = len(y) * (784*64 + 64*16)
    digest = sha256()
    for key in ('w', 'b', 'u', 'c'):
        digest.update(model[key].astype('<i4').tobytes())
    lines = [
        '# MNIST verification report', '',
        f'The first {len(y):,} test images ran in {len(y)//(8*batches)} groups of '
        f'{8*batches}. All {rtl.size:,} signed RTL logits matched the Python INT8 model.', '',
        '| Model | Correct | Accuracy |', '|---|---:|---:|',
        f'| Float32 | {(fp==y).sum():,} | {100*(fp==y).mean():.2f}% |',
        f'| INT8 Python | {correct:,} | {100*correct/len(y):.2f}% |',
        f'| INT8 Verilator | {correct:,} | {100*correct/len(y):.2f}% |', '',
        f'Float32 and RTL agreed on {agreement:,} predictions. Ties select the lowest digit.', '',
        '## Confusion matrix', '', 'Rows give true labels. Columns give RTL predictions.', '',
        '| Digit | ' + ' | '.join(map(str, range(10))) + ' | Recall |',
        '|---|' + '---:|'*11,
    ]
    for i, row in enumerate(matrix):
        recall = f'{100*row[i]/row.sum():.2f}%' if row.sum() else 'N/A'
        lines.append(f'| {i} | ' + ' | '.join(map(str, row)) + f' | {recall} |')
    lines.extend([
        '', '## Compute cost', '',
        f'Verilator counted {cycles:,} clocks excluding image staging and UART transfers '
        f'({cycles/len(y):,.3f} per image). The simulated hardware counter agreed for each group.',
        f'The 64 PEs achieved {100*useful/(64*cycles):.3f}% useful MAC utilization or '
        f'{100*scheduled/(64*cycles):.3f}% counting the six padded output columns.', '',
        '## Reproduction', '',
        'Run `make mnist`' + (' followed by `make mnist-full`' if len(y)==10000 else '') +
        ' from the repository root. Seed 417 fixes data order. Floating-point kernels can vary by host.', '',
        f'The SHA-256 of w, b, u and c concatenated as little-endian INT32 is `{digest.hexdigest()}`.', '',
    ])
    path.write_text('\n'.join(lines))
    print(f'MNIST n={len(y)} float_correct={(fp==y).sum()} int8_correct={correct} '
          f'rtl_correct={correct} float_agreement={agreement} logits_matched={rtl.size}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--prepare', action='store_true')
    parser.add_argument('--full', action='store_true')
    args = parser.parse_args()
    count, batches, prefix, obj = ((10000, 10, 'full-', 'full-obj') if args.full
                                   else (104, 13, '', 'obj'))
    with np.load(ROOT / 'model.npz') as m:
        x = m['x'][:count]
        if x.shape != (count, 784):
            raise ValueError(f'Expected {count} images of 784 pixels')
        if args.prepare:
            words(prefix+'images.hex', x.reshape(-1, 8))
            words('weights.hex', [*blocks(m['w']), *blocks(np.pad(m['u'], ((0, 0), (0, 6))))])
            words('bias.hex', np.pad(np.r_[m['b'], m['c']], (0, 6)).reshape(-1, 8), 32)
            return
        h = np.clip((x @ m['w'] + m['b']) >> 10, 0, 127)
        ref = np.clip((h @ m['u'] + m['c']) >> 9, -128, 127)
        run = subprocess.run([ROOT / obj / 'Vmnist_tb'], text=True, stdout=subprocess.PIPE)
        print(run.stdout, end='')
        run.check_returncode()
        cycles = int(re.search(r'cycles=(\d+)', run.stdout)[1])
        rtl = np.array([list(bytes.fromhex(line.strip())[::-1])
                        for line in (ROOT / (prefix+'logits.hex')).read_text().splitlines()],
                       np.uint8).view(np.int8)
        np.testing.assert_array_equal(rtl, ref)
        write_report(ROOT / (prefix+'results.md'), m, rtl, cycles, batches)


if __name__ == '__main__':
    main()
