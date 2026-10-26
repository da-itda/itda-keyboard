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
