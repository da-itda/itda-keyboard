#!/usr/bin/env python3
"""The Korean tails the engine splits off an English word, made from Korean morphology.

docs/language-framework.md: the tail list is language data, not code. This writes
LangPacks/ko-en/tails.tsv from two things:

1. The paradigms, generated with Kiwi (stem + pre-final ending + ending, joined as Korean
   writes them): 하다 and 되다 on an English verb or noun (commit했어요, deploy됐습니다), the
   copula after a consonant and after a vowel (API인, docker라서), noun suffixes and the
   particles after them (user들이, admin님께서, B형의, global화된).
2. What real text puts after English (Tools/langdata/mixed_tails.py --out): particles and
   copula forms seen at least three times that the paradigms do not make (로부터, 에서만).

The particles the engine has always had (JosaSplit.swift `particles`) are left out: the
file holds the other tails, which the engine takes only after an English head for sure.

    data/.venv/bin/python -I Tools/langdata/make_tails.py Packages/KeyboardItdaEngine/Sources/Decision/JosaSplit.swift \
        data/raw/mixed-tails.tsv LangPacks/ko-en/tails.tsv
"""
import re
import sys

from kiwipiepy import Kiwi

JAMO = re.compile(r"[ᄀ-ᇿㄱ-ㆎ]")
# Endings after a verb stem (하, 되) or the copula (이), in Kiwi's spelling: ᆫ, ᆯ, ᆷ, ᆸ are
# finals, and Kiwi adds 으 where Korean needs it (했으면). Which endings follow which pre-final
# ending is Korean grammar, written out here: 했으면 but never 했려고.
ENDINGS = {
    (): ["다", "ᆫ다", "어", "어요", "ᆸ니다", "지", "지요", "죠", "네요", "나요", "니", "자", "ᆯ게요", "ᆯ까요", "ᆯ래요", "어라",
         "군요", "는데요", "거든요", "잖아요", "고요", "세요", "고", "어서", "면", "지만", "는데", "니까", "려고", "려면", "도록",
         "거나", "어도", "어야", "면서", "다가", "게", "기에", "므로", "며", "자마자", "든지", "는지", "더니", "어야지", "는",
         "ᆫ", "ᆯ", "던", "기", "ᆷ"],
    ("었",): ["다", "어", "어요", "습니다", "지", "지요", "죠", "네요", "나요", "니", "군요", "는데", "는데요", "거든요", "잖아요",
             "고", "고요", "지만", "니까", "면", "며", "므로", "는지", "던", "기", "기에", "ᆷ", "더니", "거나", "어도", "어야",
             "어야지", "다가", "든지", "ᆯ", "ᆯ까요"],
    ("겠",): ["다", "어", "어요", "습니다", "지", "지요", "죠", "네요", "나요", "군요", "는데", "는데요", "고", "지만", "니까",
             "면", "는지", "기"],
    ("시",): ["어요", "고", "면", "는", "지", "죠", "나요", "ᆸ니다", "어서", "니까", "려면", "는데", "지만", "ᆯ까요", "던", "ᆫ"],
    ("시", "었"): ["어요", "습니다", "나요", "는데", "고", "지만", "죠", "다", "어"],
    ("었", "었"): ["어요", "다", "는데", "고", "지만", "습니다"],
}
# 하다 with a helping verb after it, as one word: push해 주세요 is written push해주세요.
HELPERS = {"주": ["어", "어요", "세요", "었어요", "었다", "면", "시면", "ᆯ래요", "ᆯ게요", "시겠어요", "ᆯ까요", "었습니다", "ᆸ니다"],
           "보": ["어", "어요", "세요", "았어요", "았다", "면", "ᆯ게요", "ᆯ까요", "시겠어요", "았는데"]}
COPULA_PRE = [(), ("었",)]
# Noun suffixes Korean puts on an English noun, and particles after them.
SUFFIXES = ["들", "님", "형", "당", "용", "별", "상", "적", "화", "계", "씩", "짜리", "끼리"]
# Particles after a suffix, as (after a final consonant, after a vowel): 들이 but 끼리가.
SUFFIX_PARTICLES = [("이", "가"), ("은", "는"), ("을", "를"), ("과", "와"), ("으로", "로"), ("으로는", "로는"), ("이다", "다"),
                    ("이에요", "예요"), ("인", "인"), ("이라서", "라서"), ("입니다", "입니다"), ("의", "의"), ("에", "에"),
                    ("에서", "에서"), ("에게", "에게"), ("도", "도"), ("만", "만"), ("께", "께"), ("께서", "께서"), ("보다", "보다"),
                    ("처럼", "처럼"), ("까지", "까지"), ("부터", "부터"), ("에는", "에는")]
# Keys that end too many English words to split off even after English for sure: 나 (task),
# 요 (Cody), 야 (Audi) — the same as the particles left out of JosaSplit.swift — and one
# syllable endings that end too much Korean (서, 라, 지).
NEVER = {"나", "요", "야", "서", "라", "지", "니", "자", "다", "고", "게", "면"}

# What Kiwi's reading of the tail may be, morpheme by morpheme: a suffix, particles, then the
# copula or 하다/되다 with endings (and a helping verb), then particles. 로마 (로 + an ending)
# and 엔솔 are not.
SEQUENCE = re.compile(r"^X?J*(?:(?:C|V)P*E+(?:AP*E+)?)?J*$")


def symbol(token):
    tag, form = token.tag, token.form
    if tag == "XSN":
        return "X"
    if tag.startswith("J"):
        return "J"
    if tag == "VCP":
        return "C"
    if tag in ("VV", "XSV", "XSA") and form in ("하", "되"):
        return "V"
    if tag == "VX" and form in ("주", "보"):
        return "A"
    if tag == "EP":
        return "P"
    if tag.startswith("E"):
        return "E"
    return "?"


def well_formed(kiwi, form):
    """Kiwi reads `form` after an English word as grammar only, in a Korean order."""
    for head in ("commit", "API"):
        tokens = [t for t in kiwi.tokenize(head + form) if t.tag != "SL"]
        if tokens and SEQUENCE.match("".join(symbol(t) for t in tokens)):
            return True
    return False


def generated(kiwi):
    forms = {}

    def add(form, kind):
        form = form.replace(" ", "")
        if form and not JAMO.search(form) and form not in NEVER and well_formed(kiwi, form):
            forms.setdefault(form, kind)

    def tag(ending):
        if ending in ("다", "ᆫ다", "어요", "ᆸ니다", "습니다", "지요", "죠", "네요", "나요", "니", "자", "ᆯ게요", "ᆯ까요", "ᆯ래요",
                      "어라", "군요", "는데요", "거든요", "잖아요", "고요", "세요"):
            return "EF"
        if ending in ("는", "ᆫ", "ᆯ", "던"):
            return "ETM"
        if ending in ("기", "ᆷ"):
            return "ETN"
        return "EC"

    for stem, kind in (("하", "하다"), ("되", "되다")):
        for pre, endings in ENDINGS.items():
            for ending in endings:
                add(kiwi.join([(stem, "VV")] + [(p, "EP") for p in pre] + [(ending, tag(ending))]), kind)
    for helper, endings in HELPERS.items():
        for ending in endings:
            morphemes = [("하", "VV"), ("어", "EC"), (helper, "VX")]
            if ending.startswith(("었", "았")):
                morphemes += [(ending[0], "EP"), (ending[1:], tag(ending[1:]))]
            elif ending.startswith("시겠"):
                morphemes += [("시", "EP"), ("겠", "EP"), (ending[2:], tag(ending[2:]))]
            elif ending.startswith("시"):
                morphemes += [("시", "EP"), (ending[1:], tag(ending[1:]))]
            else:
                morphemes += [(ending, tag(ending))]
            add(kiwi.join(morphemes), "하다")
    # The copula, after a consonant (책) and after a vowel (사과), with the noun taken off.
    for noun in ("책", "사과"):
        for pre in COPULA_PRE:
            for ending in ENDINGS[pre]:
                word = kiwi.join([(noun, "NNG"), ("이", "VCP")] + [(p, "EP") for p in pre] + [(ending, tag(ending))])
                # After a vowel the copula can drop (docker라서); a tail of one syllable then
                # is too short to tell.
                if word.startswith(noun) and (noun == "책" or len(word) - len(noun) >= 2):
                    add(word[len(noun):], "서술격")
    for suffix in SUFFIXES:
        add(suffix, "접사")
        final = (ord(suffix[-1]) - 0xAC00) % 28 != 0
        for after_consonant, after_vowel in SUFFIX_PARTICLES:
            particle = after_consonant if final else after_vowel
            # ㄹ before 으로: 별로, not 별으로.
            if suffix[-1] in "별" and particle.startswith("으로"):
                particle = particle[1:]
            add(suffix + particle, "접사")
    # 적 and 화 go on: global적인, global적으로, global화된, global화하는.
    for base, stems in (("적", ("이",)), ("화", ("이", "하", "되"))):
        for stem in stems:
            for ending in ("ᆫ", "ᆯ", "는", "어", "고", "면", "었다", "ᆫ다", "어서", "ᆸ니다", "었습니다"):
                morphemes = [(base, "XSN"), (stem, "VCP" if stem == "이" else "XSV")]
                morphemes += [("었", "EP"), (ending[1:], "EF")] if ending.startswith("었") else [(ending, tag(ending))]
                word = kiwi.join(morphemes)
                if word.startswith(base):
                    add(word, "접사")
    return forms


def main(swift, observed, out):
    text = open(swift, encoding="utf-8").read()
    block = re.search(r"particles: \[String\] = \[(.*?)\n    \]", text, re.S).group(1)
    particles = set(re.findall(r'"([^"]+)"', re.sub(r"//[^\n]*", "", block)))

    kiwi = Kiwi()
    forms = generated(kiwi)
    sources = {form: "형태" for form in forms}
    seen = 0
    for line in open(observed, encoding="utf-8").read().splitlines()[1:]:
        tail, kind, github, wiki, _ = line.split("\t")
        # Two syllables at least: one alone (제, 엔) ends too much Korean after a number or a slip.
        if kind in ("조사", "서술격", "접사") and int(github) + int(wiki) >= 3 and len(tail) >= 2 and tail not in NEVER and tail not in forms \
                and well_formed(kiwi, tail):
            forms[tail] = kind
            sources[tail] = "실제 글"
            seen += 1
    rows = sorted((f, k) for f, k in forms.items() if f not in particles)
    with open(out, "w", encoding="utf-8") as f:
        f.write("# Korean tails after an English word, beyond the particles in JosaSplit.swift.\n")
        f.write("# Made by Tools/langdata/make_tails.py (Kiwi paradigms + real text); see docs/mixed-words.md.\n")
        f.write("tail\tkind\tsource\n")
        for form, kind in rows:
            f.write(f"{form}\t{kind}\t{sources[form]}\n")
    by = {}
    for _, k in rows:
        by[k] = by.get(k, 0) + 1
    print(f"꼬리 {len(rows)}개 (조사 목록 {len(particles)}개 제외): {by}, 실제 글에서 더함 {seen}개 → {out}")


if __name__ == "__main__":
    main(*sys.argv[1:4])
