#!/usr/bin/env python3
"""Generate a Swiss/industrial macOS AppIcon.icns for Coldstart using only Python stdlib + macOS sips."""
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

W = H = 1024


def clamp(v, lo=0.0, hi=1.0):
    return lo if v < lo else (hi if v > hi else v)


def smoothstep(edge0, edge1, x):
    t = clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def sd_rounded_box(px, py, bx, by, r):
    qx = abs(px) - bx + r
    qy = abs(py) - by + r
    return math.hypot(max(qx, 0.0), max(qy, 0.0)) + min(max(qx, qy), 0.0) - r


def sd_segment(px, py, ax, ay, bx, by):
    pax, pay = px - ax, py - ay
    bax, bay = bx - ax, by - ay
    h = clamp((pax * bax + pay * bay) / (bax * bax + bay * bay))
    return math.hypot(pax - bax * h, pay - bay * h)


def write_png(path, width, height, rgba_bytes):
    def chunk(tag, data):
        return (
            struct.pack("!I", len(data))
            + tag
            + data
            + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw.extend(rgba_bytes[y * stride : (y + 1) * stride])

    ihdr = struct.pack("!IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=6)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", ihdr))
        f.write(chunk(b"IDAT", idat))
        f.write(chunk(b"IEND", b""))


def render_master_png(out_path):
    buf = bytearray(W * H * 4)
    half_box = 412.0
    corner_r = 185.0
    c1, c2, c3 = (-210.0, -110.0), (-55.0, 0.0), (-210.0, 110.0)
    u1, u2 = (15.0, 108.0), (175.0, 108.0)
    stroke = 34.0
    dot_x, dot_y, dot_r = 210.0, -185.0, 44.0

    for y in range(H):
        py = y - H / 2.0 + 0.5
        row_off = y * W * 4
        for x in range(W):
            px = x - W / 2.0 + 0.5
            d_tile = sd_rounded_box(px, py, half_box, half_box, corner_r)
            tile_alpha = 1.0 - smoothstep(-1.5, 1.5, d_tile)
            if tile_alpha <= 0.001:
                continue

            grad = clamp((py + half_box) / (2.0 * half_box))
            r, g, b = 26.0 - 12.0 * grad, 27.0 - 12.0 * grad, 30.0 - 12.0 * grad

            if -6.0 < d_tile < 0.0:
                edge = smoothstep(-5.0, -1.0, d_tile) * (1.0 - smoothstep(-1.0, 0.5, d_tile))
                rim_boost = 28.0 if py < 0 else 10.0
                r += edge * rim_boost
                g += edge * rim_boost
                b += edge * rim_boost

            d_inner = abs(sd_rounded_box(px, py, 336.0, 336.0, 120.0)) - 2.0
            inner_a = (1.0 - smoothstep(-1.0, 1.5, d_inner)) * 0.14
            r = r * (1.0 - inner_a) + 255.0 * inner_a
            g = g * (1.0 - inner_a) + 255.0 * inner_a
            b = b * (1.0 - inner_a) + 255.0 * inner_a

            d_c1 = sd_segment(px, py, c1[0], c1[1], c2[0], c2[1]) - stroke
            d_c2 = sd_segment(px, py, c2[0], c2[1], c3[0], c3[1]) - stroke
            d_u = sd_segment(px, py, u1[0], u1[1], u2[0], u2[1]) - (stroke * 0.85)
            glyph_a = 1.0 - smoothstep(-1.5, 1.5, min(d_c1, d_c2, d_u))
            if glyph_a > 0.0:
                r = r * (1.0 - glyph_a) + 245.0 * glyph_a
                g = g * (1.0 - glyph_a) + 245.0 * glyph_a
                b = b * (1.0 - glyph_a) + 242.0 * glyph_a

            d_dot = math.hypot(px - dot_x, py - dot_y) - dot_r
            if d_dot < 60.0:
                halo = clamp(1.0 - (d_dot / 60.0)) ** 2.4 * 0.28
                r = r * (1.0 - halo) + 235.0 * halo
                g = g * (1.0 - halo) + 45.0 * halo
                b = b * (1.0 - halo) + 32.0 * halo
            dot_a = 1.0 - smoothstep(-1.5, 1.5, d_dot)
            if dot_a > 0.0:
                r = r * (1.0 - dot_a) + 232.0 * dot_a
                g = g * (1.0 - dot_a) + 43.0 * dot_a
                b = b * (1.0 - dot_a) + 30.0 * dot_a

            idx = row_off + x * 4
            buf[idx] = int(clamp(r, 0, 255))
            buf[idx + 1] = int(clamp(g, 0, 255))
            buf[idx + 2] = int(clamp(b, 0, 255))
            buf[idx + 3] = int(clamp(tile_alpha * 255.0, 0, 255))

    write_png(out_path, W, H, buf)


def build_icns(out_icns):
    tmp = tempfile.mkdtemp(prefix="coldstart-icon-")
    try:
        master = os.path.join(tmp, "master.png")
        render_master_png(master)
        sizes = [
            (b"ic11", 32),
            (b"ic12", 64),
            (b"ic07", 128),
            (b"ic13", 256),
            (b"ic08", 256),
            (b"ic14", 512),
            (b"ic09", 512),
            (b"ic10", 1024),
        ]
        body = bytearray()
        for tag, px in sizes:
            if px == 1024:
                path = master
            else:
                path = os.path.join(tmp, f"{px}.png")
                if not os.path.exists(path):
                    subprocess.run(["sips", "-z", str(px), str(px), master, "--out", path], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            data = open(path, "rb").read()
            body += tag + struct.pack(">I", len(data) + 8) + data

        os.makedirs(os.path.dirname(os.path.abspath(out_icns)), exist_ok=True)
        with open(out_icns, "wb") as f:
            f.write(b"icns" + struct.pack(">I", len(body) + 8) + body)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: generate-icon.py <output.icns>")
    build_icns(sys.argv[1])
