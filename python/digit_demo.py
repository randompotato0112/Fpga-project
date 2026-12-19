"""Run a handwritten digit through the Verilated single-image datapath."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

import numpy as np

BASE = Path(__file__).resolve().parents[1]
BUILD = BASE / 'build/digit'


def read_rom(name, dtype='i1'):
    words = (BASE / 'demo' / name).read_text().splitlines()
    return np.frombuffer(b''.join(bytes.fromhex(w)[::-1] for w in words), dtype)


def sample(digit):
    return read_rom('samples.hex').reshape(10, 28, 28)[digit].copy()


def parameters():
    rows = read_rom('weights.hex').astype(np.int32)
    w = rows[:784*64].reshape(8, 784, 8).transpose(1, 0, 2).reshape(784, 64)
    u = rows[784*64:].reshape(2, 64, 8).transpose(1, 0, 2).reshape(64, 16)
    bias = read_rom('bias.hex', '<i4')
    return w, bias[:64], u[:, :10], bias[64:74]


def reference(x):
    w, b, u, c = parameters()
    hidden = np.clip((x.ravel().astype(np.int32) @ w + b) >> 10, 0, 127)
    return np.clip((hidden @ u + c) >> 9, -128, 127)


def infer(image):
    if image.shape != (28, 28) or image.dtype != np.int8 or np.any(image < 0):
        raise ValueError('Expected 28×28 nonnegative INT8 pixels')
    with tempfile.NamedTemporaryFile(dir=BUILD, mode='w') as f:
        for word in image.reshape(-1, 8):
            print(word[::-1].tobytes().hex(), file=f)
        f.flush()
        run = subprocess.run([BUILD/'Vdigit_tb', f'+IMAGE={f.name}'], cwd=BASE,
                             text=True, capture_output=True, timeout=10, check=True)
    result = re.search(r'^RESULT ([0-9a-fA-F]{20}) (\d+)$', run.stdout, re.MULTILINE)
    if not result:
        raise RuntimeError('Missing Verilator output')
    rtl = np.frombuffer(bytes.fromhex(result[1])[::-1], np.int8)
    np.testing.assert_array_equal(rtl, reference(image))
    return rtl, int(result[2])


def normalize(ink):
    """Fit ink in a 20-pixel box and center its mass on the 28×28 grid."""
    ys, xs = np.nonzero(ink)
    if not len(xs):
        raise ValueError('Draw a digit first')
    crop = ink[ys.min():ys.max()+1, xs.min():xs.max()+1]
    height, width = crop.shape
    scale = 160 / max(height, width)
    def indices(n):
        return np.minimum(n-1, ((np.arange(round(n*scale))+.5)/scale).astype(int))
    scaled = crop[np.ix_(indices(height), indices(width))]
    y, x = np.nonzero(scaled)
    center = [round(111.5-axis.mean()) for axis in (y, x)]
    y, x = y+center[0], x+center[1]
    mask = (y>=0) & (y<224) & (x>=0) & (x<224)
    pixels = np.zeros((224,224), dtype=np.uint8)
    pixels[y[mask], x[mask]] = 1
    coverage = pixels.reshape(28,8,28,8).sum((1,3))
    return np.minimum(127, 2*coverage).astype(np.int8)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--sample', type=int, choices=range(10))
    source.add_argument('--draw', action='store_true')
    source.add_argument('--image', type=Path, help='28×28 grayscale NumPy array in 0..127')
    args = parser.parse_args()
    if args.draw:
        from drawing_pad import launch
        launch()
        return
    if args.image:
        image = np.load(args.image, allow_pickle=False)
        if image.shape != (28,28) or image.dtype.kind not in 'ui' or image.min()<0 or image.max()>127:
            parser.error('Use a 28×28 integer array with values in 0..127')
        image = image.astype(np.int8)
    else:
        image = sample(args.sample)
    logits, cycles = infer(image)
    palette = np.array(list(' .:-=+*#%@'))
    for row in palette[image//13]:
        print(''.join(c*2 for c in row))
    print(f'RTL prediction {logits.argmax()}   |   {cycles:,} clocks   |   10/10 logits match')
    print('Signed logits', logits.tolist())


if __name__ == '__main__':
    main()
