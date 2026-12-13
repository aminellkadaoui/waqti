using System;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Threading;

namespace Waqti.App;

/// <summary>Hidden `--snapshot file.png [--section prayer] [--theme light|dark] [--lang en]`: lays the main window out
/// off screen (never shown, no tray, no tracking, no notifications), saves it as a PNG at 2× and quits.
/// For comparing the interface with the Mac app's own `--snapshot`.</summary>
public static class Snapshot
{
    public static bool Requested(string[]? args) => args != null && (args.Contains("--snapshot") || args.Contains("--snapshot-all"));

    private static string? Arg(string[] a, string name)
    {
        var i = Array.IndexOf(a, name);
        return i >= 0 && i + 1 < a.Length ? a[i + 1] : null;
    }

    /// <summary>True in a snapshot run: nothing is saved (keys, settings touched by screens).</summary>
    public static bool Running { get; private set; }

    public static void Run(string[] args)
    {
        Running = true;
        Waqti.Core.Assistant.AssistantKeys.ReadOnly = true;
        Views.AssistantView.FakeChat = args.Contains("--fake-chat");
        Views.AssistantView.FakeChatReport = args.Contains("--fake-chat-report");
        Views.AssistantView.ChatTop = args.Contains("--chat-top");
        Views.BlocksView.DemoPreset = args.Contains("--demo-preset");
        // `--snapshot-all <dir> [--prefix win]`: every section in one run, saved as <prefix>-<theme>-<section>.png.
        var allDir = Arg(args, "--snapshot-all");
        var file = Arg(args, "--snapshot") ?? "";
        if (Arg(args, "--theme") is string theme && Application.Current is { } app)
            app.RequestedThemeVariant = theme == "light" ? ThemeVariant.Light : ThemeVariant.Dark;
        if (Application.Current is { } a2) Ui.ApplyTheme(a2.ActualThemeVariant == ThemeVariant.Dark);
        var state = new AppState();
        if (Arg(args, "--lang") is string lang) Waqti.Core.L.Load(lang);
        if (Arg(args, "--tab") is string tab && int.TryParse(tab, out var t)) Views.BlocksView.InitialTab = t;
        if (Arg(args, "--page") is string page && int.TryParse(page, out var pg)) Views.BlocksView.InitialPage = pg;
        if (Arg(args, "--report-period") is string rp) Views.PeriodReportView.InitialPeriod = rp;
        if (Arg(args, "--fake-away-picks") is string ap && int.TryParse(ap, out var picks)) Views.AwaySheet.InitialPicks = picks;
        state.Engine.Tick(DateTime.Now);
        if (Arg(args, "--fake-update") is string fu) Platform.Updater.Shared.Fake(fu);
        var main = new MainWindow(state, snapshot: true);
        if (args.Contains("--fake-whats-new")) { Platform.Updater.Shared.FakeWhatsNew(); Avalonia.Threading.Dispatcher.UIThread.Post(() => main.ShowPopup(new Views.WhatsNewPopup(), 520)); }
        if (args.Contains("--update-popup")) Avalonia.Threading.Dispatcher.UIThread.Post(() => main.ShowPopup(new Views.UpdatePopup(), 520, !Platform.Updater.Shared.Critical));
        // `--fake-service-card install|update`: the «فعّل الحظر في كل المتصفحات» card.
        if (Arg(args, "--fake-service-card") is string sc)
            Avalonia.Threading.Dispatcher.UIThread.Post(() => main.ShowPopup(new Views.ServiceCard(sc == "update" ? Waqti.Core.Blocking.ServiceCardLogic.Kind.Update : Waqti.Core.Blocking.ServiceCardLogic.Kind.Install), 500));
        if (Arg(args, "--section") is string sec && Enum.TryParse<AppSection>(sec, true, out var s)) main.Select(s, force: true);
        double w = 1312, h = 766;
        var size = new Size(w, h);
        var root = (Control)main.Content!;
        void Use(MainWindow m) { main = m; root = (Control)m.Content!; }
        void Layout() { main.Width = w; main.Height = h; main.Measure(size); main.Arrange(new Rect(size)); root.Measure(size); root.Arrange(new Rect(size)); main.UpdateLayout(); }
        Layout();
        // Give program icons and favicons a moment to load, then lay out again and save.
        var sections = allDir != null ? Enum.GetValues<AppSection>().ToList() : new System.Collections.Generic.List<AppSection>();
        var prefix = (Arg(args, "--prefix") ?? "win") + "-" + (Arg(args, "--theme") ?? "dark");
        void Save(string path)
        {
            Layout();
            if (root is Panel p) p.Background = main.Background;
            var px = new PixelSize((int)(w * 2), (int)(h * 2));
            using var bmp = new RenderTargetBitmap(px, new Vector(192, 192));
            bmp.Render(root);
            // Rendered on its own, a right-to-left window comes out mirrored: flip it back.
            if (main.FlowDirection == Avalonia.Media.FlowDirection.RightToLeft)
            {
                using var flipped = new RenderTargetBitmap(px, new Vector(192, 192));
                using (var ctx = flipped.CreateDrawingContext())
                using (ctx.PushTransform(new Matrix(-1, 0, 0, 1, w, 0)))
                    ctx.DrawImage(bmp, new Rect(0, 0, px.Width, px.Height), new Rect(size));
                flipped.Save(path);
            }
            else bmp.Save(path);
        }
        void Quit() { if (Application.Current?.ApplicationLifetime is IClassicDesktopStyleApplicationLifetime d) d.Shutdown(); }
        if (allDir == null)
        {
            DispatcherTimer.RunOnce(() => { Save(file); Quit(); }, TimeSpan.FromSeconds(2.5));
            return;
        }
        // One section after another; the first wait lets icons load.
        int i = 0;
        void Next()
        {
            if (i >= sections.Count) { Quit(); return; }
            var s = sections[i++];
            // A fresh window per section: an unshown window does not lay out replaced content again.
            var m = new MainWindow(state, snapshot: true);
            m.Select(s, force: true);
            Use(m);
            Layout();
            DispatcherTimer.RunOnce(() => { Save(System.IO.Path.Combine(allDir, $"{prefix}-{s.ToString().ToLowerInvariant()}.png")); Next(); }, TimeSpan.FromSeconds(i == 1 ? 2.5 : 0.6));
        }
        Next();
    }
}
