"""Exercise the serial protocol with a deterministic port double."""
import io
import unittest
from contextlib import redirect_stdout
import numpy as np
from digit_demo import parameters, sample, reference
from fpga_host import exchange, run


class Port:
    def __init__(self, fault=None):
        self.fault = fault
        self.requests = []

    def reset_input_buffer(self):
        pass

    def write(self, data):
        self.requests.append(data)
        return 783 if self.fault == 'short write' else len(data)

    def flush(self):
        pass

    def read(self, size):
        pixels = np.frombuffer(self.requests[-1], np.int8)
        scores = reference(pixels).astype(np.int8)
        if self.fault == 'bad score':
            scores[0] ^= 1
        clocks = 36800 if self.fault == 'old firmware' else 18450
        reply = scores.tobytes() + clocks.to_bytes(4, 'little')
        return reply[:size-1 if self.fault == 'truncated' else size]


class HostTest(unittest.TestCase):
    def setUp(self):
        w, b, u, c = parameters()
        self.model = dict(w=w, b=b, u=u, c=c, y=np.arange(10),
                          x=np.stack([sample(i).ravel() for i in range(10)]))

    def test_sweep(self):
        port = Port()
        with redirect_stdout(io.StringIO()) as output:
            self.assertEqual(run(port, self.model, 4, 3), 2)
        self.assertIn('PASS logits=30', output.getvalue())
        self.assertEqual(port.requests, [sample(i).tobytes() for i in (4,5,6)])

    def test_bad_packets(self):
        for fault, error in [('short write', IOError), ('truncated', TimeoutError),
                             ('old firmware', ValueError), ('bad score', AssertionError)]:
            with self.subTest(fault=fault), self.assertRaises(error):
                run(Port(fault), self.model, 0, 1)

    def test_invalid_inputs_never_write(self):
        port = Port()
        for bad in (np.ones(783), np.full(784, -1), np.full(784, 128)):
            with self.assertRaises(ValueError):
                exchange(port,bad)
        for index,count in ((-1,1),(0,0),(9,2)):
            with self.assertRaises(ValueError):
                run(port,self.model,index,count)
        self.assertFalse(port.requests)


if __name__ == '__main__':
    unittest.main(verbosity=2)
