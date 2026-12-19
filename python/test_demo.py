"""Offline smoke tests for the frozen network, input path and Verilator model."""
import unittest
from hashlib import sha256

import numpy as np

from digit_demo import infer, normalize, parameters, sample


class DemoTest(unittest.TestCase):
    def test_model_identity(self):
        digest = sha256()
        for part in parameters():
            digest.update(part.astype('<i4').tobytes())
        self.assertEqual(digest.hexdigest(),
                         '46b2bd768c31a870242e87b947a3c77c225132d6d84245d1700b7c556dcd8a33')

    def test_samples(self):
        for digit, prediction in enumerate([0,1,2,3,4,6,6,7,8,9]):
            with self.subTest(digit=digit):
                scores, cycles = infer(sample(digit))
                self.assertEqual(cycles, 18450)
                self.assertEqual(scores.argmax(), prediction)

    def test_boundaries(self):
        for pixel in (0, 127):
            scores, _ = infer(np.full((28,28), pixel, np.int8))
            self.assertEqual(len(scores), 10)
        with self.assertRaises(ValueError):
            infer(np.full((28,28), -1, np.int8))

    def test_normalization(self):
        ink = np.zeros((224,224), dtype=bool)
        with self.assertRaises(ValueError):
            normalize(ink)
        ink[:161,:21] = True
        centered = normalize(ink)
        np.testing.assert_array_equal(centered, normalize(np.roll(ink, (40,150), axis=(0,1))))
        self.assertEqual(centered.shape, (28,28))
        self.assertEqual(centered.max(), 127)
        self.assertEqual(infer(centered)[1], 18450)

    def test_drawing(self):
        from drawing_pad import Pad, WIDTH, HEIGHT, paint, cairo
        pad = Pad()
        self.assertEqual(pad.index, 7)
        surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, WIDTH, HEIGHT)
        for stage in range(4):
            if stage == 1:
                pad.begin((40,40))
                pad.move((175,40))
                pad.move((85,180))
            if stage == 2:
                pad.predict()
                self.assertEqual(pad.logits.argmax(), 7)
            if stage == 3:
                pad.clear()
                self.assertIsNone(pad.logits)
            paint(cairo.Context(surface),pad)


if __name__ == '__main__':
    unittest.main(verbosity=2)
