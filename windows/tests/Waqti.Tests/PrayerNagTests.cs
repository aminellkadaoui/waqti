using System;
using System.Collections.Generic;
using System.IO;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;
using Xunit;

namespace Waqti.Tests;

public class PrayerNagTests
{
    public PrayerNagTests() => L.Load("ar");

    private static readonly DateTime Adhan = new(2026, 12, 12, 13, 30, 0);
    private static PrayerOccurrence Dhuhr => new(PrayerName.Dhuhr, Adhan, "الرباط");

    private static string TempDir()
    {
        var d = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(d);
        return d;
    }

    private static (PrayerNagMachine m, PrayerLogStore log) Make()
    {
        var log = new PrayerLogStore(TempDir());
        return (new PrayerNagMachine(log, () => 60, () => 5), log);
    }

    private static readonly Func<DateTime, DateTime, IReadOnlyList<ActivityEvent>> NoEvents = (_, _) => new List<ActivityEvent>();

    [Fact]
    public void ComesBackEveryFiveMinutesUntilPrayed()
    {
        var (m, log) = Make();
        Assert.True(m.Start(Dhuhr, Adhan));
        m.Shown(Adhan);
        Assert.False(m.Start(Dhuhr, Adhan.AddSeconds(2)));                       // already running
        Assert.Equal(NagCommand.None, m.Tick(Adhan.AddMinutes(4), 0, NoEvents).command);
        Assert.Equal(NagCommand.Show, m.Tick(Adhan.AddMinutes(5), 0, NoEvents).command);
        m.Answer(true);
        Assert.True(log.Manual[Dhuhr.Id]);
        Assert.Null(m.Current);
        Assert.False(m.Start(Dhuhr, Adhan.AddMinutes(6)));                       // answered: no more reminders
    }

    [Fact]
    public void NoAnswerByTheEndOfTheWindowIsNotPrayed()
    {
        var (m, log) = Make();
        m.Start(Dhuhr, Adhan); m.Shown(Adhan);
        // Busy at the computer the whole hour.
        var busy = new List<ActivityEvent> { new() { Start = Adhan.AddMinutes(-20), End = Adhan.AddMinutes(61), BundleId = "code.exe" } };
        Assert.Equal(NagCommand.Stopped, m.Tick(Adhan.AddMinutes(61), 0, (_, _) => busy).command);
        Assert.False(log.Manual[Dhuhr.Id]);
    }

    [Fact]
    public void APrayerLengthBreakSeenByTrackingIsNotAFault()
    {
        var (m, log) = Make();
        m.Start(Dhuhr, Adhan); m.Shown(Adhan);
        var evs = new List<ActivityEvent>
        {
            new() { Start = Adhan.AddMinutes(-20), End = Adhan.AddMinutes(3), BundleId = "code.exe" },
            new() { Start = Adhan.AddMinutes(15), End = Adhan.AddMinutes(61), BundleId = "code.exe" },
        };
        Assert.Equal(NagCommand.Stopped, m.Tick(Adhan.AddMinutes(61), 0, (_, _) => evs).command);
        Assert.False(log.Manual.ContainsKey(Dhuhr.Id));
    }

    [Fact]
    public void GoingButStillUsingTheMouseIsCaught()
    {
        var (m, _) = Make();
        m.Start(Dhuhr, Adhan); m.Shown(Adhan);
        m.Going(Adhan.AddMinutes(1));
        Assert.Equal(NagCommand.None, m.Tick(Adhan.AddMinutes(1).AddSeconds(60), 2, NoEvents).command);
        Assert.Equal(NagCommand.Show, m.Tick(Adhan.AddMinutes(1).AddSeconds(92), 2, NoEvents).command);
        Assert.True(m.Caught);
        Assert.Null(m.GoingSince);
    }

    [Fact]
    public void GoingThenIdleThenBackCountsAsPrayedOnTime()
    {
        var (m, log) = Make();
        m.Start(Dhuhr, Adhan); m.Shown(Adhan);
        var g = Adhan.AddMinutes(2);
        m.Going(g);
        Assert.Equal(NagCommand.None, m.Tick(g.AddSeconds(130), 125, NoEvents).command);
        Assert.True(m.WentAway);
        Assert.Equal(NagCommand.None, m.Tick(g.AddMinutes(8), 400, NoEvents).command);   // still away: no reminder meanwhile
        var (cmd, occ) = m.Tick(g.AddMinutes(9), 1, NoEvents);
        Assert.Equal(NagCommand.PrayedOnTime, cmd);
        Assert.Equal(Dhuhr.Id, occ?.Id);
        Assert.True(log.Manual[Dhuhr.Id]);
    }

    [Fact]
    public void ResumesAfterRestartOnlyInsideTheWindow()
    {
        var (m, _) = Make();
        Assert.True(m.Start(Dhuhr, Adhan.AddMinutes(40)));
        var (m2, _) = Make();
        Assert.False(m2.Start(Dhuhr, Adhan.AddMinutes(60)));
    }

    [Fact]
    public void SoundPresetsAndAdhanFile()
    {
        var dir = TempDir();
        var st = Settings.Load(dir);
        Assert.Equal("default", SoundPrefs.Matching(st)?.Id);
        SoundPrefs.Apply(st, SoundPrefs.Presets[4]);
        Assert.Equal(SoundPrefs.None, SoundPrefs.Value(Settings.Load(dir), SoundSlot.Adhan));   // saved
        Assert.Equal("silent", SoundPrefs.Matching(st)?.Id);
        SoundPrefs.Set(st, SoundSlot.Prep, "chimes");
        Assert.Null(SoundPrefs.Matching(st));

        var src = Path.Combine(dir, "my adhan.MP3");
        File.WriteAllText(src, "x");
        var copied = SoundPrefs.ImportAdhan(src, dir);
        Assert.Equal("adhan.mp3", Path.GetFileName(copied));
        Assert.Equal(copied, SoundPrefs.AdhanFile(dir));
        var src2 = Path.Combine(dir, "other.m4a");
        File.WriteAllText(src2, "y");
        SoundPrefs.ImportAdhan(src2, dir);
        Assert.Equal("adhan.m4a", Path.GetFileName(SoundPrefs.AdhanFile(dir)));
        Assert.Single(Directory.GetFiles(SoundPrefs.SoundsFolder(dir)));
    }
}
