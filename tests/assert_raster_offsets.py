#!/usr/bin/env python3

import sys
from pathlib import Path


WIDTH = 815
HEIGHT = 288
ROW_BYTES = 102
BITMAP_MARKER = b"BITMAP 0,0,102,288,0,"
PAYLOAD_BYTES = ROW_BYTES * HEIGHT


def bitmap_payload(path: str) -> bytes:
    data = Path(path).read_bytes()
    start = data.index(BITMAP_MARKER) + len(BITMAP_MARKER)
    end = start + PAYLOAD_BYTES
    assert data[end:].startswith(b"\r\nPRINT 1,1\r\n"), path
    return data[start:end]


def dot(payload: bytes, x: int, y: int) -> int:
    value = payload[y * ROW_BYTES + x // 8]
    return 1 if value & (0x80 >> (x % 8)) else 0


def assert_offset(
    baseline: bytes,
    shifted: bytes,
    x_offset: int,
    y_offset: int,
    label: str,
) -> None:
    for y in range(HEIGHT):
        source_y = y - y_offset
        for x in range(WIDTH):
            source_x = x - x_offset
            expected = 1
            if 0 <= source_x < WIDTH and 0 <= source_y < HEIGHT:
                expected = dot(baseline, source_x, source_y)
            actual = dot(shifted, x, y)
            assert actual == expected, (
                f"{label}: dot {x},{y} was {actual}, expected {expected}"
            )

        # The byte-packing padding dot must always remain white.
        assert dot(shifted, WIDTH, y) == 1, f"{label}: black padding dot"


def main() -> None:
    if len(sys.argv) != 8:
        raise SystemExit(
            "usage: assert_raster_offsets.py BASE H+ H- V+ V- PPD_DEFAULT PPD_OVERRIDE"
        )

    baseline = bitmap_payload(sys.argv[1])
    assert_offset(baseline, bitmap_payload(sys.argv[2]), 8, 0, "horizontal +1mm")
    assert_offset(baseline, bitmap_payload(sys.argv[3]), -8, 0, "horizontal -1mm")
    assert_offset(baseline, bitmap_payload(sys.argv[4]), 0, 8, "vertical +1mm")
    assert_offset(baseline, bitmap_payload(sys.argv[5]), 0, -8, "vertical -1mm")
    assert_offset(baseline, bitmap_payload(sys.argv[6]), 0, 8, "PPD vertical default")
    assert_offset(baseline, bitmap_payload(sys.argv[7]), 0, 0, "job vertical override")
    print("Raster bitmap offset tests passed.")


if __name__ == "__main__":
    main()
