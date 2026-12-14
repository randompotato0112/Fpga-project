"""Pack ROMs in output-block / inner-block / row order, then check RTL logits."""
import subprocess
import sys
import numpy as np
from mnist_quantize import ROOT

m = np.load(ROOT / "model.npz")
count = 104
x, y = m['x'][:count], m['y'][:count]
h = np.clip((x @ m['w'] + m['b']) >> 10, 0, 127)
ref = np.clip((h @ m['u'] + m['c']) >> 9, -128, 127)


def words(path, rows, bits=8):
    with (ROOT / path).open('w') as f:
        for row in rows:
            print(''.join(f'{int(v) % (1 << bits):0{bits//4}x}' for v in row[::-1]), file=f)


def blocks(matrix):
    for j in range(0, matrix.shape[1], 8):
        yield from matrix[:, j:j+8]


if '--prepare' in sys.argv:
    words('images.hex', x.reshape(-1, 8))
    words('weights.hex', [*blocks(m['w']), *blocks(np.pad(m['u'], ((0, 0), (0, 6))))])
    words('bias.hex', np.pad(np.r_[m['b'], m['c']], (0, 6)).reshape(-1, 8), 32)
else:
    subprocess.run(['build/mnist/obj/Vmnist_tb'], check=True)
    rtl = np.array([list(bytes.fromhex(line.strip())[::-1])
                    for line in (ROOT / 'logits.hex').read_text().splitlines()],
                   np.uint8).view(np.int8)
    np.testing.assert_array_equal(rtl, ref)
    pred = rtl.argmax(1)
    fp = m['fp'][:count].argmax(1)
    print(f'MNIST n={count} float_correct={sum(fp==y)} int8_correct={sum(ref.argmax(1)==y)} '
          f'rtl_correct={sum(pred==y)} float_agreement={sum(fp==pred)} logits_matched={rtl.size}')
