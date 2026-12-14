"""Train 784-64-10 on original MNIST and export fixed-point parameters."""
import gzip
import hashlib
from pathlib import Path
from urllib.request import urlopen

import numpy as np

ROOT = Path("build/mnist")
HASHES = {
    "train-images-idx3-ubyte": "f68b3c2dcbeaaa9fbdd348bbdeb94873",
    "train-labels-idx1-ubyte": "d53e105ee54ea40749a09fcbcd1e9432",
    "t10k-images-idx3-ubyte": "9fb629c4189551a2d022fa330f9573f3",
    "t10k-labels-idx1-ubyte": "ec29112dd5afa0611ce80d1b7f02629c",
}


def load(name):
    path = ROOT / (name + ".gz")
    if not path.exists():
        for base in ("https://storage.googleapis.com/cvdf-datasets/mnist/",
                     "https://ossci-datasets.s3.amazonaws.com/mnist/"):
            try:
                with urlopen(base + path.name, timeout=45) as response:
                    raw = response.read()
                if hashlib.md5(raw).hexdigest() == HASHES[name]:
                    path.write_bytes(raw)
                    break
            except OSError as exc:
                print(exc)
    raw = path.read_bytes()
    if hashlib.md5(raw).hexdigest() != HASHES[name]:
        raise ValueError(path)
    pixels = "images" in name
    a = np.frombuffer(gzip.decompress(raw), np.uint8, offset=16 if pixels else 8)
    return a.reshape(-1, 784).astype(np.float32) / 255 if pixels else a


def train(x, y):
    rng = np.random.default_rng(417)
    params = [rng.normal(0, (2/784)**.5, (784, 64)).astype('f'), np.zeros(64, 'f'),
              rng.normal(0, .125, (64, 10)).astype('f'), np.zeros(10, 'f')]
    w, b, u, c = params
    velocity = [np.zeros_like(p) for p in params]
    for epoch in range(8):
        order = rng.permutation(len(x))
        for start in range(0, len(x), 128):
            ix = order[start:start+128]
            inputs = x[ix]
            h = np.maximum(inputs @ w + b, 0)
            z = h @ u + c
            grad = np.exp(z - z.max(1, keepdims=True))
            grad /= grad.sum(1, keepdims=True)
            grad[np.arange(len(ix)), y[ix]] -= 1
            grad /= len(ix)
            dh = (grad @ u.T) * (h > 0)
            for p, v, g in zip(params, velocity, (inputs.T @ dh, dh.sum(0),
                                                  h.T @ grad, grad.sum(0))):
                v *= .9
                v -= (.04 if epoch < 6 else .01) * g
                p += v
    return params


def quant(x, scale):
    return np.clip(np.rint(x * scale), -128, 127).astype(np.int32)


def export(params, x, y):
    w, b, u, c = params
    fp = np.maximum(x @ w + b, 0) @ u + c
    # Input Q7, both weights Q7, hidden Q4, logits Q2.
    np.savez(ROOT / 'model.npz', x=quant(x, 128), y=y, fp=fp,
             w=quant(w, 128), b=np.rint(b*16384).astype(np.int32),
             u=quant(u, 128), c=np.rint(c*2048).astype(np.int32))


if __name__ == '__main__':
    ROOT.mkdir(parents=True, exist_ok=True)
    model = train(load('train-images-idx3-ubyte'), load('train-labels-idx1-ubyte'))
    export(model, load('t10k-images-idx3-ubyte'), load('t10k-labels-idx1-ubyte'))
