#!/usr/bin/env python3
"""Build customblack.msstyles from the prefix's stock windows10 theme:
lighten every black TEXTCOLOR in the Black-scheme INIs (button text was
defined black on dark button images upstream). Edits are length-neutral
(blank lines are dropped to compensate), applied in place on a copy.

Usage: edit_msstyles.py <wineprefix>
"""
import os, pefile, re, shutil, sys

prefix = sys.argv[1]
SRC = f"{prefix}/drive_c/windows/resources/themes/windows10/windows10.msstyles"
DST = f"{prefix}/drive_c/windows/resources/themes/customblack/customblack.msstyles"
TARGETS = ["NORMALBLACK_INI", "LARGEFONTSBLACK_INI", "EXTRALARGEBLACK_INI"]
os.makedirs(os.path.dirname(DST), exist_ok=True)
shutil.copy(SRC, DST)

pe = pefile.PE(DST)
entries = {}
for t in pe.DIRECTORY_ENTRY_RESOURCE.entries:
    if str(t.name) != "TEXTFILE": continue
    for n in t.directory.entries:
        entries[str(n.name)] = n.directory.entries[0]

for name in TARGETS:
    lang = entries[name]
    de = lang.data.struct
    off = pe.get_offset_from_rva(de.OffsetToData)
    raw = pe.__data__[off:off+de.Size]
    bom = raw[:2] if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else b""
    txt = raw[len(bom):].decode("utf-16le")
    lines = txt.splitlines(keepends=True)
    section = ""
    patched = []
    for i, line in enumerate(lines):
        s = line.strip()
        if s.startswith("["):
            section = s
        if "TEXTCOLOR" in line.upper():
            new, n = re.subn(r"TEXTCOLOR\s*=\s*0\s+0\s+0", "TEXTCOLOR = 235 235 235", line)
            if n:
                lines[i] = new
                patched.append(section)
    new_txt = "".join(lines)
    excess = len(new_txt) - len(txt)
    if excess > 0:
        out = []
        removed = 0
        for ln in lines:
            if removed < excess and ln.strip() == "":
                removed += len(ln)
                continue
            out.append(ln)
        new_txt = "".join(out)
    if len(new_txt) < len(txt):
        new_txt = new_txt + " " * (len(txt) - len(new_txt))
    assert len(new_txt) == len(txt), (name, len(new_txt), len(txt))
    new_raw = bom + new_txt.encode("utf-16le")
    assert len(new_raw) == de.Size
    with open(DST, "r+b") as f:
        f.seek(off); f.write(new_raw)
    from collections import Counter
    print(name, dict(Counter(patched)))
print("wrote", DST)
