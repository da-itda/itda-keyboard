#!/usr/bin/env python3
"""Count the words of conversational Korean for the language pack (`langpack build`).

Run with `python3 -I`. Wikipedia gives the pack written Korean; chat words it lacks (굳,
걍, 개꿀잼) come from the training half of the chat sources in data/raw/chat/ (see
sample_chat_sentences.py): NSMC ratings_train.txt (CC0 1.0) and the Chatbot_data lines
outside its checking tenth (MIT License). The checking halves are never counted, so the
engine is checked on chat it has not seen.

Output: data/raw/ko/chat_eojeol_train.tsv, `word<TAB>count`, words of Hangul syllables
only, cut the way extract_kowiki.py cuts Wikipedia.
"""
from collections import Counter
from pathlib import Path
import argparse
import importlib.util
import re

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("sample_chat", HERE / "sample_chat_sentences.py")
sample = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sample)

HANGUL_WORD = re.compile(r"(?<![가-힣A-Za-z0-9])[가-힣]+(?![가-힣A-Za-z0-9])")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("chat", type=Path, help="data/raw/chat")
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    counts = Counter()
    for text in sample.nsmc(args.chat / "ratings_train.txt"):
        counts.update(HANGUL_WORD.findall(text))
    for text in sample.chatbot(args.chat / "ChatbotData.csv", checking=False):
        counts.update(HANGUL_WORD.findall(text))
    rows = sorted(counts.items(), key=lambda item: (-item[1], item[0]))
    args.out.write_text("".join(f"{word}\t{count}\n" for word, count in rows), encoding="utf-8")
    print(f"{len(rows)} words, {sum(counts.values())} in all → {args.out}")


if __name__ == "__main__":
    main()
