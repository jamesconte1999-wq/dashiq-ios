# Generate a deterministic, opaque 1024px PNG using only Python's standard library.
import struct, zlib, math
from pathlib import Path
w = h = 1024
polygon = [(570,140),(235,580),(470,580),(395,900),(790,410),(555,410)]
def inside(x,y):
    c=False
    for (a,b),(d,e) in zip(polygon,polygon[1:]+polygon[:1]):
        if (b>y)!=(e>y) and x < (d-a)*(y-b)/(e-b)+a: c=not c
    return c
rows=[]
for y in range(h):
    row=bytearray([0])
    for x in range(w):
        if inside(x,y): rgb=(181,245,97)
        else:
            glow=max(0,1-math.hypot(x-530,y-510)/720)
            rgb=(int(12+8*glow),int(16+16*glow),int(22+7*glow))
        row.extend(rgb)
    rows.append(row)
def chunk(k,v): return struct.pack(">I",len(v))+k+v+struct.pack(">I",zlib.crc32(k+v)&0xffffffff)
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(b"".join(rows),9))+chunk(b"IEND",b"")
Path("DashIQ/Assets.xcassets/AppIcon.appiconset/Icon.png").write_bytes(png)
