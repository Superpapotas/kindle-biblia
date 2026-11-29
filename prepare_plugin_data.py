#!/usr/bin/env python3
"""Build the offline corpus from the eBible.org BibleWorks VPL ZIPs."""

import argparse
from pathlib import Path
import re
from xml.etree import ElementTree as ET
from zipfile import ZipFile

BOOKS = """GEN Génesis
EXO Éxodo
LEV Levítico
NUM Números
DEU Deuteronomio
JOS Josué
JDG Jueces
RUT Rut
1SA 1 Samuel
2SA 2 Samuel
1KI 1 Reyes
2KI 2 Reyes
1CH 1 Crónicas
2CH 2 Crónicas
EZR Esdras
NEH Nehemías
EST Ester
JOB Job
PSA Salmos
PRO Proverbios
ECC Eclesiastés
SOL Cantares
ISA Isaías
JER Jeremías
LAM Lamentaciones
EZE Ezequiel
DAN Daniel
HOS Oseas
JOE Joel
AMO Amós
OBA Abdías
JON Jonás
MIC Miqueas
NAH Nahúm
HAB Habacuc
ZEP Sofonías
HAG Hageo
ZEC Zacarías
MAL Malaquías
MAT Mateo
MAR Marcos
LUK Lucas
JOH Juan
ACT Hechos
ROM Romanos
1CO 1 Corintios
2CO 2 Corintios
GAL Gálatas
EPH Efesios
PHI Filipenses
COL Colosenses
1TH 1 Tesalonicenses
2TH 2 Tesalonicenses
1TI 1 Timoteo
2TI 2 Timoteo
TIT Tito
PHM Filemón
HEB Hebreos
JAM Santiago
1PE 1 Pedro
2PE 2 Pedro
1JO 1 Juan
2JO 2 Juan
3JO 3 Juan
JUD Judas
REV Apocalipsis"""
VERSIONS = {
    "RV1909": ("spaRV1909", "Reina-Valera 1909", False),
    "ONBV": ("spaonbv", "Biblica® Open Nueva Biblia Viva™", True),
    "VBL": ("spavbl", "Versión Biblia Libre", False),
    "PDDPT": ("spapddpt", "Palabra de Dios para ti", True),
    "BES": ("spabes", "Biblia en Español Sencillo", True),
}
USFX_TO_VPL = dict(zip("SNG EZK JOL NAM MRK JHN PHP JAS 1JN 2JN 3JN".split(),
                       "SOL EZE JOE NAH MAR JOH PHI JAM 1JO 2JO 3JO".split(), strict=True))


def load_source(folder, edition, codes):
    books = {code: {} for code in codes}
    with ZipFile(folder / (edition + ".zip")) as archive:
        text = archive.read(edition + "_vpl.txt").decode("utf-8-sig")
    for line in text.splitlines():
        if not line:
            continue
        match = re.fullmatch(r"([1-3A-Z]{3}) (\d+):(\d+) ([^\t]*)", line)
        if not match:
            raise ValueError(f"Invalid VPL line: {line!r}")
        code, chapter, verse, content = match.groups()
        ref = int(chapter), int(verse)
        if ref in books[code]:
            raise ValueError(f"Duplicate reference: {code} {ref}")
        books[code][ref] = content
    if any(not verses for verses in books.values()):
        raise ValueError("Incomplete Bible")
    return books


def load_ranges(folder, edition, books):
    """Read the published verse ranges lost in the plain VPL export."""
    with ZipFile(folder / (edition + "_usfx.zip")) as archive:
        document = ET.fromstring(archive.read(edition + "_usfx.xml"))
    ranges = {}
    for element in document.iter("v"):
        label = element.get("id", "")
        if "-" not in label:
            continue
        code, chapter, first = element.attrib["bcv"].split(".")
        code = USFX_TO_VPL.get(code, code)
        start, last = map(int, label.split("-"))
        if int(first) != start or (int(chapter), start) not in books[code]:
            raise ValueError(f"Range is not present in the VPL export: {code} {chapter}:{label}")
        ranges[code, int(chapter), start] = last
    return ranges


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sources", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    index = dict(line.split(" ", 1) for line in BOOKS.splitlines())
    root = args.output
    root.mkdir(parents=True, exist_ok=True)
    reference_chapters = None
    for version, (edition, _, use_ranges) in VERSIONS.items():
        books = load_source(args.sources, edition, index)
        ranges = load_ranges(args.sources, edition, books) if use_ranges else {}
        chapters = {code: {c for c, _ in verses} for code, verses in books.items()}
        if reference_chapters is None:
            reference_chapters = chapters
        if chapters != reference_chapters or sum(map(len, chapters.values())) != 1189:
            raise ValueError(f"{version} must contain all 1,189 chapters")
        output = root / version
        output.mkdir(exist_ok=True)
        for code, verses in books.items():
            rows = []
            seen = set()
            for (chapter, first), text in sorted(verses.items()):
                last = ranges.get((code, chapter, first), first)
                refs = {(chapter, v) for v in range(first, last + 1)}
                if not refs or seen & refs:
                    raise ValueError(f"Overlapping or invalid verse range in {version}: {code} {chapter}:{first}–{last}")
                seen.update(refs)
                rows.append(f"{chapter}\t{first}\t{last}\t{text}\n")
            (output / (code + ".tsv")).write_text("".join(rows), encoding="utf-8")
        print(version, len(books), "libros,", sum(map(len, chapters.values())), "capítulos,", len(ranges), "grupos")
    (root / "books.tsv").write_text("".join(f"{code}\t{name}\n" for code, name in index.items()), encoding="utf-8")
    (root / "versions.tsv").write_text("".join(f"{code}\t{edition[1]}\n" for code, edition in VERSIONS.items()), encoding="utf-8")


if __name__ == "__main__":
    main()
