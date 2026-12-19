"""Freeze only the trained parameters and ten examples for the offline demo."""
from pathlib import Path
import numpy as np
from mnist_quantize import ROOT
from tile_inference import blocks


def export_hex(path, rows, dtype):
    with path.open('w') as output:
        for row in rows:
            print(np.asarray(row, dtype=dtype).tobytes()[::-1].hex(), file=output)


def main():
    dest = Path('demo')
    dest.mkdir(exist_ok=True)
    with np.load(ROOT / 'model.npz') as m:
        indices = [int(np.flatnonzero(m['y'] == digit)[0]) for digit in range(10)]
        export_hex(dest/'samples.hex', m['x'][indices].reshape(-1, 8), 'i1')
        export_hex(dest/'weights.hex', [*blocks(m['w']), *blocks(np.pad(m['u'], ((0,0),(0,6))))], 'i1')
        export_hex(dest/'bias.hex', np.pad(np.r_[m['b'],m['c']],(0,6)).reshape(-1, 8), '<i4')
        print('Sample indices', indices)


if __name__ == '__main__':
    main()
