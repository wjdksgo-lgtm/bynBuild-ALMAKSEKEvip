#!/usr/bin/env python3
"""يتحقق أن كل محرف في نص العلامة موجود فعلًا داخل الخطوط المرفقة.

التشغيل:  python3 tool/check_brand_coverage.py
"""
import os
import struct
import sys

AR = 'اެݪــمِــكِــسُــيُــكِــيُ'
LAT = '𝐴𝐿𝑀𝐴𝐾𝑆𝐸𝐾𝐸'
FONTS = [
    ('BrandMath', 'assets/fonts/NotoSansMath-Regular.ttf'),
    ('BrandArabic', 'assets/fonts/NotoSansArabic-Regular.ttf'),
    ('BrandThaana', 'assets/fonts/NotoSansThaana-Regular.ttf'),
]


def codepoints(path):
    data = open(path, 'rb').read()
    count = struct.unpack('>H', data[4:6])[0]
    cmap = None
    for i in range(count):
        record = data[12 + 16 * i:12 + 16 * i + 16]
        if record[:4] == b'cmap':
            cmap = struct.unpack('>I', record[8:12])[0]
    if cmap is None:
        return set()
    subtables = struct.unpack('>H', data[cmap + 2:cmap + 4])[0]
    found = set()
    for i in range(subtables):
        offset = struct.unpack('>I', data[cmap + 8 + 8 * i:cmap + 12 + 8 * i])[0]
        base = cmap + offset
        fmt = struct.unpack('>H', data[base:base + 2])[0]
        if fmt == 4:
            seg_x2 = struct.unpack('>H', data[base + 6:base + 8])[0]
            seg = seg_x2 // 2
            ends = struct.unpack('>%dH' % seg, data[base + 14:base + 14 + seg_x2])
            starts = struct.unpack(
                '>%dH' % seg, data[base + 16 + seg_x2:base + 16 + 2 * seg_x2])
            for start, end in zip(starts, ends):
                if start != 0xFFFF:
                    found.update(range(start, end + 1))
        elif fmt == 12:
            groups = struct.unpack('>I', data[base + 12:base + 16])[0]
            for g in range(groups):
                start, end, _ = struct.unpack(
                    '>III', data[base + 16 + 12 * g:base + 16 + 12 * g + 12])
                found.update(range(start, end + 1))
    return found


def main():
    missing_anywhere = []
    for label, text in (('Arabic', AR), ('Latin', LAT)):
        print('--- %s (%d codepoints) ---' % (label, len(text)))
        for char in dict.fromkeys(text):
            cp = ord(char)
            covered_by = []
            for family, path in FONTS:
                if not os.path.exists(path):
                    continue
                if cp in codepoints(path):
                    covered_by.append(family)
            mark = 'OK ' if covered_by else 'MISS'
            print('%s U+%04X %r %s' % (mark, cp, char, ', '.join(covered_by)))
            if not covered_by:
                missing_anywhere.append((cp, char))
    if missing_anywhere:
        print('\nغير مغطّى: %s' % missing_anywhere)
        return 1
    print('\nكل المحارف مغطّاة بالخطوط المرفقة.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
