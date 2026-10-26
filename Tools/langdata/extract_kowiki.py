#!/usr/bin/env python3
"""Count Korean eojeol (space-separated words) in a Korean Wikipedia dump part.

Run with `python3 -I`: the dump is downloaded data and is only read here, never executed.
Every tenth article (by title hash) is held out for evaluation, so the eval words include
ones the dictionary never saw.

Outputs (data/raw/ko/, not committed):
  eojeol_train.tsv / eojeol_eval.tsv  word<TAB>count, Hangul-only words
  mixed_eval.tsv                      Latin letters followed by Hangul (Python은, API를)

Source: Korean Wikipedia, CC BY-SA 4.0. Only counts are kept (spec 11).
"""
from collections import Counter
from pathlib import Path
import argparse
import bz2
import re
import xml.etree.ElementTree as ElementTree
import zlib

TEMPLATE = re.compile(r"\{\{[^{}]*\}\}")
TABLE = re.compile(r"\{\|.*?\|\}", re.S)
REF = re.compile(r"<ref[^>/]*/>|<ref[^>]*>.*?</ref>", re.S)
COMMENT = re.compile(r"<!--.*?-->", re.S)
TAG = re.compile(r"<[^>]+>")
LINK = re.compile(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]")
EXTERNAL = re.compile(r"\[https?://[^\s\]]+\s*([^\]]*)\]")
HANGUL_WORD = re.compile(r"(?<![\w가-힣])[가-힣]+(?![\w가-힣])")
MIXED_WORD = re.compile(r"(?<![\w가-힣])[A-Za-z]+[가-힣]{1,4}(?![\w가-힣])")


def clean(text):
    """Wikitext to roughly the prose a reader sees."""
    text = COMMENT.sub(" ", text)
    text = REF.sub(" ", text)
    for _ in range(3):  # templates nest
        text = TEMPLATE.sub(" ", text)
    text = TABLE.sub(" ", text)
    text = LINK.sub(r"\1", text)
    text = EXTERNAL.sub(r"\1", text)
    text = TAG.sub(" ", text)
    return text.replace("'''", "").replace("''", "")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("dump", type=Path)
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)

    train, held_out, mixed = Counter(), Counter(), Counter()
    articles = 0
    title = ""
    with bz2.open(args.dump, "rb") as stream:
        for _, element in ElementTree.iterparse(stream, events=("end",)):
            tag = element.tag.rsplit("}", 1)[-1]
            if tag == "title":
                title = element.text or ""
            elif tag == "text":
                body = element.text or ""
                if body and not body.lstrip().lower().startswith("#redirect") and ":" not in title:
                    prose = clean(body)
                    target = held_out if zlib.crc32(title.encode()) % 10 == 0 else train
                    target.update(HANGUL_WORD.findall(prose))
                    if target is held_out:
                        mixed.update(MIXED_WORD.findall(prose))
                    articles += 1
            elif tag == "page":
                element.clear()

    for name, counter in (("eojeol_train", train), ("eojeol_eval", held_out), ("mixed_eval", mixed)):
        with (args.out / f"{name}.tsv").open("w", encoding="utf-8") as output:
            for word, count in counter.most_common():
                output.write(f"{word}\t{count}\n")
    print(f"articles {articles}: train {sum(train.values())} tokens / {len(train)} types, "
          f"eval {sum(held_out.values())} / {len(held_out)}, mixed {sum(mixed.values())} / {len(mixed)}")


if __name__ == "__main__":
    main()
