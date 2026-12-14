"""Fit one dense layer, calibrate fixed power-of-two scales and emit test tiles."""
import argparse
from pathlib import Path
import numpy as np


def quantize(x, scale):
    return np.clip(np.rint(x / scale), -128, 127).astype(np.int32)


def golden(a, w, bias, shift, relu):
    acc = a.astype(np.int32) @ w.astype(np.int32)
    shifted = np.right_shift(acc + bias.astype(np.int32), shift)
    return np.clip(shifted, 0 if relu else -128, 127)


def export(directory, n):
    directory.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(417)
    x = rng.uniform(-2, 2, (512, n))
    target = x @ rng.uniform(-1, 1, (n, n)) + rng.uniform(-.25, .25, n)
    fit = np.linalg.lstsq(np.column_stack((x, np.ones(len(x)))), target, rcond=None)[0]
    assert np.max(np.abs(x @ fit[:-1] + fit[-1] - target)) < 1e-10
    w = quantize(fit[:-1], 1/128)
    bias = np.rint(fit[-1] * 8192).astype(np.int32)
    batches = [(quantize(a, 1/64), w, bias, 9, i % 2)
               for i, a in enumerate(x[:8*n].reshape(8, n, n))]
    full = lambda v: np.full((n, n), v, np.int32)
    zeros = np.zeros(n, np.int32)
    for val, shift, relu in [(-128, 0, 0), (127, 0, 0), (127, 5, 1),
                             (-128, 10, 0), (127, 31, 0)]:
        batches.append((full(-128), full(val), zeros, shift, relu))
    for s, b in [(0, [-129, -128, 127, 128]), (1, [-3, -1, 1, 3]),
                 (31, [2147483647, -2147483648, 0, -1])]:
        batches.append((full(0), full(0), np.resize(np.int32(b), n), s, 0))
    for i in range(48):
        a, wt = rng.integers(-128, 128, (2, n, n), dtype=np.int32)
        b = rng.integers(-4096, 4097, n, dtype=np.int32)
        batches.append((a, wt, b, i % 16, (i // 3) % 2))
    data = {k: [] for k in ('weights', 'inputs', 'bias', 'config', 'golden_expected')}
    for a, wt, b, s, r in batches:
        y = golden(a, wt, b, s, r)
        for i, j in np.ndindex(n, n):
            v = int(b[j]) + sum(int(a[i,k])*int(wt[k,j]) for k in range(n))
            v = ((v + 2**31) % 2**32 - 2**31) // (1 << s)
            assert y[i,j] == min(127, max(0 if r else -128, v))
        for key, arr in zip(data, (wt, a, b, [(r << 5) | s], y)):
            data[key].extend(np.ravel(arr))
    for key, vals in data.items():
        width = 8 if key == 'bias' else 2
        mask = 16**width - 1
        path = directory / (key + '.hex')
        path.write_text(''.join(f'{int(v)&mask:0{width}x}\n' for v in vals))
        assert [int(t, 16) for t in path.read_text().split()] == [int(v)&mask for v in vals]
    print(f'PASS N={n} tiles={len(batches)} checked={len(data["golden_expected"])}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--n', type=int, default=4, choices=[4, 8])
    args = parser.parse_args()
    export(Path(__file__).resolve().parents[1] / 'vectors' / str(args.n), args.n)
