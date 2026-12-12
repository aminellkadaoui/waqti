using System;
using System.Collections.Generic;
using System.Linq;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>The challenges that open a locked block (the Mac's UnlockSheet): random text, math problems, the other
/// person's password, or a typed reason. Typing only: paste and drops are refused.</summary>
public sealed class UnlockSheet : UserControl
{
    private readonly Action _onUnlock;
    private readonly BlockList _block;
    private List<MathProblem> _problems = new();
    private int _index;
    private string? _message;
    private bool _showReasons;

    public UnlockSheet(Guid id, Action onUnlock)
    {
        _onUnlock = onUnlock;
        _block = AppState.Shared.Engine.Blocks.FirstOrDefault(b => b.Id == id)?.Clone() ?? BlockList.New("");
        _problems = MathChallenge.Problems(_block.Lock.Math, _block.Lock.MathProblems);
        Padding = new Thickness(22);
        Render();
    }

    private void Render() => Content = _block.Lock.Kind switch
    {
        LockKind.Math => MathView(),
        LockKind.OtherPassword => PasswordView(),
        LockKind.Reason => ReasonView(),
        _ => TextView(),
    };

    private void Open() { MainWindow.Current.ClosePopup(); _onUnlock(); }

    private static Control Buttons(string title, Button action) =>
        Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) }, new Control[] { action });

    /// <summary>A field that accepts typing only: Ctrl+V / Shift+Insert, the context menu and multi-character inserts are refused.</summary>
    public static TextBox TypeOnly(TextBox tb)
    {
        tb.ContextFlyout = null;
        tb.AddHandler(KeyDownEvent, (object? _, KeyEventArgs e) =>
        {
            if (e.Key == Key.V && (e.KeyModifiers & (KeyModifiers.Control | KeyModifiers.Meta)) != 0) e.Handled = true;
            if (e.Key == Key.Insert && (e.KeyModifiers & KeyModifiers.Shift) != 0) e.Handled = true;
        }, RoutingStrategies.Tunnel);
        var previous = tb.Text ?? "";
        tb.TextChanged += (_, _) =>
        {
            var t = tb.Text ?? "";
            if (!LockText.IsTypedEdit(previous, t)) { tb.Text = previous; return; }
            previous = t;
        };
        return tb;
    }

    // Random text

    private Control TextView()
    {
        var target = LockCheck.RandomText(_block.Lock.TextLength);
        var mono = new FontFamily("Cascadia Mono, Consolas, Menlo, monospace");
        var count = Ui.Caption($"0 / {target.Length}");
        var open = Ui.Btn(L.T("فتح"), Open, prominent: true);
        open.IsEnabled = false;
        var typed = TypeOnly(new TextBox
        {
            AcceptsReturn = false, TextWrapping = TextWrapping.Wrap, Height = 100, FontFamily = mono, FontSize = 16,
            FlowDirection = FlowDirection.LeftToRight, Watermark = L.T("اكتب هنا"),
        });
        typed.TextChanged += (_, _) =>
        {
            var t = typed.Text ?? "";
            int ok = 0;
            while (ok < t.Length && ok < target.Length && t[ok] == target[ok]) ok++;
            count.Text = ok < t.Length ? L.T("خطأ عند الحرف %lld", ok + 1) : $"{t.Length} / {target.Length}";
            count.Foreground = ok < t.Length ? Ui.Red : Ui.Secondary;
            open.IsEnabled = LockText.Matches(t, target);
        };
        var groups = string.Join("  ", Enumerable.Range(0, (target.Length + 4) / 5).Select(i => target.Substring(i * 5, Math.Min(5, target.Length - i * 5))));
        var shown = new TextBlock { Text = LockText.Display(groups), FontFamily = mono, FontSize = 17, LineHeight = 28, TextWrapping = TextWrapping.Wrap, FlowDirection = FlowDirection.LeftToRight, Foreground = Ui.Primary };
        return Ui.V(12,
            Ui.H(8, Ui.Glyph("lock", 18, Ui.Orange), Ui.Heading(L.T("اكتب النص كما هو تمامًا لفتح القفل"), 18)),
            Ui.Sec(L.T("اكتبه بيدك حرفًا حرفًا: النسخ واللصق لا يعملان."), 13, wrap: true),
            new Border { Background = Ui.ListBg, BorderBrush = Ui.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Padding = new Thickness(14, 10), Child = shown },
            typed, count, Buttons(L.T("فتح"), open));
    }

    // Math

    private Control MathView()
    {
        var p = _index < _problems.Count ? _problems[_index] : null;
        var answer = TypeOnly(new TextBox { Width = 220, FontSize = 18, FlowDirection = FlowDirection.LeftToRight, HorizontalAlignment = HorizontalAlignment.Center });
        var check = Ui.Btn(L.T("تحقّق"), () => { }, prominent: true);
        check.IsEnabled = false;
        void Check()
        {
            if (p == null) return;
            if (MathChallenge.IsCorrect(answer.Text ?? "", p))
            {
                _message = null; _index++;
                if (_index >= _problems.Count) { Open(); return; }
            }
            else
            {
                _problems = MathChallenge.Problems(_block.Lock.Math, _block.Lock.MathProblems);
                _index = 0;
                _message = L.T("خطأ. تبدأ من جديد بمسائل أخرى.");
            }
            Render();
        }
        check.Click += (_, _) => Check();
        answer.TextChanged += (_, _) => check.IsEnabled = MathChallenge.Parse(answer.Text ?? "") != null;
        Ui.OnEnter(answer, Check);
        var problem = new TextBlock { Text = (p?.Text ?? "") + " = ?", FontSize = 30, FontWeight = FontWeight.SemiBold, FlowDirection = FlowDirection.LeftToRight, HorizontalAlignment = HorizontalAlignment.Center, Foreground = Ui.Primary };
        var v = Ui.V(12,
            Ui.Heading(L.T("حلّ المسائل لفتح القفل"), 18),
            Ui.Sec(L.T("مسألة %lld من %lld. أي خطأ يعيدك إلى البداية.", Math.Min(_index + 1, _problems.Count), _problems.Count), 13, wrap: true),
            problem, answer);
        if (_message != null) v.Children.Add(Ui.T(_message, 13, FontWeight.Normal, Ui.Orange));
        v.Children.Add(Buttons(L.T("تحقّق"), check));
        Avalonia.Threading.Dispatcher.UIThread.Post(() => answer.Focus());
        return v;
    }

    // Password from another person

    private Control PasswordView()
    {
        var pw = new TextBox { PasswordChar = '•', Watermark = L.T("كلمة السر"), Width = 280, HorizontalAlignment = HorizontalAlignment.Left };
        var open = Ui.Btn(L.T("فتح"), () => { }, prominent: true);
        void Try()
        {
            if (LockPassword.Verify(pw.Text ?? "", _block.Lock)) { Open(); return; }
            _message = L.T("كلمة السر غير صحيحة.");
            Render();
        }
        open.Click += (_, _) => Try();
        Ui.OnEnter(pw, Try);
        var v = Ui.V(12, Ui.Heading(L.T("كلمة سرّ من شخص آخر"), 18), Ui.Sec(L.T("نادِ الشخص الذي وضع كلمة السر ليكتبها هنا."), 13, wrap: true), pw);
        if (_message != null) v.Children.Add(Ui.T(_message, 13, FontWeight.Normal, Ui.Orange));
        v.Children.Add(Buttons(L.T("فتح"), open));
        return v;
    }

    // Reason

    private Control ReasonView()
    {
        int min = _block.Lock.MinWords;
        var typed = TypeOnly(new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, Height = 120 });
        var count = Ui.T(L.T("%lld / %lld كلمة", 0, min), 13, FontWeight.Normal, Ui.Secondary);
        var open = Ui.Btn(L.T("فتح"), () =>
        {
            ReasonLog.Append(new UnlockReason { Date = DateTime.Now, Block = _block.Name, Text = (typed.Text ?? "").Trim() });
            Open();
        }, prominent: true);
        open.IsEnabled = false;
        typed.TextChanged += (_, _) =>
        {
            int n = ReasonCheck.Words(typed.Text ?? "");
            count.Text = L.T("%lld / %lld كلمة", n, min);
            count.Foreground = n >= min ? Ui.Green : Ui.Secondary;
            open.IsEnabled = n >= min;
        };
        var v = Ui.V(12, Ui.Heading(L.T("اكتب لماذا تريد فتحه"), 18),
            Ui.Sec(L.T("لماذا تريد فتح «%@» الآن؟ اكتب %lld كلمة على الأقل، بيدك. يُحفظ ما تكتبه في «أسبابك السابقة».", _block.Name, min), 13, wrap: true),
            typed,
            Ui.Bar(new Control[] { count }, new Control[] { Ui.Link(L.T("أسبابك السابقة"), () => { _showReasons = !_showReasons; Render(); }) }));
        if (_showReasons) v.Children.Add(ReasonsList.Build());
        v.Children.Add(Buttons(L.T("فتح"), open));
        return v;
    }
}

/// <summary>«أسبابك السابقة»: every reason typed to open a lock, newest first.</summary>
public static class ReasonsList
{
    public static Control Build()
    {
        var reasons = ReasonLog.Load().OrderByDescending(r => r.Date).ToList();
        var v = Ui.V(8, Ui.T(L.T("أسبابك السابقة"), 15, FontWeight.SemiBold), Ui.Sec(L.T("ما كتبته كل مرة فتحت فيها قفلًا. اقرأه: هل كانت حاجة حقيقية؟"), 12, wrap: true));
        if (reasons.Count == 0) v.Children.Add(Ui.Sec(L.T("لم تكتب أي سبب بعد.")));
        var list = Ui.V(6);
        foreach (var r in reasons.Take(100))
            list.Children.Add(Ui.Card(Ui.V(3, Ui.Caption($"{r.Date.ToString("d MMM", L.Culture)} {Format.Clock(r.Date)} · {r.Block}"), Ui.T(r.Text, 13, wrap: true)), 8, 6));
        if (reasons.Count > 0) v.Children.Add(new Border { MaxHeight = 220, Child = Ui.Scroll(list) });
        return Ui.Card(v, 10, 8);
    }
}
