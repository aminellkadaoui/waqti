using System.Collections.Generic;
using Waqti.Core;
using Waqti.Core.Blocking;
using Xunit;

namespace Waqti.Tests;

/// <summary>Updates (version compare, `&lt;!-- critical --&gt;`, skip) and the «فعّل الحظر في كل المتصفحات» card,
/// the same cases as the Mac's UpdaterTests / ServiceCardTests.</summary>
public class UpdateServiceTests
{
    private sealed record R(string Version, string? Body, bool Zip = true);

    private static (R release, bool critical)? Offer(List<R> list, string current, string? skipped, bool manual) =>
        UpdateLogic.Offer(list, r => r.Version, r => r.Body, r => r.Zip, current, skipped, manual);

    [Fact]
    public void VersionCompare()
    {
        Assert.True(UpdateLogic.IsNewer("v0.2.27", "0.2.26"));
        Assert.True(UpdateLogic.IsNewer("0.10.0", "0.9.9"));
        Assert.False(UpdateLogic.IsNewer("0.2.26", "0.2.26"));
        Assert.False(UpdateLogic.IsNewer("0.2.25", "0.2.26"));
    }

    [Fact]
    public void CriticalMarker()
    {
        Assert.True(UpdateLogic.IsCritical("<!-- critical -->\n## ✨ جديد\n- x"));
        Assert.True(UpdateLogic.IsCritical("## ✨ جديد <!--critical-->"));
        Assert.True(UpdateLogic.IsCritical("<!--   CRITICAL   -->"));
        Assert.False(UpdateLogic.IsCritical("critical fixes"));
        Assert.False(UpdateLogic.IsCritical("<!-- not critical yet -->"));
        Assert.False(UpdateLogic.IsCritical(null));
        Assert.Equal("## ✨ جديد \n- x", UpdateLogic.StripComments("## ✨ جديد <!-- critical -->\n- x"));
    }

    [Fact]
    public void SkipAndCritical()
    {
        var plain = new List<R> { new("0.3.0", "- a") };
        Assert.Null(Offer(plain, "0.2.9", "0.3.0", manual: false));
        Assert.NotNull(Offer(plain, "0.2.9", null, manual: false));
        Assert.NotNull(Offer(plain, "0.2.9", "0.3.0", manual: true));
        Assert.Null(Offer(plain, "0.3.0", null, manual: true));
        // No Windows zip: nothing to install.
        Assert.Null(Offer(new List<R> { new("0.3.0", "- a", Zip: false) }, "0.2.9", null, manual: true));

        var crit = new List<R> { new("0.2.27", "## ✨ جديد <!-- critical -->\n- x"), new("0.2.26", "- y") };
        var o = Offer(crit, "0.2.25", "0.2.27", manual: false);
        Assert.Equal("0.2.27", o?.release.Version);
        Assert.True(o?.critical);

        // An older critical release still makes the newest one required; past it, a normal skippable update.
        var older = new List<R> { new("0.2.28", "- z"), new("0.2.27", "<!-- critical -->") };
        Assert.True(Offer(older, "0.2.26", "0.2.28", manual: false)?.critical);
        Assert.Null(Offer(older, "0.2.27", "0.2.28", manual: false));
        Assert.False(Offer(older, "0.2.27", "0.2.28", manual: true)?.critical);
    }

    [Fact]
    public void ServiceCard()
    {
        Assert.Null(ServiceCardLogic.Card(installed: false, outdated: false, onboarded: false, never: false));
        Assert.Equal(ServiceCardLogic.Kind.Install, ServiceCardLogic.Card(false, false, true, false));
        Assert.Null(ServiceCardLogic.Card(false, false, true, never: true));
        Assert.Null(ServiceCardLogic.Card(true, false, true, false));
        Assert.Equal(ServiceCardLogic.Kind.Update, ServiceCardLogic.Card(true, outdated: true, onboarded: true, never: true));
    }
}
