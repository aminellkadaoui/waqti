using System;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Waqti.Core;
using Waqti.Core.Blocking;

namespace Waqti.App.Views;

/// <summary>«فعّل الحظر في كل المتصفحات» (the Mac's ServiceSetupCard): one button, one UAC prompt. The existing
/// InstallAsync starts this same Waqti.exe elevated (`--blocker-install`), which copies itself to Program Files and
/// registers the scheduled task: no download, no PowerShell, no manual step. After an app update («تحديث خدمة الحظر»)
/// the install starts by itself.</summary>
public sealed class ServiceCard : UserControl
{
    private static AppState S => AppState.Shared;
    private readonly ServiceCardLogic.Kind _kind;
    private bool _tried, _busy, _ok;

    public ServiceCard(ServiceCardLogic.Kind kind)
    {
        _kind = kind;
        Padding = new Thickness(22);
        Render();
        if (kind == ServiceCardLogic.Kind.Update && !Snapshot.Running)
            Avalonia.Threading.DispatcherTimer.RunOnce(() => _ = Run(), TimeSpan.FromSeconds(1.2));
    }

    private async Task Run()
    {
        if (_busy) return;
        _busy = true; _tried = true; Render();
        _ok = await S.Service.InstallAsync();
        await Task.Run(S.RefreshServiceState);
        _busy = false;
        if (_ok) { MainWindow.Current.ClosePopup(); MainWindow.Current.RefreshSidebar(); return; }
        Render();
    }

    private void Render()
    {
        bool install = _kind == ServiceCardLogic.Kind.Install;
        var main = Ui.Btn(install ? L.T("فعّل الحظر") : (_tried ? L.T("حاول مرة أخرى") : L.T("حدّث الآن")), () => _ = Run(), prominent: true);
        main.IsEnabled = !_busy;
        var later = Ui.Btn(L.T("لاحقًا"), () => MainWindow.Current.ClosePopup());
        later.IsEnabled = !_busy;
        var lead = new System.Collections.Generic.List<Control>();
        if (install)
            lead.Add(Ui.Link(L.T("لا تسألني مرة أخرى"), () =>
            {
                S.Settings.ServiceCardNever = true; S.Settings.Save();
                MainWindow.Current.ClosePopup();
            }));
        var v = Ui.V(14,
            Ui.H(10, Ui.Glyph(install ? "shield.check" : "refresh", 28, Ui.Accent),
                Ui.Heading(install ? L.T("فعّل الحظر في كل المتصفحات") : L.T("تحديث خدمة الحظر"), 20)),
            Ui.Sec(install
                ? L.T("تُحظر التطبيقات الآن. لتُحظر المواقع أيضًا في كل المتصفحات، يثبّت وقتي «خدمة الحظر». يطلب Windows إذن المسؤول مرة واحدة، ولا تحتاج إلى أي خطوة أخرى.")
                : L.T("تحدّث وقتي، ويجب تحديث «خدمة الحظر» معه لتبقى المواقع محظورة كما يجب. يطلب Windows إذن المسؤول مرة واحدة."), 13, wrap: true));
        if (_busy) v.Children.Add(Ui.H(8, new ProgressBar { IsIndeterminate = true, Width = 80, Height = 4 }, Ui.Caption(L.T("جارٍ التثبيت…"))));
        else if (_tried && !_ok && S.Service.Message is string m) v.Children.Add(Ui.T(m, 12, FontWeight.Normal, Ui.Orange, wrap: true));
        v.Children.Add(Ui.Bar(lead.ToArray(), new Control[] { later, main }));
        Content = v;
    }
}
