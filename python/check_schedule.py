"""Independent cycle model. No HDL simulator required. Produces no RTL claims."""
import random
from pathlib import Path
import numpy as np


def run(n, seed, lanes=1):
    root = Path(__file__).resolve().parents[1] / 'vectors' / str(n)
    def read(key, bits=8):
        half = 1 << (bits-1)
        return [(int(s, 16) + half) % (2*half) - half
                for s in (root / (key+'.hex')).read_text().split()]
    w, a, bias, config, expected = read('weights'), read('inputs'), read('bias',32), read('config'), read('golden_expected')
    rng = random.Random(seed)
    m = n*n
    cycle = stalls = bubbles = checked = 0
    resident = None
    for t, cfg in enumerate(config):
        start = cycle
        weights = w[t*m:(t+1)*m]
        reuse = lanes > 1 and weights == resident
        packet = weights.copy() if reuse else []
        resident = weights
        for matrix in ([a] if reuse else [w, a]):
            for offset in range(t*m, (t+1)*m, lanes):
                while t and rng.randrange(4) == 0:
                    cycle += 1
                    bubbles += 1
                packet.extend(matrix[offset:offset+lanes])
                cycle += 1
        left, top, sums = np.zeros((3,n,n), dtype=np.int64)
        for tick in range(3*n-2):
            left[:,1:] = left[:,:-1].copy()
            top[1:,:] = top[:-1,:].copy()
            for i in range(n):
                k = (tick-i) % (1 << (3*n-1).bit_length())
                left[i,0] = packet[m+i*n+k] if k < n else 0
                top[0,i] = packet[k*n+i] if k < n else 0
            sums += left*top
            cycle += 1
        for j, acc in enumerate(sums.flat):
            raw = (int(acc) + bias[t*n + j%n]) & 0xffffffff
            shifted = (raw - ((raw >> 31) << 32)) >> (cfg & 31)
            byte = min(127, max(0 if cfg & 32 else -128, shifted))
            while j % lanes == 0 and t and rng.randrange(2) == 0:
                cycle += 1
                stalls += 1
            assert byte == expected[checked], (n,t,j,byte,expected[checked])
            checked += 1
            cycle += int(j % lanes == 0)
        if not t:
            assert cycle-start == 3*m//lanes+3*n-2
    assert checked == len(expected) and stalls and bubbles
    print(f'PASS model lanes={lanes} N={n} seed={seed} bytes={checked} cycles={cycle} stalls={stalls} bubbles={bubbles}')


if __name__ == '__main__':
    for size in (4,8):
        for seed in (417, 12345, 0xdead):
            for lanes in (1, 4, 8):
                run(size, seed, lanes)
