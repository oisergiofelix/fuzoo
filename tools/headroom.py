#!/usr/bin/env python3
"""Mostra quanto falta para cada binário perder ou ganhar uma página.

Num Mach-O, segmentos ocupam páginas inteiras (16 KB no arm64, 4 KB no x86_64),
e num binário universal a fatia arm64 começa no próximo múltiplo de 16 KB depois
da x86_64. Cortar bytes só encolhe o arquivo quando cruza um desses limites;
crescer alguns bytes pode custar uma página inteira. Este relatório diz onde
estão as margens.

Uso: python3 -I tools/headroom.py binário [...]
"""
import struct
import sys

PAGE = {0x01000007: 4096, 0x0100000C: 16384}
NAME = {0x01000007: "x86_64", 0x0100000C: "arm64"}


def segments(m):
    ncmds, sizeofcmds = struct.unpack_from("<II", m, 16)
    off, out = 32, []
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", m, off)
        if cmd == 0x19:
            name = m[off + 8:off + 24].rstrip(b"\0").decode()
            fileoff, filesize = struct.unpack_from("<QQ", m, off + 40)
            nsects = struct.unpack_from("<I", m, off + 64)[0]
            # O linker encosta as seções de __TEXT no fim do segmento; por isso
            # o uso é a soma (cabeçalho + seções), não onde a última termina.
            used = 32 + sizeofcmds if name == "__TEXT" else 0
            for i in range(nsects):
                s = off + 72 + 80 * i
                sz, align = struct.unpack_from("<QxxxxI", m, s + 40)
                flags = struct.unpack_from("<I", m, s + 64)[0]
                if flags & 0xFF not in (1, 0xC, 0x12):  # zerofill não ocupa arquivo
                    used = ((used + (1 << align) - 1) & ~((1 << align) - 1)) + sz
            out.append((name, fileoff, filesize, used))
        off += size
    return out


def report(path):
    data = open(path, "rb").read()
    print(f"{path}: {len(data)} bytes")
    slices = []
    if struct.unpack_from(">I", data, 0)[0] == 0xCAFEBABE:
        for i in range(struct.unpack_from(">I", data, 4)[0]):
            cpu, _, offset, size, _ = struct.unpack_from(">iiIII", data, 8 + 20 * i)
            slices.append((cpu, offset, size))
    else:
        slices.append((struct.unpack_from("<i", data, 4)[0], 0, len(data)))
    for n, (cpu, offset, size) in enumerate(slices):
        page = PAGE[cpu]
        print(f"  {NAME[cpu]}: offset {offset}, {size} bytes")
        for name, fileoff, filesize, used in segments(data[offset:offset + size]):
            if name in ("__PAGEZERO", "__LINKEDIT"):
                continue
            print(f"    {name:7} {used:6} de {filesize:6}: folga {filesize - used:5} bytes; "
                  f"{used - (filesize - page):5} a cortar para tirar uma página")
        if n + 1 < len(slices):
            nxt = PAGE.get(slices[n + 1][0], 16384)
            end = offset + size
            print(f"    fim da fatia em {end}: folga {slices[n + 1][1] - end} bytes até a próxima; "
                  f"{end - (slices[n + 1][1] - nxt)} a cortar para adiantá-la {nxt // 1024} KB")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        report(p)
