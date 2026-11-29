#!/usr/bin/python3
"""The shaders as a C header: every SPIR-V file of a directory is one array of
32-bit words, named after its file (loop1000.frag.spv: loop1000_frag).

    python3 spv2h.py DIRECTORY > shaders.h
"""
import os
import re
import struct
import sys

for name in sorted(os.listdir(sys.argv[1])):
    if not name.endswith(".spv"):
        continue
    data = open(os.path.join(sys.argv[1], name), "rb").read()
    words = struct.unpack("<%dI" % (len(data) // 4), data)
    print("static const uint32_t %s[] = {" % re.sub(r"[^A-Za-z0-9]", "_", name[:-4]))
    for i in range(0, len(words), 8):
        print("\t" + ", ".join("0x%08x" % w for w in words[i:i + 8]) + ",")
    print("};")
