using KeyboardItda.Engine;

namespace KeyboardItda.Engine.Tests;

public class SmokeTests
{
    [Theory]
    [InlineData("dkssudgktpdy", "안녕하세요")]
    [InlineData("rkatkgkqslek", "감사합니다")]
    [InlineData("ehoT", "됐")]
    [InlineData("rk", "가")]
    public void ComposesTwoSetKorean(string keys, string expected) =>
        Assert.Equal(expected, TwoSetKorean.Compose(KeyStroke.Keys(keys)!));

    [Fact]
    public void DecomposesBack() =>
        Assert.Equal("dkssudgktpdy", KeyStroke.TypedText(TwoSetKorean.Decompose("안녕하세요")!));
}
