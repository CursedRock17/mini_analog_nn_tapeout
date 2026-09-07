"""Hand-calculated examples anchor the functional model before RTL comparison."""
import unittest

from reference_model import dense_layer, dot_product, encode_results, relu, wrap_signed


class ReferenceModelTests(unittest.TestCase):
    def test_signed_products_and_cancellation(self):
        self.assertEqual(dot_product([-8], [-8]), 64)
        self.assertEqual(dot_product([-8], [7]), -56)
        self.assertEqual(dot_product([-8, 7, -1], [7, -8, -1]), -111)
        self.assertEqual(dot_product([7, 7], [-8, 7]), -7)
        self.assertEqual(dot_product([-7, 7], [7, 7]), 0)
        self.assertEqual(dot_product([], []), 0)

    def test_784_term_bounds(self):
        self.assertEqual(dot_product([-8] * 784, [-8] * 784, acc_width=17), 50176)
        self.assertEqual(dot_product([-8] * 784, [7] * 784, acc_width=17), -43904)

    def test_wrapping_is_not_saturation(self):
        self.assertEqual(wrap_signed(128, 8), -128)
        self.assertEqual(wrap_signed(-129, 8), 127)
        self.assertEqual(dot_product([-8] * 3, [-8] * 3, acc_width=8), -64)
        self.assertEqual(dot_product([-8] * 3, [7] * 3, acc_width=8), 88)

    def test_four_neuron_layer(self):
        rows = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-1, 2, -3]]
        self.assertEqual(dense_layer([2, -3, 4], rows), [2, -3, 4, -20])

    def test_other_operand_widths(self):
        self.assertEqual(dot_product([-2, 1], [-2, -2], 2, 8), 2)
        self.assertEqual(dot_product([-128], [-128], 8, 24), 16384)

    def test_invalid_contract(self):
        for args in [([1], []), ([8], [1]), ([-9], [1]), ([1], [8])]:
            with self.assertRaises(ValueError):
                dot_product(*args)
        for data_width, acc_width in [(0, 20), (4, 7)]:
            with self.assertRaises(ValueError):
                dot_product([], [], data_width, acc_width)
        with self.assertRaises(ValueError):
            wrap_signed(0, 0)

    def test_result_byte_order_and_sign_extension(self):
        self.assertEqual(encode_results([64, -56, 0, 50176]),
                         [0x40, 0, 0, 0xc8, 0xff, 0xff, 0, 0, 0, 0, 0xc4, 0])
        self.assertEqual(encode_results([-56], 17), [0xc8, 0xff, 0xff])
        self.assertEqual(encode_results([192], 8), [0xc0])

    def test_relu_signed_boundaries(self):
        self.assertEqual([relu(v) for v in [-524288, -56, -1, 0, 1, 524287]],
                         [0, 0, 0, 0, 1, 524287])

    def test_relu_after_completed_dense_layer(self):
        rows = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-1, 2, -3]]
        self.assertEqual([relu(v) for v in dense_layer([2, -3, 4], rows)], [2, 0, 4, 0])
        # Rectifying partial sums would incorrectly discard the first product -8.
        self.assertEqual(relu(dot_product([-4, 5], [2, 2])), 2)

    def test_bias_addition_and_wrap(self):
        self.assertEqual(dot_product([2, -3], [4, 5], bias=10), 3)
        self.assertEqual(dense_layer([0], [[1], [2]], biases=[-123, 456]), [-123, 456])
        self.assertEqual(dot_product([1], [1], bias=524287), -524288)
        self.assertEqual(dot_product([1], [-1], bias=-524288), 524287)
        with self.assertRaises(ValueError):
            dense_layer([1], [[1]], biases=[])
        with self.assertRaises(ValueError):
            dot_product([1], [1], bias=524288)
