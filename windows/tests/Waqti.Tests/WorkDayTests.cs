using System;
using System.Linq;
using Waqti.Core.Tracking;
using Xunit;

public class WorkDayTests
{
    static DateTime At(int d, int h, int m = 0) => new(2026, 12, d, h, m, 0);

    [Fact]
    public void DayBeginsAtFajr()
    {
        try
        {
            WorkDay.SetFajr(new[] { At(13, 5, 50), At(14, 5, 50), At(15, 5, 50) });
            Assert.Equal(At(13, 0), WorkDay.Label(At(14, 2), DayBegins.Fajr));   // up late: still yesterday
            Assert.Equal(At(14, 0), WorkDay.Label(At(14, 6), DayBegins.Fajr));
            Assert.Equal(At(14, 0), WorkDay.Label(At(14, 2), DayBegins.Midnight));
            Assert.Equal(At(20, 5, 50), WorkDay.Boundary(At(20, 0), DayBegins.Fajr));  // nearest known day
            var s = WorkDay.Slices(At(13, 23), At(14, 7));
            if (WorkDay.Mode == DayBegins.Fajr)
            {
                Assert.Equal(new[] { At(13, 0), At(14, 0) }, s.Select(x => x.label));
                Assert.Equal(At(14, 5, 50), s[0].end);
            }
        }
        finally { WorkDay.SetFajr(Array.Empty<DateTime>()); }
    }
}
