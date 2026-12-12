using System;
using System.IO;
using System.Threading.Tasks;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Waqti.App.Platform;
using Waqti.Core;
using Waqti.Core.Sync;
using Waqti.Core.Tracking;

namespace Waqti.App.Views;

/// <summary>Settings › «المزامنة مع الآيفون»: the folder (iCloud Drive for Windows, OneDrive…) the iPhone app reads
/// (ios/SYNC.md). Tasks and sessions sync both ways every two minutes.</summary>
public sealed class SyncSettings : UserControl
{
    private static AppState S => AppState.Shared;

    public SyncSettings()
    {
        Render();
        TasksHost.SyncChanged += Render;
        DetachedFromVisualTree += (_, _) => TasksHost.SyncChanged -= Render;
    }

    private static string Display(string path)
    {
        if (SyncFolder.ICloudDrive is string d && path.StartsWith(d, StringComparison.OrdinalIgnoreCase)) return "iCloud Drive" + path[d.Length..];
        return path;
    }

    private void Render()
    {
        var sync = TasksHost.Sync;
        var st = S.Settings;
        var v = Ui.V(10,
            Ui.Sec(L.T("مجانًا وبدون خادم: يكتب وقتي مهامك وجلساتك وملخص يومك ومواقيت الصلاة في مجلد على iCloud Drive، ويقرؤها تطبيق الآيفون من هناك. المهام والجلسات تُزامَن في الاتجاهين كل دقيقتين."), 13, wrap: true),
            Ui.Caption(L.T("المزامنة عبر شبكة Wi-Fi غير متاحة في نسخة ويندوز بعد، فاستخدم مجلد iCloud Drive."), wrap: true));
        if (st.SyncFolderPath is string path)
        {
            var p = Ui.T(Display(path), 13, FontWeight.Normal, Ui.Secondary);
            p.FlowDirection = FlowDirection.LeftToRight;
            p.MaxWidth = 420;
            v.Children.Add(Ui.FormRow(L.T("المجلد"), p));
            v.Children.Add(Ui.FormRow(L.T("آخر مزامنة"), Ui.Sec(st.SyncLastSync is DateTime d ? Format.RelativeDay(d, true) : L.T("لم تتم بعد"))));
            if (sync?.Status is string s) v.Children.Add(Ui.T(s, 12, FontWeight.Normal, Ui.Orange, wrap: true));
            var now = Ui.Btn(L.T("زامن الآن"), () => TasksHost.SyncNow(), small: true);
            now.IsEnabled = sync?.Busy != true;
            v.Children.Add(Ui.Bar(new Control[] { now, Ui.Btn(L.T("تغيير المجلد"), () => _ = Choose(), small: true) },
                new Control[] { Ui.Btn(L.T("فصل المجلد"), () => { sync?.Unlink(); Render(); }, small: true) }));
            v.Children.Add(Ui.Caption(L.T("على الآيفون: افتح «من الماك» › «اختر مجلد وقتي في iCloud Drive» واختر المجلد نفسه."), wrap: true));
        }
        else
        {
            if (SyncFolder.SuggestedFolder is string sug)
            {
                v.Children.Add(Ui.Btn(L.T("استخدم iCloud Drive/Waqti"), () =>
                {
                    try { Directory.CreateDirectory(sug); sync?.SetFolder(sug); }
                    catch (Exception e) { _error = L.T("تعذّرت المزامنة: %@", e.Message); }
                    Render();
                }, prominent: true, small: true));
                v.Children.Add(Ui.Caption(L.T("يُنشأ المجلد إن لم يكن موجودًا.")));
            }
            else v.Children.Add(Ui.Sec(L.T("iCloud Drive غير مثبّت على هذا الجهاز. ثبّت «iCloud for Windows» من Microsoft Store، أو اختر مجلدًا آخر."), 13, wrap: true));
            v.Children.Add(Ui.Btn(L.T("اختر مجلدًا…"), () => _ = Choose(), small: true));
            if (sync?.Status is string s) v.Children.Add(Ui.T(s, 12, FontWeight.Normal, Ui.Orange, wrap: true));
        }
        if (_error != null) v.Children.Add(Ui.T(_error, 12, FontWeight.Normal, Ui.Orange, wrap: true));
        Content = v;
    }

    private string? _error;

    private async Task Choose()
    {
        var top = TopLevel.GetTopLevel(this);
        if (top == null) return;
        try
        {
            var start = SyncFolder.ICloudDrive is string d ? await top.StorageProvider.TryGetFolderFromPathAsync(d) : null;
            var picked = await top.StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
            {
                AllowMultiple = false, Title = L.T("اختر المجلد الذي سيقرأ منه الآيفون (مثلًا iCloud Drive/Waqti)."), SuggestedStartLocation = start,
            });
            if (picked.Count == 0 || picked[0].TryGetLocalPath() is not string path) return;
            _error = null;
            TasksHost.Sync?.SetFolder(path);
        }
        catch (Exception e) { _error = L.T("تعذّرت المزامنة: %@", e.Message); }
        Render();
    }
}
