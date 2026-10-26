#!/usr/bin/env python3
"""Export English word frequencies from wordfreq (code Apache-2.0, data CC BY-SA 4.0).

Only words of ASCII letters are kept: the engine reads English as the keys that typed it.
Output: data/raw/en/words.tsv  word<TAB>count per billion words.
Run with the venv in data/.venv:  data/.venv/bin/python -I Tools/langdata/export_wordfreq_en.py
"""
from pathlib import Path
import re
import sys

import wordfreq

LETTERS = re.compile(r"[a-z]+")


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "data/raw/en")
    out.mkdir(parents=True, exist_ok=True)
    kept = 0
    with (out / "words.tsv").open("w", encoding="utf-8") as output:
        for word in wordfreq.top_n_list("en", 200000):
            if not LETTERS.fullmatch(word):
                continue
            count = round(wordfreq.word_frequency(word, "en") * 1e9)
            if count < 1:
                break
            output.write(f"{word}\t{count}\n")
            kept += 1
    print(f"kept {kept} English words")


if __name__ == "__main__":
    main()
