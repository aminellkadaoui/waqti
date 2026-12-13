namespace Waqti.Core.Blocking;

/// <summary>When to show «فعّل الحظر في كل المتصفحات» (the Mac's ServiceCardLogic).</summary>
public static class ServiceCardLogic
{
    public enum Kind { Install, Update }

    /// <summary>Missing service: after onboarding, at every launch, until it is installed or the person picks «لا تسألني مرة
    /// أخرى» (`never`). Installed but older than the app (after an update): always, once per launch; the install starts by
    /// itself with one UAC prompt (never silently).</summary>
    public static Kind? Card(bool installed, bool outdated, bool onboarded, bool never)
    {
        if (!onboarded) return null;
        if (installed) return outdated ? Kind.Update : null;
        return never ? null : Kind.Install;
    }
}
