#!/usr/bin/env python3
"""Monta um .icns mínimo a partir das referências do brand.m (~4 KB em vez de ~45 KB).

Três técnicas, medidas contra a referência em cada tamanho de exibição:
- Paleta fixa: as cores da marca (transparente, creme, tinta, laranja) mais
  misturas entre pares em N degraus; cada pixel vai para a cor mais próxima
  (RGBA pré-multiplicado). Só a borda antisserrilhada perde precisão.
- PNG indexado com 4 bits por pixel quando cabe, filtros e zlib escolhidos
  pelo menor resultado.
- Só cinco imagens: 16, 32, 64, 128 e 512 px. O sistema escolhe pela
  quantidade de pixels e reduz a maior; 256 e 1024 saem da de 512. Os
  tamanhos pequenos ficam nativos, porque reduzir de 512 borra a 16 px.

Qualidade (PSNR, pior caso / média nos 10 casos 16–512 pt × 1x/2x): 33 / 40 dB.

Uso: python3 -I tools/icns-snap.py pasta.iconset saida.icns
"""
import importlib.util
import os
import struct
import sys
import zlib

_spec = importlib.util.spec_from_file_location("ps", os.path.join(os.path.dirname(__file__), "png-shrink.py"))
ps = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ps)

# (arquivo de referência, tipo icns, degraus da paleta), do menor para o maior
RECIPE = [
    ("icon_16x16.png", b"icp4", 12),
    ("icon_32x32.png", b"icp5", 8),
    ("icon_32x32@2x.png", b"ic12", 8),
    ("icon_128x128.png", b"ic07", 8),
    ("icon_512x512.png", b"ic09", 4),
]
CREAM, INK, ACCENT = (245, 241, 232), (26, 26, 26), (255, 90, 31)


def palette(levels):
    pal = [(0, 0, 0, 0), CREAM + (255,), INK + (255,), ACCENT + (255,)]
    for a, b in [(None, CREAM), (CREAM, INK), (CREAM, ACCENT), (INK, ACCENT), (None, INK), (None, ACCENT)]:
        for k in range(1, levels):
            t = k / levels
            if a is None:  # transparente → cor: mesma cor, alfa parcial
                pal.append(b + (round(255 * t),))
            else:
                pal.append(tuple(round(a[i] * (1 - t) + b[i] * t) for i in range(3)) + (255,))
    return pal


def premul(c):
    a = c[3] / 255
    return (c[0] * a, c[1] * a, c[2] * a, c[3])


def snap(px, levels):
    pal = palette(levels)
    ppal = [premul(c) for c in pal]
    cache, out = {}, []
    for p in px:
        q = cache.get(p)
        if q is None:
            pp = premul(p)
            q = cache[p] = min(range(len(pal)), key=lambda i: sum((pp[j] - ppal[i][j]) ** 2 for j in range(4)))
        out.append(q)
    used = sorted(set(out), key=lambda i: pal[i][3])  # alfas parciais primeiro: tRNS mais curto
    remap = {o: n for n, o in enumerate(used)}
    return [pal[i] for i in used], [remap[i] for i in out]


def encode(w, h, colors, idx):
    n = len(colors)
    minimal = 1 if n <= 2 else 2 if n <= 4 else 4 if n <= 16 else 8
    best = None
    for depth in sorted({minimal, 8}):
        per = 8 // depth
        rows = []
        for y in range(h):
            line = bytearray((w * depth + 7) // 8)
            for x in range(w):
                line[x // per] |= idx[y * w + x] << (8 - depth * (x % per + 1))
            rows.append(bytes(line))
        for mode in (0, 2, 1):
            raw = ps.filtered(rows, 1, mode)
            for strategy in (zlib.Z_DEFAULT_STRATEGY, zlib.Z_FILTERED, zlib.Z_RLE):
                c = zlib.compressobj(9, zlib.DEFLATED, 15, 9, strategy)
                d = c.compress(raw) + c.flush()
                if best is None or len(d) < len(best[1]):
                    best = (depth, d)
    depth, data = best
    alphas = [c[3] for c in colors]
    while alphas and alphas[-1] == 255:
        alphas.pop()
    out = ps.SIG + ps.chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, 3, 0, 0, 0))
    out += ps.chunk(b"PLTE", b"".join(bytes(c[:3]) for c in colors))
    if alphas:
        out += ps.chunk(b"tRNS", bytes(alphas))
    return out + ps.chunk(b"IDAT", data) + ps.chunk(b"IEND", b"")


def main(iconset, output):
    body = b""
    for name, kind, levels in RECIPE:
        w, h, px = ps.decode(open(os.path.join(iconset, name), "rb").read())
        png = encode(w, h, *snap(px, levels))
        body += kind + struct.pack(">I", len(png) + 8) + png
    open(output, "wb").write(b"icns" + struct.pack(">I", len(body) + 8) + body)
    print(f"{output}: {len(body) + 8} bytes")


if __name__ == "__main__":
    main(*sys.argv[1:3])
