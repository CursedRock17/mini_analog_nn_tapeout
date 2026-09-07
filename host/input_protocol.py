"""Host-side preprocessing and packet format; no external dependencies.

Training must use the same pixel mapping. Transport timing is documented in
../docs/input_protocol.md; tuples returned here are (command_flag, byte_value).
"""
START = 0x01
CLEAR_ERROR = 0x02
START_BIASED = 0x03
START_RELU = 0x05
START_BIASED_RELU = 0x07


def quantize_image_u8(image):
    """Flatten a rectangular image row-major and map 0..255 to signed -8..7.

q = round(15*p/255) - 8, using integer nearest rounding. This centers the
image: black is -8, white is 7. It is NOT unsigned 0..15 reinterpretation.
"""
    rows = [list(row) for row in image]
    if not rows or not rows[0] or any(len(row) != len(rows[0]) for row in rows):
        raise ValueError("image must be a nonempty rectangle")
    pixels = [pixel for row in rows for pixel in row]
    if any(not isinstance(pixel, int) or not 0 <= pixel <= 255 for pixel in pixels):
        raise ValueError("pixels must be integers in 0..255")
    return [(pixel * 15 + 127) // 255 - 8 for pixel in pixels]


def encode_job(activations, weight_rows, biases=None, *, apply_relu=False):
    """Encode one to four neurons with optional signed 20-bit biases and ReLU.

    Biases use the product scale, one per weight row. Unused lanes have zero
    weights and biases; discard their results. Omit biases for zero-bias START.
    apply_relu clamps completed signed sums to zero without changing their scale.
    """
    activations = list(activations)
    rows = [list(row) for row in weight_rows]
    if not activations or not 1 <= len(rows) <= 4:
        raise ValueError("require a nonempty vector and one to four weight rows")
    if any(len(row) != len(activations) for row in rows):
        raise ValueError("every weight row must match the activation count")
    values = activations + [w for row in rows for w in row]
    if any(not isinstance(value, int) or not -8 <= value <= 7 for value in values):
        raise ValueError("operands must be signed 4-bit integers")
    if biases is not None:
        biases = list(biases)
        if len(biases) != len(rows) or any(not isinstance(b, int) or not -(1 << 19) <= b < (1 << 19) for b in biases):
            raise ValueError("require one signed 20-bit bias per weight row")
        biases.extend([0] * (4 - len(rows)))
    rows.extend([[0] * len(activations) for _ in range(4 - len(rows))])
    if apply_relu:
        command = START_BIASED_RELU if biases is not None else START_RELU
    else:
        command = START_BIASED if biases is not None else START
    transfers = [(1, command)]
    if biases is not None:
        for bias in biases:
            transfers.extend((0, byte) for byte in bias.to_bytes(3, "little", signed=True))
    for index, a in enumerate(activations):
        header = (a & 15) | (0x10 if index == len(activations) - 1 else 0)
        transfers.extend([(0, header), (0, (rows[0][index] & 15) | ((rows[1][index] & 15) << 4)),
                          (0, (rows[2][index] & 15) | ((rows[3][index] & 15) << 4))])
    return transfers


def decode_results(data):
    """Decode the engine's four sign-extended 20-bit results (twelve bytes)."""
    data = bytes(data)
    if len(data) != 12:
        raise ValueError("expected exactly twelve result bytes")
    values = [int.from_bytes(data[i:i + 3], "little", signed=True) for i in range(0, 12, 3)]
    if any(not -(1 << 19) <= value < (1 << 19) for value in values):
        raise ValueError("invalid 20-bit sign extension")
    return values
