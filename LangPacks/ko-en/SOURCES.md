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

macOS `/usr/share/dict/words`(Webster's Second International, 1934, 퍼블릭 도메인)에서 끝이 조사 키로 읽히는 단어(york, dark, network 등, tails.tsv의 꼬리 포함 672개)만 소문자로 뽑은 목록. 이 단어들은 조사로 나누지 않는다. 만들기: `langpack dictwords LangPacks/ko-en/en.dict`.

## 대화체 낱말 (ko.words·ko.ngram에 더함)

위키백과에 없는 대화체 낱말(굳, 걍, 노잼, 재밌다)을 위해 두 공개 자료의 학습용 절반에서 한글 어절을 세어 더함(가중치 1, 전체 한국어의 약 8%). 검증용 절반은 세지 않음.

- NSMC(네이버 영화 리뷰, https://github.com/e9t/nsmc): CC0 1.0. `ratings_train.txt`만 사용(`ratings_test.txt`는 검증용)
- Chatbot_data(songys, https://github.com/songys/Chatbot_data): MIT License, Copyright (c) 2018 songys. 줄 해시로 10분의 1은 검증용

만들기: `python3 -I Tools/langdata/count_chat_words.py data/raw/chat data/raw/ko/chat_eojeol_train.tsv` 뒤 `langpack build`.

## score.tsv

규칙 판정 위에 얹는 점수(신호 19개 가중치, 로지스틱 회귀)와 기준값(`threshold` 바꿈, `keep_below` 규칙 변환 되돌림). 학습 자료는 한국어 위키백과(CC BY-SA 4.0) 학습용 문서 16,000문장과 위 영어 단어 목록에서 사용 빈도로 뽑은 4,000줄을 5가지 습관으로 친 것(1% 오타 포함). 가중치 숫자만 들어 있음. 대화체 문장을 섞어 학습하면 영어 복원이 떨어져(98.4→97.3%) 넣지 않음 — 대화체는 낱말 목록과 채팅 자모 규칙으로 반영. 만들기:

```
langpack build data/raw data/train-pack --holdout --hide
langpack gen data/train-pack data/train/sentences.tsv data/train/examples.tsv --english 4000 --raw data/raw --typos 0.01
langpack gen data/eval-pack data/train/all_validation_sentences.tsv data/train/validation.tsv --english 300 --all-english --seed 1028 --raw data/raw --typos 0.01
langpack score data/train-pack data/train/examples.tsv data/eval-pack data/train/validation.tsv --with-baseline --cost 10 --keep-below 0.5 --write LangPacks/ko-en/score.tsv
```

## tails.tsv

영어 바로 뒤에 붙는 한국어 꼬리(조사 목록 밖의 서술격·하다·되다·접사와 드문 조사) 766꼴. 손으로 만든 목록이 아니라 다음 두 가지로 만든다(`docs/mixed-words.md` 4-1).

- 형태소 규칙: Kiwi(kiwipiepy, https://github.com/bab2min/kiwipiepy)로 "어간 + 선어말어미 + 어미"와 "접사 + 조사"를 이어 만들고 다시 분석해 문법 조각만으로 읽히는 꼴만 남김. 어떤 어미가 어떤 선어말어미 뒤에 오는지는 `Tools/langdata/make_tails.py`에 적은 한국어 문법 규칙.
- 실제 쓰임: 한국어 GitHub 이슈 5,601개(`Tools/langdata/fetch_github_ko.sh`, 2026-11-02 검색 API)와 위키백과 덤프에서 영어 뒤에 붙은 꼬리를 세어, 세 번 이상 나온 두 글자 이상 조사·서술격 꼴을 더함. 꼬리 꼴과 개수만 쓰고 원문은 넣지 않음.

만들기: `data/.venv/bin/python -I Tools/langdata/mixed_tails.py data/raw/github-ko <kowiki dump> Packages/KeyboardItdaEngine/Sources/Decision/JosaSplit.swift --out data/raw/mixed-tails.tsv --tokens data/raw/mixed-tokens.tsv` 뒤 `Tools/langdata/make_tails.py ... LangPacks/ko-en/tails.tsv`, 그다음 `langpack dictwords LangPacks/ko-en/en.dict`(꼬리로 끝나는 사전 단어는 나누지 않음).

## collisions.tsv

키가 두 언어 모두 단어가 되는 경우(sms 는, to 새) 277개. 위 영어 단어 목록(빌드 전 원본, wordfreq)과 `ko.words`에서 양쪽 모두 백만 단어당 0.5번 이상인 키, 그리고 영어 뒤에 띄어 쓰는 조사. 키와 두 읽기만 들어 있음. 앱은 이 키를 고칠 때만 앞뒤 단어를 이 Mac에 남긴다(`NeighborJournal`). 만들기: `langpack collisions LangPacks/ko-en --english data/raw/en/words.tsv --out docs/collisions --pack-list LangPacks/ko-en/collisions.tsv` (분석은 `docs/collisions.md`).
