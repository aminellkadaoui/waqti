using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>«القوالب» / «حفظ كقالب»: saved selections of what is work («الكتابة»، «البحث») to reuse
/// (work-presets.json, the Mac's WorkPicker preset bar). Works on the caller's own lists.</summary>
public sealed class WorkPresetBar : UserControl
{
    private readonly List<BlockedApp> _apps;
    private readonly List<string> _sites;
    private readonly List<string>? _excluded;
    private readonly Func<string> _getKeywords;
    private readonly Action<string> _setKeywords;
    private readonly Action _changed;
    private bool _naming;
    private string _name = "";

    public WorkPresetBar(List<BlockedApp> apps, List<string> sites, Func<string> getKeywords, Action<string> setKeywords, Action changed, List<string>? excluded = null)
    {
        _apps = apps; _sites = sites; _excluded = excluded; _getKeywords = getKeywords; _setKeywords = setKeywords; _changed = changed;
        Render();
    }

    private static WorkPresetStore Store => TasksHost.WorkPresets;

    private void Render()
    {
        var menu = Ui.MenuButton(Ui.H(5, Ui.Glyph("tasks", 13, Ui.Accent), Ui.T(L.T("القوالب"), 13, FontWeight.Normal, Ui.Accent)), m =>
        {
            if (Store.Presets.Count == 0) m.Items.Add(Ui.Item(L.T("لا توجد قوالب بعد"), () => { }, false));
            foreach (var p in Store.Presets.ToList())
            {
                var preset = p;
                m.Items.Add(Ui.Item(p.Name, () =>
                {
                    _apps.Clear(); _apps.AddRange(preset.Apps.Select(a => new BlockedApp { BundleId = a.BundleId, Name = a.Name }));
                    _sites.Clear(); _sites.AddRange(preset.Sites);
                    if (_excluded != null) { _excluded.Clear(); _excluded.AddRange(preset.Excluded); }
                    _setKeywords(preset.Keywords);
                    _changed();
                }));
            }
            if (Store.Presets.Count > 0)
            {
                m.Items.Add(new Separator());
                var del = new MenuItem { Header = L.T("حذف قالب") };
                foreach (var p in Store.Presets.ToList())
                {
                    var id = p.Id;
                    del.Items.Add(Ui.Item(p.Name, () => { Store.Remove(id); Render(); }));
                }
                m.Items.Add(del);
            }
        });
        Control right;
        if (_naming)
        {
            var field = Ui.Field(_name, L.T("مثال: الكتابة"), s => _name = s, 200);
            void Save()
            {
                var n = _name.Trim();
                if (n.Length == 0) return;
                Store.Put(new WorkPreset
                {
                    Name = n, Apps = _apps.Select(a => new BlockedApp { BundleId = a.BundleId, Name = a.Name }).ToList(), Sites = _sites.ToList(),
                    Excluded = _excluded?.ToList() ?? new(), Keywords = _getKeywords(),
                });
                _name = ""; _naming = false; Render();
            }
            Ui.OnEnter(field, Save);
            right = Ui.H(6, field, Ui.Btn(L.T("حفظ"), Save, small: true), Ui.Btn(L.T("إلغاء"), () => { _naming = false; Render(); }, small: true));
        }
        else
        {
            var b = Ui.ToolBtn("plus.circle", L.T("حفظ كقالب"), () => { _naming = true; Render(); });
            b.IsEnabled = _apps.Count > 0 || _sites.Count > 0;
            right = b;
        }
        Content = Ui.H(8, menu, right);
    }
}

/// <summary>Choose what is "work" (the Mac's WorkPicker): the preset bar, recent programs as chips (a browser chip
/// opens the sites recently used in it), the chosen sites with the parts used from them, and a field for any
/// site or program.</summary>
public sealed class WorkPicker : UserControl
{
    public List<BlockedApp> Apps { get; }
    public List<string> Sites { get; }
    public List<string> Excluded { get; }
    private readonly Func<string> _getKeywords;
    private readonly Action<string> _setKeywords;
    private readonly List<Waqti.Core.Tracking.ActivityEvent> _events;
    private readonly List<ActivityRow> _recentApps;
    private readonly List<ActivityRow> _extraApps = new();
    private string? _openBrowser, _openSite;
    private string _link = "";

    public WorkPicker(List<BlockedApp> apps, List<string> sites, List<string> excluded, Func<string> getKeywords, Action<string> setKeywords)
    {
        Apps = apps; Sites = sites; Excluded = excluded; _getKeywords = getKeywords; _setKeywords = setKeywords;
        _events = AppState.Shared.Events(DateTime.Now.AddDays(-7), DateTime.Now);
        _recentApps = ActivitySummary.Applications(_events).Where(r => r.BundleId != null && r.BundleId != "waqt.manual").Take(12).ToList();
        Render();
    }

    private static string Host(string s) => s.Split('/')[0];

    private void Render()
    {
        var v = Ui.V(10, new WorkPresetBar(Apps, Sites, _getKeywords, _setKeywords, Render, Excluded));
        var chips = new WrapPanel();
        foreach (var r in _recentApps.Concat(_extraApps)) chips.Children.Add(AppChip(r));
        v.Children.Add(chips);
        if (_openBrowser != null) v.Children.Add(BrowserPanel(_openBrowser));
        if (Sites.Count > 0)
        {
            var wrap = new WrapPanel();
            foreach (var s in Sites.ToList())
            {
                var site = s;
                bool hasParts = SiteFeatureCatalog.For(site).Count > 0;
                var row = Ui.H(4, Ui.SiteIcon(Host(site), 14), Ui.Tip(Ui.T(ShortLink.Of(site), 12), site),
                    hasParts ? Ui.IconBtn(_openSite == site ? "chevron.up" : "chevron.down", () => { _openSite = _openSite == site ? null : site; Render(); },
                        L.T("اختر الأجزاء التي تستخدمها من هذا الموقع"), 9) : null,
                    Ui.IconBtn("xmark", () => { Sites.Remove(site); Render(); }, L.T("حذف"), 9));
                row.FlowDirection = FlowDirection.LeftToRight;
                wrap.Children.Add(new Border { Child = row, Background = Ui.Tint(Ui.Accent, 0.22), CornerRadius = new CornerRadius(14), Padding = new Thickness(8, 2), Margin = new Thickness(0, 0, 6, 6) });
            }
            v.Children.Add(wrap);
        }
        if (_openSite is string os && Sites.Contains(os)) v.Children.Add(FeaturePanel(os));
        var field = Ui.Field(_link, L.T("Pages أو instagram.com أو youtube.com/@channel"), s => _link = s);
        Ui.OnEnter(field, AddLink);
        var add = Ui.Btn(L.T("إضافة"), AddLink, small: true);
        var pick = Ui.Btn(L.T("اختر تطبيقًا…"), () => _ = PickApps(), small: true);
        var line = new DockPanel();
        var btns = Ui.H(6, add, pick);
        DockPanel.SetDock(btns, Dock.Right);
        btns.Margin = new Thickness(6, 0, 0, 0);
        line.Children.Add(btns);
        line.Children.Add(field);
        v.Children.Add(line);
        Content = v;
    }

    private Control AppChip(ActivityRow r)
    {
        var id = r.BundleId ?? r.Id;
        bool on = Apps.Any(a => string.Equals(a.BundleId, id, StringComparison.OrdinalIgnoreCase));
        bool browser = BrowserUrl.IsBrowser(id);
        var main = Ui.Plain(Ui.H(5, Ui.AppIcon(id, 14), Ui.Tip(Ui.T(ShortLink.Chip(r.Title), 12), r.Title), on ? Ui.Glyph("✓", 11, Ui.Primary) : null), () =>
        {
            if (on) Apps.RemoveAll(a => string.Equals(a.BundleId, id, StringComparison.OrdinalIgnoreCase));
            else Apps.Add(new BlockedApp { BundleId = id, Name = r.Title });
            Render();
        });
        main.Padding = new Thickness(8, 3, browser ? 2 : 8, 3);
        var row = Ui.H(0, main, browser ? Ui.IconBtn(_openBrowser == id ? "chevron.up" : "chevron.down", () =>
        {
            _openBrowser = _openBrowser == id ? null : id; Render();
        }, L.T("اختر التبويبات والمواقع التي تعمل عليها في هذا المتصفح"), 9) : null);
        return new Border { Child = row, Background = on ? Ui.Tint(Ui.Accent, 0.22) : Ui.Fill, CornerRadius = new CornerRadius(14), Margin = new Thickness(0, 0, 6, 6) };
    }

    /// <summary>Sites recently used in this browser (Windows can't list another program's open tabs).</summary>
    private Control BrowserPanel(string b)
    {
        var recent = _events.Where(e => string.Equals(e.BundleId, b, StringComparison.OrdinalIgnoreCase) && e.Domain != null)
            .GroupBy(e => e.Domain!).Select(g => (d: g.Key, t: ActivitySummary.Total(g))).OrderByDescending(x => x.t).Take(12).ToList();
        var wrap = new WrapPanel();
        foreach (var (d, t) in recent)
        {
            bool on = Sites.Contains(d);
            var dom = d;
            var c = Ui.Plain(Ui.H(4, Ui.SiteIcon(d, 14), Ui.Tip(Ui.T(ShortLink.Of(d), 12), d), Ui.Caption(Format.Duration(t)), on ? Ui.Glyph("✓", 11, Ui.Primary) : null), () =>
            {
                if (on) Sites.Remove(dom); else Sites.Add(dom);
                Render();
            });
            c.Background = on ? Ui.Tint(Ui.Accent, 0.22) : Ui.Fill;
            c.CornerRadius = new CornerRadius(14);
            c.Padding = new Thickness(8, 3);
            c.Margin = new Thickness(0, 0, 6, 6);
            c.FlowDirection = FlowDirection.LeftToRight;
            wrap.Children.Add(c);
        }
        var v = Ui.V(6, Ui.T(L.T("مواقع استخدمتها فيه مؤخرًا"), 11, FontWeight.SemiBold, Ui.Secondary));
        v.Children.Add(recent.Count == 0 ? Ui.Caption(L.T("لا شيء بعد")) : wrap);
        return Ui.Card(v, 10, 10);
    }

    /// <summary>Which parts of a site are work: unticked parts count as distraction.</summary>
    private Control FeaturePanel(string site)
    {
        var host = Host(site);
        var v = Ui.V(6, Ui.T(L.T("ما الذي تستخدمه من %@؟", host), 11, FontWeight.SemiBold, Ui.Secondary));
        foreach (var f in SiteFeatureCatalog.For(host))
        {
            var key = host + "/" + f.Path;
            v.Children.Add(Ui.Check(f.Name, !Excluded.Contains(key), on =>
            {
                if (on) Excluded.RemoveAll(x => x == key); else if (!Excluded.Contains(key)) Excluded.Add(key);
            }));
        }
        v.Children.Add(Ui.Caption(L.T("الملفات الشخصية والصفحات الأخرى تبقى محسوبة عملًا. ما تُلغي تحديده يُحسب تشتتًا."), wrap: true));
        return Ui.Card(v, 10, 10);
    }

    /// <summary>A name without a dot is a program ("Notepad"); anything with a dot is a site or link.</summary>
    private void AddLink()
    {
        var text = _link.Trim();
        _link = "";
        if (text.Length == 0) { Render(); return; }
        if (!text.Contains('.') || text.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
        {
            var known = _recentApps.Concat(_extraApps).FirstOrDefault(r => r.Title.Contains(text, StringComparison.CurrentCultureIgnoreCase)
                                                                          || (r.BundleId ?? "").StartsWith(text, StringComparison.OrdinalIgnoreCase));
            var id = known?.BundleId ?? (text.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) ? text.ToLowerInvariant() : text.ToLowerInvariant() + ".exe");
            AddApp(id, known?.Title ?? Path.GetFileNameWithoutExtension(text));
        }
        else if (Waqti.Core.Blocking.Sites.Normalize(text) is string s && !Sites.Contains(s)) Sites.Add(s);
        Render();
    }

    private void AddApp(string id, string name)
    {
        if (!Apps.Any(a => string.Equals(a.BundleId, id, StringComparison.OrdinalIgnoreCase))) Apps.Add(new BlockedApp { BundleId = id, Name = name });
        if (!_recentApps.Concat(_extraApps).Any(r => string.Equals(r.BundleId, id, StringComparison.OrdinalIgnoreCase)))
            _extraApps.Add(new ActivityRow { Id = id, Title = name, BundleId = id, Kind = RowKind.App });
    }

    private async Task PickApps()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        try
        {
            var files = await top.StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                AllowMultiple = true,
                FileTypeFilter = new[] { new FilePickerFileType(L.T("البرامج")) { Patterns = new[] { "*.exe" } } },
            });
            foreach (var f in files)
            {
                var path = f.TryGetLocalPath() ?? f.Name;
                var exe = Path.GetFileName(path).ToLowerInvariant();
                string name;
                try { name = FileVersionInfo.GetVersionInfo(path).FileDescription ?? ""; } catch { name = ""; }
                if (string.IsNullOrWhiteSpace(name)) name = Path.GetFileNameWithoutExtension(path);
                if (File.Exists(path)) Icons.RememberExe(exe, path);
                AddApp(exe, name);
            }
            Render();
        }
        catch { }
    }
}

/// <summary>«ما الذي تستخدمه في هذا الحدث؟»: work for a calendar event (or every event with its title). While the
/// event happens, Waqti measures focus against it, can block the rest, and asks for a review at the end.</summary>
public sealed class EventWorkSheet : UserControl
{
    private readonly CalEvent _e;
    private readonly EventWork _work;
    private string _keywords;
    private readonly Action _saved;

    public EventWorkSheet(CalEvent e, Action saved)
    {
        _e = e; _saved = saved;
        var r = TasksHost.EventWork.RuleFor(e);
        _work = r == null ? new EventWork { Scope = EventWorkScope.SameTitle } : new EventWork
        {
            Key = r.Key, Scope = r.Scope, WorkApps = r.WorkApps.ToList(), WorkSites = r.WorkSites.ToList(), Keywords = r.Keywords.ToList(),
            ExcludedSites = r.ExcludedSites?.ToList(), BlockDistractions = r.BlockDistractions,
        };
        _work.ExcludedSites ??= new();
        _keywords = string.Join(L.T("، "), _work.Keywords);
        Padding = new Thickness(20);
        Render();
    }

    private void Render()
    {
        var prayer = AppState.Shared.Prayers.Occurrences().FirstOrDefault(o => o.Date >= _e.Start && o.Date < _e.End);
        var head = Ui.V(2, Ui.Heading(_e.Title, 20), Ui.Sec($"{Format.WeekdayDayMonth(_e.Start)} · {Format.Clock(_e.Start)}–{Format.Clock(_e.End)}"));
        var v = Ui.V(14, head);
        var used = AppState.Shared.Events(_e.Start, _e.End < DateTime.Now ? _e.End : DateTime.Now);
        if (_e.Start < DateTime.Now)
        {
            var wrap = new WrapPanel();
            foreach (var r in ActivitySummary.Applications(used).Take(8))
                wrap.Children.Add(new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(14), Padding = new Thickness(8, 3), Margin = new Thickness(0, 0, 6, 6),
                    Child = Ui.H(4, Ui.AppIcon(r.BundleId, 14), Ui.T(r.Title, 12), Ui.Caption(Format.Duration(r.Seconds))) });
            foreach (var r in ActivitySummary.Websites(used).Take(8))
                wrap.Children.Add(new Border { Background = Ui.Fill, CornerRadius = new CornerRadius(14), Padding = new Thickness(8, 3), Margin = new Thickness(0, 0, 6, 6),
                    Child = Ui.H(4, Ui.SiteIcon(r.Title, 14), Ui.T(r.Title, 12), Ui.Caption(Format.Duration(r.Seconds))) });
            v.Children.Add(Ui.Section(L.T("ما الذي استخدمته في هذا الوقت؟"),
                used.Count == 0 ? Ui.Sec(L.T("لم يُسجَّل نشاط على الجهاز في هذا الوقت."), 13, wrap: true)
                    : Ui.V(6, Ui.FormRow(L.T("على الجهاز"), Ui.Sec(Format.Duration(ActivitySummary.Total(used)))), wrap)));
        }
        if (prayer.City != null && prayer.Prayer.IsPrayer())
            v.Children.Add(Ui.Section(null, Ui.H(6, Ui.Glyph("moon", 14, Ui.Secondary), Ui.Sec(L.T("هذا وقت صلاة %@: لا حاجة لتحديد تطبيقات للعمل.", prayer.Prayer.LocalizedName()), 13, wrap: true))));
        else
        {
            var picker = new WorkPicker(_work.WorkApps, _work.WorkSites, _work.ExcludedSites!, () => _keywords, k => { _keywords = k; Render(); });
            var kw = Ui.Field(_keywords, L.T("مثال: اسم المشروع، التقرير"), s => _keywords = s, 300);
            var scope = Ui.Segmented(new[] { L.T("كل الأحداث بنفس الاسم"), L.T("هذا الحدث فقط") }, _work.Scope == EventWorkScope.SameTitle ? 0 : 1,
                i => { _work.Scope = i == 0 ? EventWorkScope.SameTitle : EventWorkScope.ThisEvent; Render(); });
            v.Children.Add(Ui.Section(_e.End < DateTime.Now ? L.T("ما الذي خطّطت لاستخدامه في هذا الوقت؟") : L.T("ما الذي ستستخدمه في هذا الوقت؟"),
                picker,
                Ui.FormRow(L.T("كلمات المشروع"), kw),
                Ui.Check(L.T("احجب المشتتات أثناء هذا الحدث"), _work.BlockDistractions, on => _work.BlockDistractions = on),
                Ui.FormRow(L.T("ينطبق على"), scope),
                Ui.Caption(L.T("أثناء الحدث يقيس وقتي تركيزك على هذه التطبيقات والمواقع وكلمات المشروع، ويطلب منك تقييمًا قصيرًا في نهايته."), wrap: true)));
        }
        v.Children.Add(Ui.Bar(new Control[] { Ui.Btn(L.T("إلغاء"), () => MainWindow.Current.ClosePopup()) },
            new Control[] { Ui.Btn(L.T("حفظ"), Save, prominent: true) }));
        Content = v;
    }

    private void Save()
    {
        _work.Key = EventWork.KeyFor(_e, _work.Scope);
        _work.Keywords = _keywords.Split(new[] { '،', ',' }, StringSplitOptions.RemoveEmptyEntries).Select(k => k.Trim()).Where(k => k.Length > 0).ToList();
        if (_work.ExcludedSites is { Count: 0 }) _work.ExcludedSites = null;
        TasksHost.EventWork.RemoveFor(_e);
        TasksHost.EventWork.Set(_work);
        MainWindow.Current.ClosePopup();
        _saved();
    }
}
