"""Hand-calculated tests of preprocessing and wire format, independent of RTL."""
from pathlib import Path
import sys
import unittest
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from host.input_protocol import decode_results, encode_job, quantize_image_u8


class InputProtocolTests(unittest.TestCase):
    def test_quantization_and_row_order(self):
        self.assertEqual(quantize_image_u8([[0, 17], [136, 255]]), [-8, -7, 0, 7])
        self.assertEqual(len(quantize_image_u8([[0] * 28 for _ in range(28)])), 784)
        values = quantize_image_u8([list(range(256))])
        self.assertEqual(set(values), set(range(-8, 8)))
        self.assertEqual(values, sorted(values))

    def test_packet_bytes_and_last(self):
        self.assertEqual(encode_job([-8], [[-8], [7], [0], [-1]]),
                         [(1, 1), (0, 0x18), (0, 0x78), (0, 0xf0)])
        self.assertEqual(encode_job([1, -1], [[2, -2]]),
                         [(1, 1), (0, 1), (0, 2), (0, 0), (0, 0x1f), (0, 0x0e), (0, 0)])

    def test_result_sign_extension(self):
        self.assertEqual(decode_results([0x40, 0, 0, 0xc8, 0xff, 0xff, 0, 0, 0, 0xff, 0xff, 7]),
                         [64, -56, 0, 524287])
        with self.assertRaises(ValueError):
            decode_results([0] * 11)
        with self.assertRaises(ValueError):
            decode_results([0, 0, 8] + [0] * 9)

    def test_reject_invalid_inputs(self):
        for image in [[], [[]], [[0], [1, 2]], [[256]], [[-1]], [[1.5]]]:
            with self.assertRaises(ValueError):
                quantize_image_u8(image)
        for a, rows in [([], [[]]), ([1], []), ([8], [[1]]), ([1], [[8]]), ([1], [[1, 2]]), ([1], [[1]] * 5)]:
            with self.assertRaises(ValueError):
                encode_job(a, rows)

    def test_bias_packet_format(self):
        packets = encode_job([0], [[0], [0]], biases=[-1, 524287])
        self.assertEqual(packets[:13], [(1, 3)] + [(0, b) for b in [255, 255, 255, 255, 255, 7, 0, 0, 0, 0, 0, 0]])
        for biases in [[], [524288], [-524289], [1, 2]]:
            with self.assertRaises(ValueError):
                encode_job([0], [[0]], biases=biases)

    def test_relu_commands_preserve_payload(self):
        for biases, command in ((None, 5), ([-1], 7)):
            raw = encode_job([-8, 7], [[1, -1]], biases)
            activated = encode_job([-8, 7], [[1, -1]], biases, apply_relu=True)
            self.assertEqual(activated[0], (1, command))
            self.assertEqual(activated[1:], raw[1:])
            self.assertEqual(encode_job([-8, 7], [[1, -1]], biases, apply_relu=False), raw)
