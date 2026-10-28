#!/usr/bin/env python3
"""Sample sentences from the held-out Korean Wikipedia articles for `langpack simulate`.

Run with `python3 -I`. Only articles held out from the language pack (title crc32 % 10 == 0,
as extract_kowiki.py) are used, so the decision engine never saw their words. The sample
is written as scenario lines: `위키혼합` for sentences with Latin letters in them, `위키`
for the rest.

With `--split train` the sample comes from the other articles instead, the ones the pack
was built from: sentences for `langpack gen` to make training examples of (data/train/).
Those never overlap the held-out ones the engine is checked on.

Output (data/raw/ko/sentences_eval.tsv, not committed): Korean Wikipedia, CC BY-SA 4.0.
"""
from pathlib import Path
import argparse
import bz2
import importlib.util
import random
import re
import xml.etree.ElementTree as ElementTree
import zlib

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("extract_kowiki", HERE / "extract_kowiki.py")
extract = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extract)

# What a US keyboard types, plus Hangul syllables.
TYPEABLE = re.compile(r"^[가-힣A-Za-z0-9 .,;:!?'\"()\[\]{}/@#$%&*+=_~-]+$")
SENTENCE_END = re.compile(r"(?<=[.!?])\s+")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("dump", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--mixed", type=int, default=200)
    parser.add_argument("--plain", type=int, default=100)
    parser.add_argument("--seed", type=int, default=27)
    parser.add_argument("--split", choices=["heldout", "train"], default="heldout")
    args = parser.parse_args()

    mixed, plain = [], []
    title = ""
    with bz2.open(args.dump, "rb") as stream:
        for _, element in ElementTree.iterparse(stream, events=("end",)):
            tag = element.tag.rsplit("}", 1)[-1]
            if tag == "title":
                title = element.text or ""
            elif tag == "text":
                body = element.text or ""
                if (body and not body.lstrip().lower().startswith("#redirect") and ":" not in title
                        and (zlib.crc32(title.encode()) % 10 == 0) == (args.split == "heldout")):
                    for line in extract.clean(body).splitlines():
                        for sentence in SENTENCE_END.split(line.strip()):
                            sentence = " ".join(sentence.split())
                            if not 15 <= len(sentence) <= 90 or not TYPEABLE.match(sentence):
                                continue
                            if not re.search(r"[가-힣]", sentence) or sentence.startswith(("*", "=", "|", "!")):
                                continue
                            (mixed if re.search(r"[A-Za-z]", sentence) else plain).append(sentence)
            elif tag == "page":
                element.clear()

    rng = random.Random(args.seed)
    lines = [f"위키혼합\t{s}" for s in rng.sample(mixed, min(args.mixed, len(mixed)))]
    lines += [f"위키\t{s}" for s in rng.sample(plain, min(args.plain, len(plain)))]
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"{len(lines)} sentences ({len(mixed)} mixed, {len(plain)} plain available) → {args.out}")


if __name__ == "__main__":
    main()
