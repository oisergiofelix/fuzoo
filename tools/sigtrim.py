#!/usr/bin/env python3
"""Corta os zeros que o codesign reserva no fim de cada assinatura ad-hoc.

O codesign reserva ~18 KB por fatia para uma assinatura CMS completa; uma
assinatura ad-hoc usa ~1 KB. A área da assinatura não entra nos hashes, então
basta encolher LC_CODE_SIGNATURE e __LINKEDIT, recalcular os hashes das páginas
(só a página 0 muda: é onde estão esses tamanhos) e truncar a fatia.

Também remonta o binário universal com a fatia x86_64 alinhada em 4 KB (páginas
do Intel) e a arm64 em 16 KB.

Só para assinatura ad-hoc: numa assinatura Developer ID o CMS assina o
CodeDirectory, e mudar um hash a invalidaria. O script recusa nesse caso.

Uso: python3 -I tools/sigtrim.py binário [...]
"""
import hashlib
import struct
import sys

LC_SEGMENT_64, LC_CODE_SIGNATURE = 0x19, 0x1D
CSMAGIC_CODEDIRECTORY, CSMAGIC_BLOBWRAPPER = 0xFADE0C02, 0xFADE0B01
CS_ADHOC = 0x2
HASHES = {1: hashlib.sha1, 2: hashlib.sha256, 3: lambda b: hashlib.sha256(b), 4: hashlib.sha384}
CPU_X86_64, CPU_ARM64 = 0x01000007, 0x0100000C


def trim_slice(macho):
    m = bytearray(macho)
    magic, cputype, _, _, ncmds, _, _ = struct.unpack_from("<IiiIIII", m, 0)
    assert magic == 0xFEEDFACF, "só Mach-O 64 bits"
    off, linkedit, sig = 32, None, None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", m, off)
        if cmd == LC_SEGMENT_64 and m[off + 8:off + 24].rstrip(b"\0") == b"__LINKEDIT":
            linkedit = off
        elif cmd == LC_CODE_SIGNATURE:
            sig = off
        off += size
    if sig is None:
        return bytes(m)
    dataoff, datasize = struct.unpack_from("<II", m, sig + 8)
    length, count = struct.unpack_from(">II", m, dataoff + 4)
    cds = []
    for i in range(count):
        _, boff = struct.unpack_from(">II", m, dataoff + 12 + 8 * i)
        bmagic, blen = struct.unpack_from(">II", m, dataoff + boff)
        if bmagic == CSMAGIC_CODEDIRECTORY:
            cds.append(dataoff + boff)
        elif bmagic == CSMAGIC_BLOBWRAPPER and blen > 8:
            raise SystemExit("assinatura com CMS (não ad-hoc): não pode ser cortada")
    newsize = (length + 15) & ~15
    if newsize >= datasize:
        return bytes(m)

    # __LINKEDIT termina no fim da assinatura.
    fileoff, filesize = struct.unpack_from("<QQ", m, linkedit + 40)
    assert fileoff + filesize == dataoff + datasize, "a assinatura precisa ser o fim de __LINKEDIT"
    struct.pack_into("<I", m, sig + 12, newsize)
    struct.pack_into("<Q", m, linkedit + 48, dataoff + newsize - fileoff)

    # Recalcula os hashes de página de cada CodeDirectory.
    for cd in cds:
        (_, _, _, flags, hash_off, _, _, n_code, code_limit, hash_size, hash_type, _, page_log) = \
            struct.unpack_from(">IIIIIIIIIBBBB", m, cd)
        assert flags & CS_ADHOC, "só assinaturas ad-hoc"
        page = 1 << page_log
        h = HASHES[hash_type]
        for i in range(n_code):
            chunk = bytes(m[i * page:min((i + 1) * page, code_limit)])
            m[cd + hash_off + i * hash_size:cd + hash_off + (i + 1) * hash_size] = h(chunk).digest()[:hash_size]
    return bytes(m[:dataoff + newsize])


def main(path):
    data = open(path, "rb").read()
    before = len(data)
    if struct.unpack_from(">I", data, 0)[0] == 0xCAFEBABE:
        n = struct.unpack_from(">I", data, 4)[0]
        archs = []
        for i in range(n):
            cputype, subtype, offset, size, _ = struct.unpack_from(">iiIII", data, 8 + 20 * i)
            archs.append((cputype, subtype, trim_slice(data[offset:offset + size])))
        # x86_64 primeiro, em 4 KB; arm64 em 16 KB.
        archs.sort(key=lambda a: a[0] != CPU_X86_64)
        header, body, pos = struct.pack(">II", 0xCAFEBABE, len(archs)), b"", 0
        aligns = [12 if a[0] == CPU_X86_64 else 14 for a in archs]
        pos = 8 + 20 * len(archs)
        offsets = []
        for (cputype, subtype, slice_), align in zip(archs, aligns):
            pos = (pos + (1 << align) - 1) & ~((1 << align) - 1)
            offsets.append(pos)
            pos += len(slice_)
        for (cputype, subtype, slice_), align, offset in zip(archs, aligns, offsets):
            header += struct.pack(">iiIII", cputype, subtype, offset, len(slice_), align)
        out = bytearray(pos)
        out[:len(header)] = header
        for (_, _, slice_), offset in zip(archs, offsets):
            out[offset:offset + len(slice_)] = slice_
        data = bytes(out)
    else:
        data = trim_slice(data)
    open(path, "wb").write(data)
    print(f"{path}: {before} → {len(data)} bytes")


if __name__ == "__main__":
    for p in sys.argv[1:]:
        main(p)
