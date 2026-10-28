#!/usr/bin/env python3
"""Sample conversational Korean for `langpack gen`: Wikipedia is written prose, people chat.

Run with `python3 -I`. Sources, downloaded into data/raw/chat/ (not committed):
- NSMC, Naver movie reviews (https://github.com/e9t/nsmc, CC0 1.0): short informal
  sentences with ㅋㅋ, ㅠㅠ and loose spacing. ratings_train.txt for training,
  ratings_test.txt for checking.
- Chatbot_data by songys (https://github.com/songys/Chatbot_data, MIT License): everyday
  questions and answers. Split by a hash of the line, a tenth for checking.

Output: scenario lines `대화<TAB>sentence`.
"""
from pathlib import Path
import argparse
import csv
import random
import re
import zlib

# What a US keyboard types in two-set Korean: syllables, lone jamo, ASCII.
TYPEABLE = re.compile(r"^[가-힣ㄱ-ㅣA-Za-z0-9 .,;:!?'\"()\[\]{}/@#$%&*+=_~-]+$")


def nsmc(path):
    with open(path, encoding="utf-8") as stream:
        next(stream)
        for line in stream:
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 3:
                yield parts[1]


def chatbot(path, checking):
    with open(path, encoding="utf-8", newline="") as stream:
        for row in csv.DictReader(stream):
            for text in (row["Q"], row["A"]):
                if (zlib.crc32(text.encode()) % 10 == 0) == checking:
                    yield text


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("chat", type=Path, help="data/raw/chat")
    parser.add_argument("out", type=Path)
    parser.add_argument("--split", choices=["train", "check"], default="train")
    parser.add_argument("--reviews", type=int, default=6000)
    parser.add_argument("--dialogue", type=int, default=2000)
    parser.add_argument("--seed", type=int, default=28)
    args = parser.parse_args()

    def clean(texts):
        kept = []
        for text in texts:
            text = " ".join(text.split())
            if 5 <= len(text) <= 90 and TYPEABLE.match(text) and re.search(r"[가-힣]", text):
                kept.append(text)
        return sorted(set(kept))

    checking = args.split == "check"
    reviews = clean(nsmc(args.chat / ("ratings_test.txt" if checking else "ratings_train.txt")))
    dialogue = clean(chatbot(args.chat / "ChatbotData.csv", checking))
    rng = random.Random(args.seed)
    lines = [f"대화\t{s}" for s in rng.sample(reviews, min(args.reviews, len(reviews)))]
    lines += [f"대화\t{s}" for s in rng.sample(dialogue, min(args.dialogue, len(dialogue)))]
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} sentences ({len(reviews)} reviews, {len(dialogue)} dialogue lines available) → {args.out}")


if __name__ == "__main__":
    main()
