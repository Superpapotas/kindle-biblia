#!/usr/bin/env python3
"""Build the offline search files: P1 model, BM25 lexicon and cross-reference graph."""

import argparse
from collections import Counter
import math
from pathlib import Path
import re
import shutil
import struct

MAGIC = b"BIBP1V01"
HEADER = struct.Struct("<8s15I")
K1, B = 1.2, 0.75
FOLD = str.maketrans({c: t for t, cs in {
    "a": "áàäÁÀÄ", "e": "éèëÉÈË", "i": "íìïÍÌÏ", "o": "óòöÓÒÖ", "u": "úùüÚÙÜ", "n": "ñÑ"}.items() for c in cs})


def words(text):
    """Same folding as biblia_search.lua."""
    return [w for w in re.sub(r"[^a-z0-9]+", " ", text.translate(FOLD).lower()).split() if len(w) >= 3]


def passages(model):
    """Return (book index, chapter, first verse, last verse) for each model row."""
    _, buckets, dim, hidden, topics, count, *_ = HEADER.unpack_from(model)
    offset = HEADER.size + buckets * dim
    offset = (offset + 3) & ~3
    offset += 4 * (2 * buckets + 2 * hidden * dim + hidden + dim + topics * dim + topics) + count * dim
    offset = (offset + 3) & ~3
    offset += 4 * count
    return [tuple(model[offset + 4 * i:offset + 4 * i + 4]) for i in range(count)]


def verses(data, edition, code):
    rows = {}
    for line in (data / edition / f"{code}.tsv").read_text(encoding="utf-8").splitlines():
        chapter, first, last, text = line.split("\t", 3)
        for verse in range(int(first), int(last) + 1):
            rows[int(chapter), verse] = text if verse == int(first) else ""
    return rows


def varint(value):
    out = bytearray()
    while value >= 0x80:
        out.append(value & 0x7F | 0x80)
        value >>= 7
    out.append(value)
    return out


def lexicon(refs, data):
    codes = [line.split("\t", 1)[0] for line in (data / "books.tsv").read_text(encoding="utf-8").splitlines()]
    text = {(edition, code): verses(data, edition, code) for edition in ("BES", "RV1909") for code in codes}
    docs = []
    for book, chapter, first, last in refs:
        parts = [text[edition, codes[book]].get((chapter, v), "")
                 for edition in ("BES", "RV1909") for v in range(first, last + 1)]
        docs.append(Counter(words(" ".join(parts))))
    df = Counter(w for doc in docs for w in doc)
    average = sum(sum(doc.values()) for doc in docs) / len(docs)
    postings = {}
    for row, doc in enumerate(docs):
        norm = K1 * (1 - B + B * sum(doc.values()) / average)
        for word, tf in doc.items():
            idf = math.log(1 + (len(docs) - df[word] + 0.5) / (df[word] + 0.5))
            postings.setdefault(word, []).append((row, idf * tf * (K1 + 1) / (tf + norm)))
    top = max(w for rows in postings.values() for _, w in rows)
    vocab, blob = [], bytearray()
    for word in sorted(postings):
        start, previous = len(blob), 0
        for row, weight in postings[word]:
            blob += varint(row - previous)
            blob.append(max(1, round(255 * weight / top)))
            previous = row
        vocab.append(f"{word}\t{start}\t{len(postings[word])}\n")
    # The vocabulary starts and ends with a newline so Lua can find "\nword\t".
    return b"BIBLEX01\n" + "".join(vocab).encode("ascii") + b"\n" + bytes(blob)


def graph(path, rows):
    """Read the int16 [rows, 5] .npy cross-reference graph."""
    raw = path.read_bytes()
    if raw[:6] != b"\x93NUMPY":
        raise ValueError("The graph must be a .npy file")
    size = struct.unpack_from("<H", raw, 8)[0]
    header = raw[10:10 + size].decode("latin1")
    if "'<i2'" not in header or f"({rows}, 5)" not in header or "True" in header:
        raise ValueError(f"Unexpected graph header: {header}")
    body = raw[10 + size:]
    if len(body) != rows * 5 * 2:
        raise ValueError("Incomplete graph")
    return body


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path, help="p1_v4_dualview_5mb.bin")
    parser.add_argument("graph", type=Path, help="tsk_graph_top5.npy")
    parser.add_argument("--data", type=Path, default=Path("biblia.koplugin/data"))
    args = parser.parse_args()
    model = args.model.read_bytes()
    if model[:8] != MAGIC:
        raise ValueError("Unknown model format")
    refs = passages(model)
    out = args.data / "busqueda"
    out.mkdir(exist_ok=True)
    shutil.copyfile(args.model, out / "modelo.bin")
    (out / "lexico.bin").write_bytes(lexicon(refs, args.data))
    (out / "grafo.bin").write_bytes(graph(args.graph, len(refs)))
    print(f"{len(refs)} pasajes:", ", ".join(f"{p.name} {p.stat().st_size // 1024} KB" for p in sorted(out.iterdir())))


if __name__ == "__main__":
    main()
