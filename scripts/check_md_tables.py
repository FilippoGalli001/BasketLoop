"""Check the Markdown tables of the given files the way GitHub reads them.

A table is a header row followed by a delimiter row (| --- | --- |); the delimiter and every body row must have as many
cells as the header. Cells split on every pipe that is not escaped (\\|), also inside code spans, as on GitHub.
A table row or a delimiter row outside a table is reported too.

Why: on 7/12, moving the Bonus Table to the top of the README cut it in the middle of the delimiter row ("| ---" under
the header, the rest of the table further down). GitHub would have shown no table.

Usage: python -P scripts/check_md_tables.py README.md [more files]. Exit code 1 if a table is broken.
"""
import re
import sys

DELIMITER = re.compile(r"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$")


def cells(line):
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    return len(re.split(r"(?<!\\)\|", s))


def is_delimiter(line):
    return "|" in line and DELIMITER.match(line) is not None


def problems(text):
    """(tables found, list of (line number, message))."""
    lines = text.split("\n")
    found, out, i, fence = 0, [], 0, False
    while i < len(lines):
        line = lines[i]
        if line.lstrip().startswith("```"):
            fence = not fence
            i += 1
            continue
        if fence:
            i += 1
            continue
        if "|" in line and not is_delimiter(line) and i + 1 < len(lines) and is_delimiter(lines[i + 1]):
            found += 1
            width = cells(line)
            if cells(lines[i + 1]) != width:
                out.append((i + 2, f"delimiter row has {cells(lines[i + 1])} cells, the header {width}"))
            j = i + 2
            while j < len(lines) and lines[j].strip() and "|" in lines[j]:
                if cells(lines[j]) != width:
                    out.append((j + 1, f"row has {cells(lines[j])} cells, the header {width}"))
                j += 1
            i = j
            continue
        if is_delimiter(line):
            out.append((i + 1, "delimiter row outside a table"))
        elif line.lstrip().startswith("|"):
            out.append((i + 1, "table row outside a table"))
        i += 1
    return found, out


def selftest():
    good = "| A | B |\n| --- | :-: |\n| 1 | `x\\|y` |\n\n---\n\nText with a `|` in prose.\n"
    broken = ("| Bonus Title | Proof | Added |\n| ---\n\n## For judges: two minutes\n\n---\n\n"
              " --- | --- |\n| Build Your Own Dataset | data/ | + |\n")
    assert problems(good) == (1, []), problems(good)
    n, out = problems(broken)
    assert n == 1 and [k for k, _ in out] == [2, 8, 9], out


if __name__ == "__main__":
    selftest()
    bad = 0
    for path in sys.argv[1:]:
        n, out = problems(open(path, encoding="utf-8").read())
        for k, msg in out:
            print(f"{path}:{k}: {msg}")
        bad += len(out)
        print(f"{path}: {n} tables, {len(out)} problems")
    sys.exit(1 if bad else 0)
