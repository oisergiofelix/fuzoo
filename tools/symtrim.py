#!/usr/bin/env python3
"""Tira a tabela de símbolos que sobra depois do strip, antes de assinar.

Com chained fixups (macOS 12+), o dyld liga os imports pela própria tabela de
LC_DYLD_CHAINED_FIXUPS e não lê LC_SYMTAB nem a tabela de símbolos indiretos.
O strip mantém os símbolos importados ali, então eles só servem a ferramentas
de depuração (nm, otool, symbolicação de crash). Como __LINKEDIT fica no fim da
fatia, cada byte cortado aqui é um byte a menos no arquivo.

Roda depois do strip e antes do codesign: remove também a assinatura do linker,
que seria refeita de qualquer forma.

Uso: python3 -I tools/symtrim.py binário [...]
"""
import struct
import sys

LC_SYMTAB, LC_DYSYMTAB, LC_SEGMENT_64, LC_CODE_SIGNATURE = 0x2, 0xB, 0x19, 0x1D
LC_DYLD_CHAINED_FIXUPS, LC_DYLD_EXPORTS_TRIE = 0x80000034, 0x80000033
LC_FUNCTION_STARTS, LC_DATA_IN_CODE = 0x26, 0x29


def trim_slice(macho):
    m = bytearray(macho)
    magic, _, _, _, ncmds, sizeofcmds, _ = struct.unpack_from("<IiiIIII", m, 0)
    assert magic == 0xFEEDFACF, "só Mach-O 64 bits"
    off, cmds = 32, {}
    linkedit = None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", m, off)
        if cmd == LC_SEGMENT_64 and m[off + 8:off + 24].rstrip(b"\0") == b"__LINKEDIT":
            linkedit = off
        cmds.setdefault(cmd, (off, size))
        off += size
    if LC_DYLD_CHAINED_FIXUPS not in cmds:
        raise SystemExit("sem chained fixups: a tabela de símbolos ainda é necessária")

    # O que o dyld usa e precisa ficar: fixups, exports, e o que mais houver.
    keep_end = 0
    for cmd in (LC_DYLD_CHAINED_FIXUPS, LC_DYLD_EXPORTS_TRIE, LC_FUNCTION_STARTS, LC_DATA_IN_CODE):
        if cmd in cmds:
            o, _ = cmds[cmd]
            dataoff, datasize = struct.unpack_from("<II", m, o + 8)
            keep_end = max(keep_end, dataoff + datasize)
    keep_end = (keep_end + 7) & ~7

    symoff = struct.unpack_from("<I", m, cmds[LC_SYMTAB][0] + 8)[0] if LC_SYMTAB in cmds else keep_end
    assert symoff >= keep_end - 7, "tabela de símbolos fora do fim de __LINKEDIT"
    if LC_SYMTAB in cmds:
        o, _ = cmds[LC_SYMTAB]
        struct.pack_into("<IIII", m, o + 8, 0, 0, 0, 0)
    if LC_DYSYMTAB in cmds:
        o, size = cmds[LC_DYSYMTAB]
        m[o + 8:o + size] = bytes(size - 8)

    # Sem assinatura do linker: o load command sai e o espaço vira zeros.
    if LC_CODE_SIGNATURE in cmds:
        o, size = cmds[LC_CODE_SIGNATURE]
        last = 32 + sizeofcmds
        m[o:last - size] = m[o + size:last]
        m[last - size:last] = bytes(size)
        struct.pack_into("<II", m, 16, ncmds - 1, sizeofcmds - size)
        if linkedit > o:
            linkedit -= size

    fileoff = struct.unpack_from("<Q", m, linkedit + 40)[0]
    struct.pack_into("<Q", m, linkedit + 48, keep_end - fileoff)
    return bytes(m[:keep_end])


def main(path):
    data = open(path, "rb").read()
    before = len(data)
    if struct.unpack_from(">I", data, 0)[0] == 0xCAFEBABE:
        n = struct.unpack_from(">I", data, 4)[0]
        archs = []
        for i in range(n):
            cputype, subtype, offset, size, align = struct.unpack_from(">iiIII", data, 8 + 20 * i)
            archs.append((cputype, subtype, align, trim_slice(data[offset:offset + size])))
        pos = 8 + 20 * n
        header, placed = struct.pack(">II", 0xCAFEBABE, n), []
        for cputype, subtype, align, slice_ in archs:
            pos = (pos + (1 << align) - 1) & ~((1 << align) - 1)
            header += struct.pack(">iiIII", cputype, subtype, pos, len(slice_), align)
            placed.append((pos, slice_))
            pos += len(slice_)
        out = bytearray(pos)
        out[:len(header)] = header
        for offset, slice_ in placed:
            out[offset:offset + len(slice_)] = slice_
        data = bytes(out)
    else:
        data = trim_slice(data)
    open(path, "wb").write(data)
    print(f"{path}: {before} → {len(data)} bytes")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        main(p)
