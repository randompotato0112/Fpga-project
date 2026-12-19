"""Verify one or more MNIST images against the matching ULX3S firmware."""
import argparse
from time import perf_counter
import numpy as np

CLOCKS = 18450


def exchange(port, image):
    """Send one Q7 request. Never pipeline requests across the UART."""
    image = np.asarray(image)
    if (image.shape not in ((784,), (28,28)) or image.dtype.kind not in 'iu'
            or image.min() < 0 or image.max() > 127):
        raise ValueError('Expected 784 integer pixels in 0..127')
    port.reset_input_buffer()
    start = perf_counter()
    if port.write(image.astype(np.int8).tobytes()) != 784:
        raise IOError('Incomplete request. Wait for the idle timeout before retrying.')
    port.flush()
    response = port.read(14)
    elapsed = perf_counter() - start
    if len(response) != 14:
        raise TimeoutError(f'Received {len(response)} of 14 bytes. Check the port and firmware.')
    logits = np.frombuffer(response[:10], np.int8)
    cycles = int.from_bytes(response[10:], 'little')
    if cycles != CLOCKS:
        raise ValueError(f'Expected {CLOCKS} clocks, received {cycles}. Check the firmware revision.')
    return logits, cycles, elapsed


def run(port, model, index, count):
    images, labels = model['x'], model['y']
    if index < 0 or count < 1 or index+count > len(images):
        raise ValueError(f'Select one or more images within 0..{len(images)-1}')
    batch = images[index:index+count].astype(np.int32)
    h = np.clip((batch @ model['w'] + model['b']) >> 10, 0, 127)
    expected = np.clip((h @ model['u'] + model['c']) >> 9, -128, 127)
    timings = []
    correct = 0
    for i, image in enumerate(batch):
        logits, cycles, elapsed = exchange(port, image)
        np.testing.assert_array_equal(logits, expected[i], err_msg=f'image {index+i}')
        label = int(labels[index+i])
        pred = int(logits.argmax())
        correct += int(pred == label)
        timings.append(1000*elapsed)
        print(f'index={index+i} digit={pred} label={label} logits={logits.tolist()} '
              f'cycles={cycles} compute_ms={cycles/25000:.3f} round_trip_ms={timings[-1]:.3f}')
    print(f'PASS logits={10*count} correct={correct}/{count} '
          f'median_ms={np.median(timings):.3f} p95_ms={np.percentile(timings,95):.3f}')
    return correct


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port')
    parser.add_argument('--index', type=int, default=0)
    parser.add_argument('--count', type=int, default=1)
    args = parser.parse_args()
    import serial
    with np.load('build/mnist/model.npz') as model:
        with serial.Serial(args.port, 921600, timeout=3, write_timeout=3) as port:
            run(port, model, args.index, args.count)


if __name__ == '__main__':
    main()
