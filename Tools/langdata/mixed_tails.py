#!/usr/bin/env python3
"""What Korean writers put straight after an English word, measured from real text.

docs/language-framework.md, step 1: the tails come from use, not from a list made by hand.
Reads Korean GitHub issues (Tools/langdata/fetch_github_ko.sh) and the Korean Wikipedia dump,
finds every Latin word with Hangul glued to it (cps가, commit했어요, user들이), has Kiwi say
what the Hangul is (particle, copula, 하다, 되다, noun suffix, a Korean word), and compares
with the engine's tails (JosaSplit.swift): how much of real use they cover, and what is missing.

    data/.venv/bin/python -I Tools/langdata/mixed_tails.py data/raw/github-ko data/raw/kowiki/kowiki-p1p82407.bz2 \
        Packages/KeyboardItdaEngine/Sources/Decision/JosaSplit.swift [--out tails.tsv]

Only counts are written; no source text.
"""
import bz2
import collections
import glob
import json
import re
import sys

from kiwipiepy import Kiwi

TOKEN = re.compile(r"(?<![A-Za-z0-9_./#@-])([A-Za-z][A-Za-z0-9]*)([가-힣]+)")
CODE = re.compile(r"```.*?```|`[^`\n]*`|https?://\S+", re.S)


def engine_tails(swift_path):
    """The particles and built-in tails in JosaSplit.swift, and the pack's tails.tsv beside the
    LangPacks folder if there is one."""
    text = open(swift_path, encoding="utf-8").read()
    particles = re.search(r"particles: \[String\] = \[(.*?)\n    \]", text, re.S).group(1)
    more = re.search(r"builtInTails: \[String\] = \[(.*?)\n    \]", text, re.S).group(1)
    pick = lambda block: re.findall(r'"([^"]+)"', re.sub(r"//[^\n]*", "", block))
    tails = set(pick(more))
    root = swift_path.split("Packages/")[0]
    try:
        for line in open(root + "LangPacks/ko-en/tails.tsv", encoding="utf-8"):
            if not line.startswith(("#", "tail\t")):
                tails.add(line.split("\t")[0])
    except FileNotFoundError:
        pass
    return set(pick(particles)), tails


def github_texts(folder):
    seen = set()
    for path in glob.glob(folder + "/*.json"):
        for item in json.load(open(path, encoding="utf-8")):
            if item["url"] in seen:
                continue
            seen.add(item["url"])
            yield CODE.sub(" ", item["title"] + "\n" + item["body"])


def wiki_texts(path, limit_chars):
    read = 0
    with bz2.open(path, "rt", encoding="utf-8") as dump:
        for line in dump:
            read += len(line)
            if read > limit_chars:
                return
            yield line


def classify(kiwi, head, tail):
    """The kind of Korean after an English word, by Kiwi's first morpheme after it."""
    tokens = kiwi.tokenize(head + tail)
    rest = [t for t in tokens if t.tag != "SL"]
    if not rest:
        return "기타"
    tag, form = rest[0].tag, rest[0].form
    if tag.startswith("J"):
        return "조사"
    if tag == "VCP" or (tag.startswith("E") and form in ("다", "요")):
        return "서술격"
    if form == "하" and tag in ("VV", "XSV", "XSA", "VA"):
        return "하다"
    if form in ("되", "돼") and tag in ("VV", "XSV"):
        return "되다"
    if tag == "XSN":
        return "접사"
    if tag in ("NNG", "NNP", "NNB", "NR", "NP"):
        return "한국어 낱말"
    return "기타"


def main(args):
    github, wiki, swift = args[0], args[1], args[2]
    out = args[args.index("--out") + 1] if "--out" in args else None
    particles, more = engine_tails(swift)
    tails = particles | more
    kiwi = Kiwi()

    counts = {"github": collections.Counter(), "wiki": collections.Counter()}
    heads = collections.defaultdict(collections.Counter)
    for source, texts in (("github", github_texts(github)), ("wiki", wiki_texts(wiki, 300_000_000))):
        for text in texts:
            for head, tail in TOKEN.findall(text):
                if len(head) < 2 or len(tail) > 6:
                    continue
                counts[source][tail] += 1
                heads[tail][head] += 1

    kinds = {}
    for tail in set(counts["github"]) | set(counts["wiki"]):
        head = heads[tail].most_common(1)[0][0]
        kinds[tail] = classify(kiwi, head, tail)

    for source in ("github", "wiki"):
        c = counts[source]
        total = sum(c.values())
        print(f"\n== {source}: 영어+한글 덩어리 {total:,}개, 꼬리 {len(c):,}가지")
        by_kind = collections.Counter()
        covered = collections.Counter()
        for tail, n in c.items():
            by_kind[kinds[tail]] += n
            if tail in tails:
                covered[kinds[tail]] += n
        print("종류\t비율\t엔진 목록이 덮음")
        for kind, n in by_kind.most_common():
            print(f"{kind}\t{n / total:.1%}\t{covered[kind] / n:.1%}")
        grammar = sum(n for k, n in by_kind.items() if k not in ("한국어 낱말", "기타"))
        grammar_covered = sum(n for k, n in covered.items() if k not in ("한국어 낱말", "기타"))
        print(f"문법 꼬리(조사·서술격·하다·되다·접사) 전체를 덮는 비율: {grammar_covered / max(grammar, 1):.1%}")

    both = counts["github"] + counts["wiki"]
    print("\n== 엔진 목록에 없는 문법 꼬리 (자주 나오는 순)")
    missing = [(t, n) for t, n in both.most_common() if t not in tails and kinds[t] not in ("한국어 낱말", "기타")]
    for kind in ("조사", "서술격", "하다", "되다", "접사"):
        top = [f"{t}({counts['github'][t]}/{counts['wiki'][t]})" for t, n in missing if kinds[t] == kind][:25]
        print(f"{kind}: {' '.join(top)}")
    unseen = sorted(t for t in tails if both[t] == 0)
    print(f"\n== 엔진 목록에 있지만 두 자료에 한 번도 없는 꼬리 {len(unseen)}개: {' '.join(unseen)}")

    tokens_out = args[args.index("--tokens") + 1] if "--tokens" in args else None
    if tokens_out:
        # Real English+Korean words (no surrounding text), for langpack mixed --real.
        with open(tokens_out, "w", encoding="utf-8") as f:
            f.write("head\ttail\tkind\tcount\n")
            for tail, by_head in heads.items():
                if kinds[tail] in ("한국어 낱말", "기타"):
                    continue
                for head, n in by_head.items():
                    f.write(f"{head}\t{tail}\t{kinds[tail]}\t{n}\n")
    if out:
        with open(out, "w", encoding="utf-8") as f:
            f.write("tail\tkind\tgithub\twiki\tin_engine\n")
            for tail, n in both.most_common():
                f.write(f"{tail}\t{kinds[tail]}\t{counts['github'][tail]}\t{counts['wiki'][tail]}\t{int(tail in tails)}\n")


if __name__ == "__main__":
    main(sys.argv[1:])
