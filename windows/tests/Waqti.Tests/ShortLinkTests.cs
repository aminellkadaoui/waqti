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
    }
}
