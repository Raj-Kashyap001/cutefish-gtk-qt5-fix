#!/usr/bin/env python3
"""Replace folder/generic-document icons in a shell32.dll copy with
MacTahoe art (rendered from the installed MacTahoe icon theme).

Usage: edit_shell32_icons.py <shell32.dll> [more.dll ...]
Edits files in place (same size: PNG data padded into the original
icon slot), keeping a .bak-before-folder-icons backup next to each
DLL. Groups patched: 4 (folder), 5/20/29/31 (open folder),
1/2/3/133 (generic document -> text icon).
"""
import io, os, shutil, struct, sys
import pefile
from cairosvg import svg2png
from PIL import Image

BASE = os.path.expanduser("~/.local/share/icons/MacTahoe")
FOLDER = BASE + "/places/scalable/folder.svg"
OPEN = BASE + "/places/scalable/folder-open.svg"
DOC = BASE + "/mimes/scalable/text-x-generic.svg"
PAIRS = [(4, FOLDER), (5, OPEN), (20, OPEN), (29, OPEN), (31, OPEN),
         (1, DOC), (2, DOC), (3, DOC), (133, DOC)]

def png_for(svg, size, maxbytes):
    png = svg2png(url=svg, output_width=size, output_height=size)
    if len(png) > maxbytes:
        im = Image.open(io.BytesIO(png)).convert("RGBA")
        q = im.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
        buf = io.BytesIO(); q.save(buf, format="PNG", optimize=True)
        png = buf.getvalue()
    return png

def edit(dll):
    bak = dll + ".bak-before-folder-icons"
    if not os.path.exists(bak):
        shutil.copy(dll, bak)
    pe = pefile.PE(dll)
    raw = open(dll, "rb").read()
    groups = {}
    icons = {}
    for t in pe.DIRECTORY_ENTRY_RESOURCE.entries:
        if t.id == 14:
            for n in t.directory.entries:
                for lang in n.directory.entries:
                    de = lang.data.struct
                    off = pe.get_offset_from_rva(de.OffsetToData)
                    g = raw[off:off+de.Size]
                    count = struct.unpack_from("<H", g, 4)[0]
                    infos = []
                    for i in range(count):
                        w,h,cc,rv,pl,bc,nb,iid = struct.unpack_from("<BBBBHHIH", g, 6+i*14)
                        infos.append((iid, w or 256, h or 256, bc))
                    groups[n.id] = infos
        elif t.id == 3:
            for n in t.directory.entries:
                icons.setdefault(n.id, n.directory.entries[0])
    print(dll)
    replaced = skipped = 0
    with open(dll, "r+b") as f:
        for gid, svg in PAIRS:
            if gid not in groups:
                continue
            for iid, w, h, bc in groups[gid]:
                entry = icons[iid]
                de = entry.data.struct
                off = pe.get_offset_from_rva(de.OffsetToData)
                oldsize = de.Size
                png = png_for(svg, w, oldsize)
                if len(png) > oldsize:
                    skipped += 1
                    continue
                f.seek(off); f.write(png + b"\x00" * (oldsize - len(png)))
                replaced += 1
    print(f" done replaced={replaced} skipped={skipped}")

for path in sys.argv[1:]:
    edit(path)
