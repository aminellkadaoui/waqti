import Foundation

/// The guided monthly file for countries without an official source the app can read:
/// 1. search the ministry's monthly table, 2. turn it into the app's CSV with any AI, 3. upload it.
/// Pure helpers (tested); the screens are in PrayerSetupView.swift. Nothing here contacts a server:
/// the links only open in the user's browser.
enum PrayerWizard {
    static let claudeURL = URL(string: "https://claude.ai/new")!
    static let chatGPTURL = URL(string: "https://chatgpt.com/")!

    /// «مواقيت الصلاة الشهرية {city} {country} وزارة الأوقاف» in the app's language, extra spaces removed.
    static func searchQuery(city: String, countryName: String) -> String {
        let c = city.trimmingCharacters(in: .whitespaces)
        // Interpolated strings carry invisible direction marks (U+2068/U+2069): they must not reach the search.
        return String(localized: "مواقيت الصلاة الشهرية \(c) \(countryName) وزارة الأوقاف")
            .filter { $0 != "\u{2068}" && $0 != "\u{2069}" }
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// A Google search for the query and nothing else (no personal data, no tracking parameters).
    static func searchURL(query: String) -> URL {
        var c = URLComponents(string: "https://www.google.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        return c.url!
    }

    /// What the user pastes into Claude, ChatGPT or any AI together with the official table.
    /// Arabic with an English line, and the exact format of docs/prayer-file-format.md.
    static func aiPrompt(city: String, countryName: String, month: Date = Date(), timeZone: TimeZone = .current) -> String {
        let c = city.trimmingCharacters(in: .whitespaces)
        let cityLine = c.isEmpty ? "اسم المدينة" : c
        let place = c.isEmpty ? countryName : "\(c)، \(countryName)"
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let y = cal.component(.year, from: month), m = cal.component(.month, from: month)
        let ym = String(format: "%04d-%02d", y, m)
        return """
        اقرأ جدول مواقيت الصلاة الرسمي المرفق (صورة أو ملف PDF أو رابط) لـ\(place)، وحوّله إلى ملف CSV بهذا الشكل بالضبط، دون أي كلام قبله أو بعده، ودون علامات ```.
        Read the attached official monthly prayer timetable (image, PDF or link) and reply with ONLY the CSV below, in exactly this format, with no other text and no code fences.

        # city: \(cityLine)
        # month: \(ym)
        # source: اسم الجهة الرسمية التي أصدرت الجدول
        # timezone: \(timeZone.identifier)
        date,fajr,sunrise,dhuhr,asr,maghrib,isha
        \(ym)-01,06:38,08:07,13:18,15:52,18:17,19:38

        القواعد:
        - سطر واحد لكل يوم من أيام الشهر في الجدول، بالترتيب، ابتداءً من سطر العناوين أعلاه.
        - التاريخ ميلادي بصيغة YYYY-MM-DD. إذا كان الجدول بالتاريخ الهجري فاكتب التاريخ الميلادي المقابل له.
        - الأوقات بنظام 24 ساعة HH:MM (العصر 15:52 وليس 3:52)، وبالأرقام 0-9 فقط.
        - sunrise هو عمود «الشروق». إذا لم يكن في الجدول عمود للشروق، فاحذف sunrise من سطر العناوين ومن كل سطر.
        - انقل الأوقات من الجدول حرفيًا، دون أي حساب أو تعديل أو تقريب.
        - السطر الأول في المثال للتوضيح فقط: استبدله بأوقات الجدول.
        - إذا لم تستطع قراءة الجدول بوضوح، فقل ذلك بدل أن تخمّن.
        """
    }
}
