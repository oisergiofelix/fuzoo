#!/usr/bin/env python3
"""Recomprime PNGs sem perda, só com a biblioteca padrão do Python.

- RGBA 8 bits → paleta (com tRNS) quando há até 256 cores, ou RGB sem alfa
  quando tudo é opaco; paletas pequenas usam 1, 2 ou 4 bits por pixel.
- Testa filtros por linha (fixos e adaptativo) e estratégias do zlib; fica com
  o menor resultado.
- Mantém só IHDR, sRGB, PLTE, tRNS, IDAT e IEND (sai o eXIf).
- Confere que os pixels decodificados são idênticos antes de gravar.

Uso: python3 -I tools/png-shrink.py arquivo.png [...]
"""
import struct
import sys
import zlib

SIG = b"\x89PNG\r\n\x1a\n"


def chunks(data):
    i = 8
    while i < len(data):
        n, kind = struct.unpack(">I4s", data[i:i + 8])
        yield kind, data[i + 8:i + 8 + n]
        i += 12 + n


def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if pa <= pb and pa <= pc else b if pb <= pc else c


def unfilter(raw, width, height, bpp, rowbytes):
    out, prev, i = [], bytearray(rowbytes), 0
    for _ in range(height):
        f, line = raw[i], bytearray(raw[i + 1:i + 1 + rowbytes])
        i += 1 + rowbytes
        for x in range(rowbytes):
            a = line[x - bpp] if x >= bpp else 0
            b, c = prev[x], prev[x - bpp] if x >= bpp else 0
            line[x] = (line[x] + (0, a, b, (a + b) >> 1, paeth(a, b, c))[f]) & 255
        out.append(bytes(line))
        prev = line
    return out


def filter_row(f, line, prev, bpp):
    if f == 0:
        return bytes(line)
    res = bytearray(len(line))
    for x in range(len(line)):
        a = line[x - bpp] if x >= bpp else 0
        b, c = prev[x], prev[x - bpp] if x >= bpp else 0
        res[x] = (line[x] - (0, a, b, (a + b) >> 1, paeth(a, b, c))[f]) & 255
    return bytes(res)


def decode(data):
    """Devolve (largura, altura, lista de pixels RGBA)."""
    ihdr = idat = plte = trns = None
    idat = b""
    for kind, body in chunks(data):
        if kind == b"IHDR":
            ihdr = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        elif kind == b"PLTE":
            plte = body
        elif kind == b"tRNS":
            trns = body
    w, h, depth, ctype, _, _, interlace = ihdr
    assert interlace == 0, "PNG entrelaçado não suportado"
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ctype]
    bits = depth * channels
    rowbytes = (w * bits + 7) // 8
    rows = unfilter(zlib.decompress(idat), w, h, max(1, bits // 8), rowbytes)
    px = []
    for line in rows:
        if ctype == 6 and depth == 8:
            px += [tuple(line[x * 4:x * 4 + 4]) for x in range(w)]
        elif ctype == 2 and depth == 8:
            px += [tuple(line[x * 3:x * 3 + 3]) + (255,) for x in range(w)]
        elif ctype == 3:
            per = 8 // depth
            for x in range(w):
                v = (line[x // per] >> (8 - depth * (x % per + 1))) & ((1 << depth) - 1)
                alpha = trns[v] if trns and v < len(trns) else 255
                px.append(tuple(plte[v * 3:v * 3 + 3]) + (alpha,))
        else:
            raise SystemExit(f"tipo de cor {ctype}/{depth} não suportado")
    return w, h, px


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)


def candidates(w, h, px):
    """Gera (ihdr, plte, trns, linhas sem filtro, bpp do filtro)."""
    colors = sorted(set(px), key=lambda c: (c[3], c))  # transparentes primeiro: tRNS menor
    if len(colors) <= 256:
        index = {c: i for i, c in enumerate(colors)}
        depth = 1 if len(colors) <= 2 else 2 if len(colors) <= 4 else 4 if len(colors) <= 16 else 8
        per = 8 // depth
        rows = []
        for y in range(h):
            line = bytearray((w * depth + 7) // 8)
            for x in range(w):
                line[x // per] |= index[px[y * w + x]] << (8 - depth * (x % per + 1))
            rows.append(bytes(line))
        plte = b"".join(bytes(c[:3]) for c in colors)
        alphas = [c[3] for c in colors]
        while alphas and alphas[-1] == 255:
            alphas.pop()
        yield struct.pack(">IIBBBBB", w, h, depth, 3, 0, 0, 0), plte, bytes(alphas), rows, 1
    if all(p[3] == 255 for p in px):
        rows = [b"".join(bytes(p[:3]) for p in px[y * w:(y + 1) * w]) for y in range(h)]
        yield struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0), None, None, rows, 3
    rows = [b"".join(bytes(p) for p in px[y * w:(y + 1) * w]) for y in range(h)]
    yield struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0), None, None, rows, 4


def filtered(rows, bpp, mode):
    out, prev = bytearray(), bytes(len(rows[0]))
    for line in rows:
        if mode == "adaptive":
            options = [filter_row(f, line, prev, bpp) for f in range(5)]
            f = min(range(5), key=lambda k: sum(v if v < 128 else 256 - v for v in options[k]))
            out += bytes([f]) + options[f]
        else:
            out += bytes([mode]) + filter_row(mode, line, prev, bpp)
        prev = line
    return bytes(out)


def best_idat(rows, bpp):
    best = None
    for mode in (0, 1, 2, 3, 4, "adaptive"):
        raw = filtered(rows, bpp, mode)
        for strategy in (zlib.Z_DEFAULT_STRATEGY, zlib.Z_FILTERED):
            c = zlib.compressobj(9, zlib.DEFLATED, 15, 9, strategy)
            data = c.compress(raw) + c.flush()
            if best is None or len(data) < len(best):
                best = data
    return best


def shrink(path):
    original = open(path, "rb").read()
    assert original[:8] == SIG, f"{path}: não é PNG"
    srgb = next((body for kind, body in chunks(original) if kind == b"sRGB"), None)
    w, h, px = decode(original)
    best = None
    for ihdr, plte, trns, rows, bpp in candidates(w, h, px):
        out = SIG + chunk(b"IHDR", ihdr)
        if srgb is not None:
            out += chunk(b"sRGB", srgb)
        if plte:
            out += chunk(b"PLTE", plte)
        if trns:
            out += chunk(b"tRNS", trns)
        out += chunk(b"IDAT", best_idat(rows, bpp)) + chunk(b"IEND", b"")
        if best is None or len(out) < len(best):
            best = out
    assert decode(best)[2] == px, f"{path}: pixels mudaram"
    if len(best) < len(original):
        open(path, "wb").write(best)
    print(f"{path}: {len(original)} → {min(len(best), len(original))} bytes")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        shrink(p)
