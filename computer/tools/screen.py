"""Записать ровно один необработанный кадр RGBA от устройства Peka."""

import hashlib
import struct
import zlib

from paths import BUILD

FRAME_HASHES = {
    "boot": "d3c44f5afc3971130235f9c02d88100699192c42a0144b36c9c3e6686afcd566",
    "island": "d87489b666b3f422ec3981aef939a84e623e2132849efe6f715127533a90eca4",
}


def check_frames(name, scene="boot"):
    stream = (BUILD / f"{name}.bin").read_bytes()
    digest = hashlib.sha256(stream).hexdigest()
    if digest != FRAME_HASHES[scene]:
        raise SystemExit(
            f"Контрольная сумма кадров расходится с эталоном C, получено {digest}"
        )
    write_png(BUILD / f"{name}.png", stream[:256000])
    print(f"Три кадра совпали с нативной сборкой C, SHA-256 {digest}")


def write_png(path, data, width=320, height=200):
    if len(data) != width * height * 4:
        raise ValueError(f"Неправильный размер кадра {len(data)}")

    def chunk(tag, payload):
        return (
            struct.pack(">I", len(payload))
            + tag
            + payload
            + struct.pack(">I", zlib.crc32(tag + payload))
        )

    head = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    stride = width * 4
    rows = b"".join(b"\0" + data[i : i + stride] for i in range(0, len(data), stride))
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", head)
        + chunk(b"IDAT", zlib.compress(rows, 9))
        + chunk(b"IEND", b"")
    )
