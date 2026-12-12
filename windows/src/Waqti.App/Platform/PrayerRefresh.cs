using System;
using System.Threading.Tasks;
using Avalonia.Threading;
using Waqti.Core;
using Waqti.Core.Prayer;

namespace Waqti.App.Platform;

/// <summary>Runs the automatic prayer refresh (the Mac's PrayerAutoRefresh.run): the fetch off the UI thread, the result
/// applied on it. Never in snapshot runs.</summary>
public static class PrayerRefresh
{
    /// <summary>Raised on the UI thread when a refresh starts or ends (the banner and the Prayer screen update).</summary>
    public static event Action? Changed;

    public static async Task RunAsync(AppState s, bool force = false)
    {
        if (Snapshot.Running) return;
        var source = s.Settings.CurrentPrayerSource;
        if (s.Prayers.Refreshing || !PrayerAutoRefresh.Needed(source, s.Prayers, s.Settings.PrayerLastFetch ?? s.Settings.YabiladiLastFetch, force)) return;
        s.Prayers.Refreshing = true;
        Changed?.Invoke();
        try
        {
            var months = await Task.Run(() => PrayerFetch.MonthsAsync(source!));
            await Dispatcher.UIThread.InvokeAsync(() =>
            {
                foreach (var m in months) s.Prayers.Add(m);
                s.Settings.PrayerLastFetch = DateTime.Today;
                s.Settings.Save();
                s.Prayers.RefreshFailed = false;
                s.Prayers.RefreshError = null;
            });
        }
        catch (Exception e)
        {
            await Dispatcher.UIThread.InvokeAsync(() => { s.Prayers.RefreshFailed = true; s.Prayers.RefreshError = e.Message; });
        }
        finally
        {
            await Dispatcher.UIThread.InvokeAsync(() => { s.Prayers.Refreshing = false; Changed?.Invoke(); });
        }
    }
}
