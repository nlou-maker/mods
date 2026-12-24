"""Recover a transparent PNG from two renders of the same image:
one on a white background and one on a black background.
alpha = 1 - (white - black)/255 ; color = black / alpha
Usage: python3 -I matte.py white.png black.png out.png
"""
import sys, zlib, struct


def read_png(path):
    d = open(path, 'rb').read()
    assert d[:8] == b'\x89PNG\r\n\x1a\n'
    i, idat = 8, b''
    while i < len(d):
        l = struct.unpack('>I', d[i:i + 4])[0]
        t, c = d[i + 4:i + 8], d[i + 8:i + 8 + l]
        if t == b'IHDR':
            w, h, bd, ct = struct.unpack('>IIBB', c[:10])
            assert bd == 8 and ct in (2, 6), (bd, ct)
        elif t == b'IDAT':
            idat += c
        i += 12 + l
    bpp = 4 if ct == 6 else 3
    raw = zlib.decompress(idat)
    stride = w * bpp
    out = bytearray(h * stride)
    prev = bytearray(stride)
    p = 0
    for y in range(h):
        f = raw[p]; p += 1
        line = bytearray(raw[p:p + stride]); p += stride
        if f == 1:
            for x in range(bpp, stride):
                line[x] = (line[x] + line[x - bpp]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x - bpp] if x >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        out[y * stride:(y + 1) * stride] = line
        prev = line
    return w, h, bpp, out


def write_png(path, w, h, rgba):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw += rgba[y * w * 4:(y + 1) * w * 4]

    def chunk(t, c):
        return struct.pack('>I', len(c)) + t + c + struct.pack('>I', zlib.crc32(t + c) & 0xffffffff)

    with open(path, 'wb') as f:
        f.write(b'\x89PNG\r\n\x1a\n')
        f.write(chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)))
        f.write(chunk(b'IDAT', zlib.compress(bytes(raw), 9)))
        f.write(chunk(b'IEND', b''))


w1, h1, b1, W = read_png(sys.argv[1])
w2, h2, b2, B = read_png(sys.argv[2])
assert (w1, h1) == (w2, h2)
out = bytearray(w1 * h1 * 4)
for i in range(w1 * h1):
    wi, bi = i * b1, i * b2
    diff = max(W[wi] - B[bi], W[wi + 1] - B[bi + 1], W[wi + 2] - B[bi + 2], 0)
    a = 255 - diff
    o = i * 4
    if a > 0:
        out[o] = min(255, B[bi] * 255 // a)
        out[o + 1] = min(255, B[bi + 1] * 255 // a)
        out[o + 2] = min(255, B[bi + 2] * 255 // a)
    out[o + 3] = a
write_png(sys.argv[3], w1, h1, out)
print('wrote', sys.argv[3], w1, 'x', h1)
