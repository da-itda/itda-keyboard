#!/usr/bin/env python3
"""Export word frequencies of several languages for Tools/langdata/layout_overlap.swift.

Data: wordfreq (CC BY-SA 4.0). Written per language as `word<TAB>per million`, at least
0.5 per million, into the folder given.

    data/.venv/bin/python -I Tools/langdata/export_wordfreq_all.py data/raw/multi
"""
import sys
from pathlib import Path

import wordfreq

LANGUAGES = ["ko", "en", "ru", "uk", "el", "he", "ar", "ja", "zh", "vi", "fr", "de", "es"]

folder = Path(sys.argv[1])
folder.mkdir(parents=True, exist_ok=True)
for language in LANGUAGES:
    rows = [(w, f * 1e6) for w, f in wordfreq.get_frequency_dict(language, "best").items() if f * 1e6 >= 0.5]
    rows.sort(key=lambda row: -row[1])
    with open(folder / f"{language}.tsv", "w", encoding="utf-8") as out:
        for word, per_million in rows:
            out.write(f"{word}\t{per_million:.3f}\n")
    print(language, len(rows))
