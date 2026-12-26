"""Pure-Python base64 helpers available in bare JavaScriptCore."""
_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def _bytes(value):
    if isinstance(value, str):
        return value.encode("latin-1")
    if isinstance(value, bytes):
        return value
    return bytes(value)


def b64encode(data, altchars=None):
    raw = _bytes(data)
    out = []
    index = 0
    while index < len(raw):
        first = raw[index]
        second = raw[index + 1] if index + 1 < len(raw) else 0
        third = raw[index + 2] if index + 2 < len(raw) else 0
        out.append(_ALPHABET[first >> 2])
        out.append(_ALPHABET[((first & 3) << 4) | (second >> 4)])
        out.append(_ALPHABET[((second & 15) << 2) | (third >> 6)] if index + 1 < len(raw) else "=")
        out.append(_ALPHABET[third & 63] if index + 2 < len(raw) else "=")
        index += 3
    result = "".join(out)
    if altchars:
        alt = altchars.decode("latin-1") if isinstance(altchars, bytes) else str(altchars)
        result = result.replace("+", alt[0]).replace("/", alt[1])
    return result.encode("latin-1")


def b64decode(data, altchars=None, validate=False):
    text = data.decode("latin-1") if isinstance(data, bytes) else str(data)
    if altchars:
        alt = altchars.decode("latin-1") if isinstance(altchars, bytes) else str(altchars)
        text = text.replace(alt[0], "+").replace(alt[1], "/")
    text = "".join(ch for ch in text if ch not in " \t\r\n")
    if len(text) % 4:
        text += "=" * (4 - len(text) % 4)
    out = bytearray()
    index = 0
    while index < len(text):
        chunk = text[index:index + 4]
        if len(chunk) < 4:
            raise ValueError("Invalid base64 input")
        values = []
        for position, char in enumerate(chunk):
            if char == "=":
                values.append(0)
            else:
                position_in_alphabet = _ALPHABET.find(char)
                if position_in_alphabet < 0:
                    raise ValueError("Invalid base64 input")
                values.append(position_in_alphabet)
        out.append((values[0] << 2) | (values[1] >> 4))
        if chunk[2] != "=":
            out.append(((values[1] & 15) << 4) | (values[2] >> 2))
        if chunk[3] != "=":
            out.append(((values[2] & 3) << 6) | values[3])
        index += 4
    return bytes(out)


def urlsafe_b64encode(data):
    return b64encode(data, b"-_")


def urlsafe_b64decode(data):
    text = data.decode("latin-1") if isinstance(data, bytes) else str(data)
    return b64decode(text.replace("-", "+").replace("_", "/"))


def encodebytes(data):
    return b64encode(data) + b"\n"


def decodebytes(data):
    return b64decode(data)
