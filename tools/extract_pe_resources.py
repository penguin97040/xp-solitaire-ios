#!/usr/bin/env python3
"""Extract PE resources and decode DIB resources to PNG using only the standard library."""
import argparse
import json
import struct
import zlib
from pathlib import Path


def parse_sections(data):
    e_lfanew = struct.unpack_from("<I", data, 0x3C)[0]
    if data[e_lfanew:e_lfanew + 4] != b"PE\0\0":
        raise ValueError("not a PE file")
    coff = e_lfanew + 4
    machine, section_count, _, _, _, optional_size, _ = struct.unpack_from("<HHIIIHH", data, coff)
    opt = coff + 20
    magic = struct.unpack_from("<H", data, opt)[0]
    dd_offset = opt + (96 if magic == 0x10B else 112)
    resource_rva, resource_size = struct.unpack_from("<II", data, dd_offset + 2 * 8)
    sections = []
    section_table = opt + optional_size
    for i in range(section_count):
        off = section_table + i * 40
        name = data[off:off + 8].rstrip(b"\0").decode("ascii", "replace")
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from("<IIII", data, off + 8)
        sections.append((name, virtual_address, max(virtual_size, raw_size), raw_pointer, raw_size))
    return sections, resource_rva, resource_size


def rva_to_offset(sections, rva):
    for _, va, vsize, raw, raw_size in sections:
        if va <= rva < va + max(vsize, raw_size):
            delta = rva - va
            if delta < raw_size:
                return raw + delta
            return None
    return None


def parse_resource_dir(data, sections, base_offset, level=0):
    entries = []
    out = {}

    def walk(offset, path, depth):
        abs_off = base_offset + offset
        characteristics, timestamp, major, minor, named_count, id_count = struct.unpack_from("<IIHHHH", data, abs_off)
        count = named_count + id_count
        for i in range(count):
            name_or_id, data_or_sub = struct.unpack_from("<II", data, abs_off + 16 + i * 8)
            if name_or_id & 0x80000000:
                name_offset = base_offset + (name_or_id & 0x7FFFFFFF)
                length = struct.unpack_from("<H", data, name_offset)[0]
                name = data[name_offset + 2:name_offset + 2 + length * 2].decode("utf-16le", "replace")
                key = ("name", name)
            else:
                key = ("id", name_or_id)
            if data_or_sub & 0x80000000:
                walk(data_or_sub & 0x7FFFFFFF, path + [key], depth + 1)
            else:
                rva, size, codepage, reserved = struct.unpack_from("<IIII", data, base_offset + data_or_sub)
                file_off = rva_to_offset(sections, rva)
                if file_off is None:
                    raise ValueError(f"cannot map resource RVA {rva:#x}")
                payload = data[file_off:file_off + size]
                out[tuple(path + [key])] = {
                    "path": path + [key],
                    "rva": rva,
                    "data_offset": file_off,
                    "size": size,
                    "code_page": codepage,
                    "payload": payload,
                }
                entries.append(out[tuple(path + [key])])

    walk(0, [], 0)
    return entries


def extract(data, out_dir):
    sections, resource_rva, resource_size = parse_sections(data)
    base = rva_to_offset(sections, resource_rva)
    entries = parse_resource_dir(data, sections, base)
    out_dir.mkdir(parents=True, exist_ok=True)
    manifest = []
    for entry in entries:
        path = entry["path"]
        parts = []
        for kind, value in path:
            parts.append(f"{kind}_{value}")
        filename = "__".join(parts) + ".bin"
        (out_dir / filename).write_bytes(entry["payload"])
        manifest.append({
            "filename": filename,
            "path": [[k, v] for k, v in path],
            "rva": entry["rva"],
            "data_offset": entry["data_offset"],
            "size": entry["size"],
            "code_page": entry["code_page"],
        })
    (out_dir / "manifest.json").write_text(json.dumps(manifest, indent=2))
    return manifest


def png_chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def write_png(path, width, height, rows, palette=None, alpha=None):
    if palette is None:
        color_type = 6 if alpha is not None else 2
        raw = bytearray()
        for y, row in enumerate(rows):
            raw.append(0)
            for x in range(width):
                px = row[x]
                if alpha is not None:
                    raw.extend((px[0], px[1], px[2], alpha[y][x]))
                else:
                    raw.extend((px[0], px[1], px[2]))
    else:
        color_type = 6 if alpha is not None else 3
        raw = bytearray()
        for y, row in enumerate(rows):
            raw.append(0)
            for x in range(width):
                idx = row[x]
                if alpha is not None:
                    raw.extend((*palette[idx], alpha[y][x]))
                else:
                    raw.append(idx)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    chunks = [b"\x89PNG\r\n\x1a\n", png_chunk(b"IHDR", ihdr)]
    if palette is not None:
        chunks.append(png_chunk(b"PLTE", bytes(c for rgb in palette for c in rgb)))
    chunks.append(png_chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
    chunks.append(png_chunk(b"IEND", b""))
    path.write_bytes(b"".join(chunks))


def decode_dib(payload):
    if len(payload) < 12:
        raise ValueError("too short")
    hdr_size = struct.unpack_from("<I", payload, 0)[0]
    if hdr_size == 12:
        width, height, planes, bpp = struct.unpack_from("<HHHH", payload, 4)
        compression = 0
        palette_entry_size = 3
        palette_start = 12
        palette_count = (1 << bpp) if bpp <= 8 else 0
        pixel_start = palette_start + palette_count * palette_entry_size
        top_down = False
    elif hdr_size >= 40:
        width, height, planes, bpp, compression, image_size, _, _, colors_used, _ = struct.unpack_from("<iiHHIIiiII", payload, 4)
        top_down = height < 0
        height = abs(height)
        palette_start = hdr_size
        palette_entry_size = 4
        palette_count = colors_used or ((1 << bpp) if bpp <= 8 else 0)
        pixel_start = palette_start + palette_count * palette_entry_size
    else:
        raise ValueError(f"unsupported DIB header size {hdr_size}")
    palette = []
    if bpp <= 8:
        for i in range(palette_count):
            o = palette_start + i * palette_entry_size
            if palette_entry_size == 3:
                b, g, r = payload[o:o + 3]
            else:
                b, g, r, _ = payload[o:o + 4]
            palette.append((r, g, b))
    stride = ((width * bpp + 31) // 32) * 4
    rows = []
    for y in range(height):
        src_y = y if top_down else height - 1 - y
        o = pixel_start + src_y * stride
        row_data = payload[o:o + stride]
        if bpp == 1:
            row = []
            for x in range(width):
                byte = row_data[x // 8]
                row.append((byte >> (7 - (x % 8))) & 1)
            rows.append(row)
        elif bpp == 4:
            row = []
            for x in range(width):
                byte = row_data[x // 2]
                row.append((byte >> 4) if x % 2 == 0 else (byte & 0xF))
            rows.append(row)
        elif bpp == 8:
            rows.append(list(row_data[:width]))
        elif bpp == 24:
            row = []
            for x in range(width):
                b, g, r = row_data[x * 3:x * 3 + 3]
                row.append((r, g, b))
            rows.append(row)
        elif bpp == 32:
            row = []
            for x in range(width):
                b, g, r, a = row_data[x * 4:x * 4 + 4]
                row.append((r, g, b, a))
            rows.append(row)
        else:
            raise ValueError(f"unsupported bpp {bpp}")
    return width, height, bpp, palette if bpp <= 8 else None, rows


def decode_file(bin_path, png_path):
    payload = Path(bin_path).read_bytes()
    width, height, bpp, palette, rows = decode_dib(payload)
    # For 32-bit DIBs, keep alpha channel if present.
    alpha = None
    if bpp == 32:
        alpha = [[p[3] for p in row] for row in rows]
        rows = [[p[:3] for p in row] for row in rows]
    write_png(Path(png_path), width, height, rows, palette=palette, alpha=alpha)
    return width, height, bpp


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("pe")
    parser.add_argument("out_dir")
    args = parser.parse_args()
    data = Path(args.pe).read_bytes()
    manifest = extract(data, Path(args.out_dir))
    print(f"extracted {len(manifest)} resources to {args.out_dir}")


if __name__ == "__main__":
    main()
