"""Send one MNIST test image to the matching ULX3S bitstream over USB UART."""
import argparse
from time import perf_counter
import numpy as np


def exchange(port, image):
    port.reset_input_buffer()
    start = perf_counter()
    if port.write(image.astype(np.int8).tobytes()) != 784:
        raise IOError("short request")
    port.flush()
    response = port.read(14)
    elapsed = perf_counter() - start
    if len(response) != 14:
        raise TimeoutError("incomplete reply, reset the board and retry")
    return np.frombuffer(response[:10], np.int8), int.from_bytes(response[10:], 'little'), elapsed


if __name__ == '__main__':
    import serial
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port')
    parser.add_argument('--index', type=int, default=0)
    args = parser.parse_args()
    model = np.load('build/mnist/model.npz')
    image = model['x'][args.index]
    with serial.Serial(args.port, 921600, timeout=3, write_timeout=3) as port:
        logits, cycles, elapsed = exchange(port, image)
    print(f"digit={logits.argmax()} label={model['y'][args.index]} logits={logits}")
    print(f"cycles={cycles} compute_ms={cycles/25000:.3f} round_trip_ms={elapsed*1000:.3f}")
    h = np.clip((image @ model['w'] + model['b']) >> 10, 0, 127)
    np.testing.assert_array_equal(logits, np.clip((h @ model['u'] + model['c']) >> 9, -128, 127))
    if cycles != 36800:
        raise ValueError("unexpected cycle count")
