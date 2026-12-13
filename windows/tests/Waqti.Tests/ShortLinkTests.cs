using Waqti.Core;
using Xunit;

namespace Waqti.Tests;

public class ShortLinkTests
{
    [Fact]
    public void ShortensLongLinksInTheMiddle()
    {
        Assert.Equal("youtube.com", ShortLink.Of("https://www.youtube.com/"));
        var s = ShortLink.Of("https://app.notion.com/p/02-d783448bb20d82b584bf81f3feacaf2atab");
        Assert.True(s.Length <= 34);
        Assert.StartsWith("app.notion.com/", s);
        Assert.Contains("…", s);
        Assert.EndsWith("atab", s);
        Assert.Equal("Xcode", ShortLink.Chip("Xcode"));
        var c = ShortLink.Chip("https://app.notion.com/p/02-d783448bb20d82b584bf81f3feacaf2atab(4) 02 | Notion");
        Assert.StartsWith("app.notion.com/", c);
        Assert.True(c.Length <= 34);
    }
}

public class BusyProviderTests
{
    [Fact]
    public void BusyAndLighter()
    {
        Assert.True(Waqti.Core.Assistant.AIClient.IsBusy(503));
        Assert.False(Waqti.Core.Assistant.AIClient.IsBusy(429));
        Assert.Equal("gemini-flash-lite-latest", Waqti.Core.Assistant.AIClient.LighterModel("gemini-flash-latest", Waqti.Core.Assistant.AIProvider.Gemini));
        Assert.Null(Waqti.Core.Assistant.AIClient.LighterModel("qwen3", Waqti.Core.Assistant.AIProvider.Ollama));
    }
}
