# ko-en language pack: sources

Built by `Tools/langpack` (`langpack build data/raw LangPacks/ko-en`) from word counts only;
no source text is included.

| File | What | Source | License |
|---|---|---|---|
| `ko.words`, `ko.ngram` | Korean eojeol counts (≥ 3) and key 4-gram counts | Korean Wikipedia, dump part 1 (pages 1–82407), `kowiki-latest-pages-articles-multistream1`, 2026-10 | CC BY-SA 4.0 |
| `en.words`, `en.ngram` | English word frequencies per billion words and key 4-gram counts | wordfreq 3.1.1 by Robyn Speer, https://github.com/rspeer/wordfreq | data CC BY-SA 4.0 (code Apache-2.0) |

As derived data, these four files are under CC BY-SA 4.0. `/usr/share/dict/words` (macOS)
is read at build time only, to keep real English words that also spell Korean; it is not
included.

To rebuild:

```
Tools/langdata/extract_kowiki.py <kowiki dump part> data/raw/ko     # python3 -I
data/.venv/bin/python -I Tools/langdata/export_wordfreq_en.py data/raw/en
swift run -c release --package-path Tools/langpack langpack build data/raw LangPacks/ko-en
swift run -c release --package-path Tools/langpack langpack eval LangPacks/ko-en data/raw
```

## en.dict

macOS `/usr/share/dict/words`(Webster's Second International, 1934, 퍼블릭 도메인)에서 끝이 조사 키로 읽히는 단어(york, dark, network 등 486개)만 소문자로 뽑은 목록. 이 단어들은 조사로 나누지 않는다. 만들기: `langpack dictwords LangPacks/ko-en/en.dict`.

## score.tsv

규칙 판정 위에 얹는 점수(신호 19개 가중치, 로지스틱 회귀)와 기준값. 학습 자료는 한국어 위키백과(CC BY-SA 4.0) 학습용 문서 16,000문장과 위 영어 단어 목록에서 사용 빈도로 뽑은 4,000줄을 5가지 습관으로 친 것(1% 오타 포함, 단어 내용은 들어 있지 않고 가중치 숫자만 들어 있음). 만들기:

```
langpack build data/raw data/train-pack --holdout --hide
langpack gen data/train-pack data/train/sentences.tsv data/train/examples.tsv --english 4000 --raw data/raw --typos 0.01
langpack gen data/eval-pack data/train/validation_sentences.tsv data/train/validation.tsv --english 300 --all-english --seed 1028 --raw data/raw --typos 0.01
langpack score data/train-pack data/train/examples.tsv data/eval-pack data/train/validation.tsv --with-baseline --cost 10 --keep-below 0.5 --write LangPacks/ko-en/score.tsv
```
