"""Functional integer contract, independent of RTL scheduling and implementation.

Inputs are already quantized signed integers, not raw unsigned image pixels.
Products are exact; the final sum including optional bias wraps to accumulator
width. Requantization and saturation are not implemented yet. ReLU is modelled separately.
"""


def wrap_signed(value, width):
    """Interpret the low ``width`` bits as a two's-complement integer."""
    if width < 1:
        raise ValueError("width must be positive")
    midpoint = 1 << (width - 1)
    return (value + midpoint) % (1 << width) - midpoint


def dot_product(activations, weights, data_width=4, acc_width=20, bias=0):
    """Compute a whole dot product without modelling clocks or registers."""
    if data_width < 1 or acc_width < 2 * data_width:
        raise ValueError("require data_width >= 1 and acc_width >= 2 * data_width")
    activations, weights = tuple(activations), tuple(weights)
    if len(activations) != len(weights):
        raise ValueError("operand vectors must have the same length")
    lower, upper = -(1 << (data_width - 1)), (1 << (data_width - 1)) - 1
    if any(value < lower or value > upper for value in activations + weights):
        raise ValueError("operand outside signed data_width range")
    if not -(1 << (acc_width - 1)) <= bias < (1 << (acc_width - 1)):
        raise ValueError("bias outside signed accumulator range")
    return wrap_signed(sum(a * w for a, w in zip(activations, weights)) + bias, acc_width)


def dense_layer(activations, weight_rows, data_width=4, acc_width=20, biases=None):
    """One independent dot product per output neuron, including bias, before activation."""
    activations = tuple(activations)
    rows = list(weight_rows)
    biases = [0] * len(rows) if biases is None else list(biases)
    if len(biases) != len(rows):
        raise ValueError("require one bias per output neuron")
    return [dot_product(activations, row, data_width, acc_width, bias) for row, bias in zip(rows, biases)]


def encode_results(results, acc_width=20):
    """Lane-order, little-endian signed bytes, sign extended to whole bytes."""
    output = []
    for result in results:
        value = wrap_signed(result, acc_width)
        output.extend(value.to_bytes((acc_width + 7) // 8, "little", signed=True))
    return output


def relu(value):
    """Rectify an already interpreted signed integer without changing its scale."""
    return max(0, value)
