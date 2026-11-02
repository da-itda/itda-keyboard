namespace KeyboardItda.Engine;

/// <summary>Loads a language pack folder (LangPacks/ko-en, shared with the Mac) into a Decider.</summary>
public static class LanguagePack
{
    public static Decider Load(string folder)
    {
        string Read(string name) => File.ReadAllText(Path.Combine(folder, name));
        var decider = new Decider(KeyModel.Parse(Read("ko.ngram")), KeyModel.Parse(Read("en.ngram")),
                                  Lexicon.Parse(Read("ko.words")), Lexicon.Parse(Read("en.words")));
        if (File.Exists(Path.Combine(folder, "en.dict")))
            decider.DictionaryParticleLike = new HashSet<string>(Read("en.dict").Split('\n', StringSplitOptions.RemoveEmptyEntries),
                                                                 StringComparer.Ordinal);
        if (File.Exists(Path.Combine(folder, "tails.tsv"))) JosaSplitter.UseTails(Read("tails.tsv"));
        // The learned score over the rules; without it the rules decide alone.
        if (File.Exists(Path.Combine(folder, "score.tsv"))) decider.WordScoreModel = WordScore.Parse(Read("score.tsv"));
        return decider;
    }
}
