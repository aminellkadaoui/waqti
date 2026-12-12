using System;
using System.Collections.Generic;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Threading;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Platform;

/// <summary>At the adhan: a strong card that stays on top in the screen corner where Windows shows notifications
/// (bottom-right) and comes back every few minutes until «صلّيت», or until the prayer's on-time window ends
/// (Mac: PrayerNag). ✕ shrinks it to a small pill that stays on screen. The rules live in
/// <see cref="PrayerNagMachine"/>; this class only draws them.</summary>
public sealed class PrayerNag
{
    public static PrayerNag? Shared { get; private set; }

    private readonly AppState _s;
    public PrayerNagMachine Machine { get; }
    private Window? _win;
    private bool _collapsed;
    private DispatcherTimer? _clock;
    private readonly List<TextBlock> _late = new();

    public PrayerNag(AppState s)
    {
        _s = s;
        Machine = new PrayerNagMachine(s.PrayerLog, () => s.Settings.PrayerGrace, () => s.Settings.PrayerNagRepeat);
        Shared = this;
    }

    /// <summary>Height taken in the corner (so Waqti's small notices stack above it).</summary>
    public double CornerHeight => _win is { IsVisible: true } w ? w.Bounds.Height : 0;

    /// <summary>Called on every tick for each prayer whose adhan has passed: resumes after a restart within the window.</summary>
    public void Start(PrayerOccurrence occ)
    {
        if (Machine.Start(occ, DateTime.Now)) Show();
    }

    public void Tick()
    {
        if (Machine.Current == null) return;
        double idle = OperatingSystem.IsWindows() ? Win32.IdleSeconds() : 0;
        var (cmd, occ) = Machine.Tick(DateTime.Now, idle, (a, b) => _s.Events(a, b));
        switch (cmd)
        {
            case NagCommand.Show: Show(); break;
            case NagCommand.Stopped: Sounds.Stop(); Hide(); break;
            case NagCommand.PrayedOnTime:
                Sounds.Stop();
                Hide();
                if (occ is PrayerOccurrence o)
                    Notifier.Show(L.T("تقبّل الله"), L.T("سُجّلت صلاة %@ في وقتها.", o.Prayer.LocalizedName()), NotifyKind.Info);
                break;
        }
    }

    private void Show()
    {
        if (Machine.Current == null) return;
        Machine.Shown(DateTime.Now);
        Sounds.Play(SoundSlot.Adhan);
        _collapsed = false;
        Render();
    }

    private void Prayed() { Sounds.Stop(); Machine.Answer(true); Hide(); Answered?.Invoke(); }

    /// <summary>After «صلّيت» (or the prayer was counted another way): a paused session can offer «استئناف».</summary>
    public event Action? Answered;
    private void Going() { Sounds.Stop(); Machine.Going(DateTime.Now); Hide(); }
    private void Toggle() { _collapsed = !_collapsed; Render(); }

    private void Hide()
    {
        _clock?.Stop();
        _clock = null;
        _win?.Hide();
        Notifier.Restack();
    }

    /// <summary>«استئناف الجلسة»: after the prayer, continue the session (or quick focus) that stopped for it.</summary>
    public sealed record ResumeOffer(string Title, string? Prayer, int MinutesLeft, Action Resume, Action End);
    private ResumeOffer? _offer;

    public void OfferResume(ResumeOffer offer)
    {
        _offer = offer;
        if (Machine.Current == null) Render();
    }

    public void CloseResume()
    {
        if (_offer == null) return;
        _offer = null;
        if (Machine.Current == null) Hide();
    }

    public static Control ResumeCard(ResumeOffer offer, Action close)
    {
        var title = offer.Prayer != null ? L.T("تقبّل الله · الجلسة متوقفة لصلاة %@", offer.Prayer) : L.T("الجلسة متوقفة للصلاة");
        var x = Ui.IconBtn("xmark", close, L.T("أبقِها متوقفة الآن"), 10);
        var head = Ui.Bar(new Control[] { Ui.Glyph("pause", 30, Ui.Accent), Ui.V(3, Ui.T(title, 15, FontWeight.Bold), Ui.Caption($"«{offer.Title}»")) }, new Control[] { x });
        var resume = Ui.Btn(L.T("استئناف الجلسة (بقي %lld د)", offer.MinutesLeft), offer.Resume, prominent: true);
        var end = Ui.Btn(L.T("إنهاء الجلسة"), offer.End);
        resume.HorizontalAlignment = HorizontalAlignment.Stretch; end.HorizontalAlignment = HorizontalAlignment.Stretch;
        return new Border
        {
            Width = 440, Padding = new Thickness(16, 14), CornerRadius = new CornerRadius(16), Background = Ui.Surface,
            BorderBrush = Ui.Line, BorderThickness = new Thickness(1), Margin = new Thickness(6),
            Child = Ui.V(12, head, Ui.Row(8, resume, end)),
        };
    }

    private void Render()
    {
        if (Machine.Current is not PrayerOccurrence o)
        {
            if (_offer == null) return;
            ShowContent(ResumeCard(_offer, CloseResume));
            return;
        }
        _late.Clear();
        Control content = _collapsed
            ? Pill(o.Prayer.LocalizedName(), o.Date, Toggle, Hide, _late)
            : Card(o.Prayer.LocalizedName(), o.Date, Machine.Caught, Prayed, Going, Hide, Toggle, _late);
        ShowContent(content);
        UpdateLate();
        if (_clock == null)
        {
            _clock = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _clock.Tick += (_, _) => UpdateLate();
            _clock.Start();
        }
    }

    private void ShowContent(Control content)
    {
        if (_win == null)
        {
            _win = new Window
            {
                SystemDecorations = SystemDecorations.None, Topmost = true, ShowActivated = false, ShowInTaskbar = false,
                CanResize = false, SizeToContent = SizeToContent.WidthAndHeight, Background = Brushes.Transparent,
                TransparencyLevelHint = new[] { WindowTransparencyLevel.Transparent },
                WindowStartupLocation = WindowStartupLocation.Manual,
            };
            _win.PropertyChanged += (_, e) => { if (e.Property == Window.ClientSizeProperty) Place(); };
            // It is not a window you close: Alt+F4 only hides it until the next reminder.
            _win.Closing += (_, e) => { if (!App.Quitting) { e.Cancel = true; Hide(); } };
        }
        _win.FlowDirection = L.IsRightToLeft ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
        _win.Content = content;
        if (!_win.IsVisible) _win.Show();
        _win.Topmost = false; _win.Topmost = true;
        Place();
    }

    private void UpdateLate()
    {
        if (Machine.Current is not PrayerOccurrence o) return;
        foreach (var t in _late) t.Text = LateText(o.Date, DateTime.Now);
    }

    private void Place()
    {
        var w = _win;
        var screen = w?.Screens.Primary;
        if (w == null || screen == null) return;
        var area = screen.WorkingArea;
        double scale = screen.Scaling;
        int width = (int)(w.Bounds.Width * scale), height = (int)(w.Bounds.Height * scale);
        int m = (int)(12 * scale);
        w.Position = new PixelPoint(area.Right - width - m, area.Bottom - height - m);
        Notifier.Restack();
    }

    // MARK: Views (also used by the headless screenshot check)

    /// <summary>Red counter: how long since the adhan, i.e. how long the prayer has been delayed.</summary>
    public static string LateText(DateTime adhan, DateTime now)
    {
        int t = Math.Max(0, (int)(now - adhan).TotalSeconds);
        return L.T("متأخر %@", $"{t / 60}:{t % 60:00}");
    }

    private static Image AdhanIcon(double size)
    {
        var img = new Image { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center };
        using var s = typeof(PrayerNag).Assembly.GetManifestResourceStream("Waqti.Assets.adhan.png");
        if (s != null) img.Source = new Bitmap(s);
        return img;
    }

    private static TextBlock Late(DateTime adhan, List<TextBlock> sink)
    {
        var t = Ui.T(LateText(adhan, DateTime.Now), 12, FontWeight.SemiBold, Ui.Red);
        t.FontFeatures = new FontFeatureCollection { FontFeature.Parse("tnum") };
        sink.Add(t);
        return t;
    }

    private static Button CloseCircle(double size, Action onClick, string tip)
    {
        var b = Ui.Plain(new Border
        {
            Width = size, Height = size, CornerRadius = new CornerRadius(size / 2), Background = Ui.FillStrong,
            Child = new TextBlock { Text = "✕", FontSize = size * 0.45, FontWeight = FontWeight.Bold, Foreground = Ui.Secondary, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
        }, onClick, tip);
        b.Padding = new Thickness(0);
        b.VerticalAlignment = VerticalAlignment.Top;
        return b;
    }

    private static Button ActionButton(string text, IBrush bg, IBrush fg, Action onClick, string? tip = null, FontWeight weight = FontWeight.SemiBold)
    {
        var b = new Button
        {
            Content = new TextBlock { Text = text, FontSize = 13, FontWeight = weight, Foreground = fg, HorizontalAlignment = HorizontalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis },
            Background = bg, BorderThickness = new Thickness(0), CornerRadius = new CornerRadius(8), MinHeight = 32,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center, Margin = new Thickness(4, 0), Cursor = new Avalonia.Input.Cursor(Avalonia.Input.StandardCursorType.Hand),
        };
        if (tip != null) ToolTip.SetTip(b, tip);
        b.Click += (_, _) => onClick();
        return b;
    }

    public static Control Card(string prayer, DateTime adhan, bool caught, Action prayed, Action going, Action later, Action toggle, List<TextBlock> lateSink)
    {
        var texts = Ui.V(3,
            Ui.T(L.T("حان وقت صلاة %@ · قم للصلاة", prayer), 15, FontWeight.Bold, wrap: true),
            caught ? Ui.T(L.T("قلت إنك ذاهب، لكن الماوس ما زال يتحرك."), 12, FontWeight.SemiBold, Ui.Orange, wrap: true) : null,
            Ui.T(L.T("الأذان %@ · سأذكّرك حتى تصلّي.", Format.Clock(adhan)), 12, FontWeight.Normal, Ui.Secondary, wrap: true),
            Late(adhan, lateSink));
        texts.VerticalAlignment = VerticalAlignment.Center;
        var close = CloseCircle(22, toggle, L.T("صغّره الآن، وسيبقى ظاهرًا صغيرًا حتى تصلّي"));
        var icon = AdhanIcon(42);
        icon.Margin = new Thickness(0, 0, 12, 0);
        DockPanel.SetDock(icon, Dock.Left);
        DockPanel.SetDock(close, Dock.Right);
        close.Margin = new Thickness(8, 0, 0, 0);
        var top = new DockPanel { Children = { icon, close, texts } };

        var buttons = new UniformGrid { Rows = 1, Columns = 3, Margin = new Thickness(-4, 0) };
        buttons.Children.Add(ActionButton(L.T("صلّيت"), Ui.Accent, Brushes.White, prayed));
        buttons.Children.Add(ActionButton(L.T("أنا ذاهب الآن"), Ui.Tint(Ui.Green, 0.85), Brushes.White, going,
            L.T("اترك الجهاز وصلِّ؛ عند عودتك تُسجَّل الصلاة في وقتها تلقائيًا")));
        buttons.Children.Add(ActionButton(L.T("ذكّرني بعد قليل"), Ui.FillStrong, Ui.Primary, later, null, FontWeight.Medium));

        return new Border
        {
            Width = 440, Padding = new Thickness(16, 14), CornerRadius = new CornerRadius(16),
            Background = Ui.Hex("#2C2C2E"), BorderBrush = Ui.Alpha("#FFFFFF", 0.12), BorderThickness = new Thickness(1),
            Child = Ui.V(12, top, buttons),
        };
    }

    /// <summary>Small reminder that stays on screen; click to open the card again.</summary>
    public static Control Pill(string prayer, DateTime adhan, Action open, Action close, List<TextBlock> lateSink)
    {
        var late = Late(adhan, lateSink);
        DockPanel.SetDock(late, Dock.Right);
        var icon = AdhanIcon(24);
        icon.Margin = new Thickness(0, 0, 8, 0);
        DockPanel.SetDock(icon, Dock.Left);
        var title = Ui.T(L.T("%@ · لم تصلِّ بعد", prayer), 13, FontWeight.SemiBold);
        title.TextTrimming = TextTrimming.CharacterEllipsis;
        var openBtn = Ui.Plain(new DockPanel { Children = { icon, late, title }, LastChildFill = true }, open, L.T("افتح التذكير"));
        openBtn.Padding = new Thickness(0);
        openBtn.HorizontalAlignment = HorizontalAlignment.Stretch;
        var x = CloseCircle(20, close, L.T("إخفاء الآن · سأذكّرك بعد قليل"));
        x.VerticalAlignment = VerticalAlignment.Center;
        x.Margin = new Thickness(8, 0, 0, 0);
        DockPanel.SetDock(x, Dock.Right);
        return new Border
        {
            Width = 290, Height = 44, Padding = new Thickness(12, 0, 10, 0), CornerRadius = new CornerRadius(22),
            Background = Ui.Hex("#2C2C2E"), BorderBrush = Ui.Alpha("#FFFFFF", 0.14), BorderThickness = new Thickness(1),
            Child = new DockPanel { Children = { x, openBtn } },
        };
    }
}
