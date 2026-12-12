# Strings used only by the iPhone app (keys = Arabic source text, as in the Mac app).
# Everything else comes from ../../Resources/Localization/<lang>.lproj/Localizable.strings.
# Run ios/scripts/build-strings.py after editing.

STRINGS = {
    "%@ · %@": {"en": "%1$@ · %2$@", "fr": "%1$@ · %2$@", "es": "%1$@ · %2$@"},
    "%@ · %@–%@": {"en": "%1$@ · %2$@–%3$@", "fr": "%1$@ · %2$@–%3$@", "es": "%1$@ · %2$@–%3$@"},
    "آخر تحديث من الماك: %@": {"en": "Last update from the Mac: %@", "fr": "Dernière mise à jour du Mac : %@", "es": "Última actualización del Mac: %@"},
    "آخر مزامنة": {"en": "Last sync", "fr": "Dernière synchro", "es": "Última sincronización"},
    "آخر ملخص من الماك ليوم %@. افتح وقتي على الماك ليحدّثه.": {
        "en": "The last summary from the Mac is for %@. Open Waqti on the Mac to update it.",
        "fr": "Le dernier résumé du Mac date du %@. Ouvrez Waqti sur le Mac pour le mettre à jour.",
        "es": "El último resumen del Mac es del %@. Abre Waqti en el Mac para actualizarlo."},
    "أغلق التطبيق من مبدّل التطبيقات ثم افتحه من جديد.": {
        "en": "Close the app from the app switcher, then open it again.",
        "fr": "Fermez l’app depuis le sélecteur d’apps, puis rouvrez-la.",
        "es": "Cierra la app desde el selector de apps y vuelve a abrirla."},
    "اختر مجلد وقتي في iCloud Drive": {"en": "Choose the Waqti folder in iCloud Drive", "fr": "Choisir le dossier Waqti dans iCloud Drive", "es": "Elegir la carpeta de Waqti en iCloud Drive"},
    "استورد مواقيت الصلاة من الماك": {"en": "Import prayer times from the Mac", "fr": "Importer les horaires de prière du Mac", "es": "Importar los horarios de oración del Mac"},
    "الأسبوع": {"en": "Week", "fr": "Semaine", "es": "Semana"},
    "التنبيهات": {"en": "Notifications", "fr": "Notifications", "es": "Notificaciones"},
    "التنبيهات متوقفة. فعّلها من الإعدادات › وقتي › الإشعارات.": {
        "en": "Notifications are off. Turn them on in Settings › Waqti › Notifications.",
        "fr": "Les notifications sont désactivées. Activez-les dans Réglages › Waqti › Notifications.",
        "es": "Las notificaciones están desactivadas. Actívalas en Ajustes › Waqti › Notificaciones."},
    "التنبيهات مفعّلة": {"en": "Notifications are on", "fr": "Notifications activées", "es": "Notificaciones activadas"},
    "السماح بالتنبيهات": {"en": "Allow Notifications", "fr": "Autoriser les notifications", "es": "Permitir notificaciones"},
    "المجلد": {"en": "Folder", "fr": "Dossier", "es": "Carpeta"},
    "المزامنة": {"en": "Sync", "fr": "Synchronisation", "es": "Sincronización"},
    "انتهت جلسة «%@». افتح وقتي لتقييمها.": {
        "en": "“%@” has ended. Open Waqti to review it.",
        "fr": "« %@ » est terminée. Ouvrez Waqti pour l’évaluer.",
        "es": "«%@» ha terminado. Abre Waqti para valorarla."},
    "تطبيق مجاني ومفتوح المصدر (MIT).": {"en": "Free and open source (MIT).", "fr": "Gratuit et open source (MIT).", "es": "Gratis y de código abierto (MIT)."},
    "تعذّر الوصول إلى المجلد. اختره من جديد.": {"en": "Can’t open the folder. Choose it again.", "fr": "Impossible d’ouvrir le dossier. Choisissez-le à nouveau.", "es": "No se puede abrir la carpeta. Elígela de nuevo."},
    "تعذّرت المزامنة: %@": {"en": "Couldn’t sync: %@", "fr": "Échec de la synchro : %@", "es": "No se pudo sincronizar: %@"},
    "تغيير المجلد": {"en": "Change Folder", "fr": "Changer de dossier", "es": "Cambiar carpeta"},
    "تم استيراد %@.": {"en": "Imported %@.", "fr": "%@ importé.", "es": "Importado: %@."},
    "تم استيراد %lld أشهر من مواقيت الصلاة.": {"en": "Imported %lld months of prayer times.", "fr": "%lld mois d’horaires de prière importés.", "es": "Importados %lld meses de horarios de oración."},
    "تنبيه عند الأذان": {"en": "Alert at the adhan", "fr": "Alerte à l’adhan", "es": "Aviso en el adhan"},
    "تُزامَن المهام وجلسات التركيز عند فتح التطبيق وعند الخروج منه. يُقرأ ملخص اليوم فقط، ولا يُرسل شيء إلى أي خادم.": {
        "en": "Tasks and focus sessions sync when you open and leave the app. Only today’s summary is read, and nothing is sent to any server.",
        "fr": "Les tâches et les sessions se synchronisent à l’ouverture et à la fermeture de l’app. Seul le résumé du jour est lu, et rien n’est envoyé à un serveur.",
        "es": "Las tareas y las sesiones se sincronizan al abrir y salir de la app. Solo se lee el resumen del día y no se envía nada a ningún servidor."},
    "حذف الحدث": {"en": "Delete Event", "fr": "Supprimer l’événement", "es": "Eliminar evento"},
    "زامن الآن": {"en": "Sync Now", "fr": "Synchroniser", "es": "Sincronizar ahora"},
    "طوال اليوم": {"en": "All day", "fr": "Toute la journée", "es": "Todo el día"},
    "فصل المجلد": {"en": "Disconnect Folder", "fr": "Déconnecter le dossier", "es": "Desconectar carpeta"},
    "في وقتي على الماك: الإعدادات › المزامنة مع الآيفون، واختر مجلدًا في iCloud Drive (مثلًا iCloud Drive/Waqti).": {
        "en": "In Waqti on the Mac: Settings › Sync with iPhone, and choose a folder in iCloud Drive (e.g. iCloud Drive/Waqti).",
        "fr": "Dans Waqti sur le Mac : Réglages › Synchro avec l’iPhone, puis choisissez un dossier dans iCloud Drive (ex. iCloud Drive/Waqti).",
        "es": "En Waqti en el Mac: Ajustes › Sincronizar con iPhone, y elige una carpeta en iCloud Drive (p. ej. iCloud Drive/Waqti)."},
    "كل بياناتك محفوظة على هاتفك فقط، وفي مجلد iCloud Drive الذي تختاره للمزامنة. لا يوجد خادم ولا حساب.": {
        "en": "All your data stays on your phone, and in the iCloud Drive folder you choose for sync. No server, no account.",
        "fr": "Toutes vos données restent sur votre téléphone et dans le dossier iCloud Drive choisi pour la synchro. Ni serveur, ni compte.",
        "es": "Todos tus datos se quedan en tu teléfono y en la carpeta de iCloud Drive que eliges para sincronizar. Sin servidor ni cuenta."},
    "لا أحداث": {"en": "No events", "fr": "Aucun événement", "es": "Sin eventos"},
    "لا يوجد ملخص بعد. تأكد أن وقتي على الماك يكتب في هذا المجلد.": {
        "en": "No summary yet. Make sure Waqti on the Mac writes to this folder.",
        "fr": "Pas encore de résumé. Vérifiez que Waqti sur le Mac écrit dans ce dossier.",
        "es": "Aún no hay resumen. Asegúrate de que Waqti en el Mac escribe en esta carpeta."},
    "لم تمنح الإذن. يمكنك منحه من الإعدادات › الخصوصية والأمن › التقاويم.": {
        "en": "Permission not granted. You can grant it in Settings › Privacy & Security › Calendars.",
        "fr": "Autorisation refusée. Vous pouvez l’accorder dans Réglages › Confidentialité et sécurité › Calendriers.",
        "es": "Permiso no concedido. Puedes darlo en Ajustes › Privacidad y seguridad › Calendarios."},
    "مجانًا وبدون خادم: يكتب وقتي على الماك بياناته في مجلد على iCloud Drive، ويقرأها الهاتف من هناك. المهام والجلسات تُزامَن في الاتجاهين.": {
        "en": "Free and without a server: Waqti on the Mac writes its data to a folder in iCloud Drive, and the phone reads it from there. Tasks and sessions sync both ways.",
        "fr": "Gratuit et sans serveur : Waqti sur le Mac écrit ses données dans un dossier iCloud Drive, que le téléphone lit. Tâches et sessions se synchronisent dans les deux sens.",
        "es": "Gratis y sin servidor: Waqti en el Mac escribe sus datos en una carpeta de iCloud Drive y el teléfono los lee de ahí. Tareas y sesiones se sincronizan en ambos sentidos."},
    "مسح الموعد": {"en": "Clear Due Date", "fr": "Effacer l’échéance", "es": "Quitar fecha"},
    "من الماك": {"en": "From Mac", "fr": "Depuis le Mac", "es": "Desde el Mac"},
    "هنا: اختر المجلد نفسه مرة واحدة.": {"en": "Here: choose the same folder, once.", "fr": "Ici : choisissez le même dossier, une seule fois.", "es": "Aquí: elige la misma carpeta, una sola vez."},
    "وقتك على الماك اليوم": {"en": "Your Mac time today", "fr": "Votre temps sur le Mac aujourd’hui", "es": "Tu tiempo en el Mac hoy"},
    "وقتك على الماك، على هاتفك": {"en": "Your Mac time, on your phone", "fr": "Votre temps Mac, sur votre téléphone", "es": "Tu tiempo del Mac, en tu teléfono"},
    "يصلك تنبيه عند انتهاء الجلسة، ثم تقيّمها.": {"en": "You’ll get an alert when the session ends, then you review it.", "fr": "Une alerte vous prévient à la fin de la session, puis vous l’évaluez.", "es": "Recibirás un aviso al terminar la sesión y luego la valoras."},
    "يصلك تنبيه قبل الأذان بهذه المدة للوضوء والاستعداد، ثم تنبيه عند الأذان بالوقت.": {
        "en": "You get an alert this long before the adhan to make wudu and get ready, then one at the adhan with the time.",
        "fr": "Une alerte arrive ce temps avant l’adhan pour les ablutions, puis une autre à l’adhan avec l’heure.",
        "es": "Recibes un aviso este tiempo antes del adhan para el wudu, y otro en el adhan con la hora."},
    "يقرأ وقتي أحداث تقاويمك على هذا الجهاز، ويضيفها ويعدّلها.": {
        "en": "Waqti reads the events of the calendars on this device, and adds and edits them.",
        "fr": "Waqti lit les événements des calendriers de cet appareil, et peut en ajouter et les modifier.",
        "es": "Waqti lee los eventos de los calendarios de este dispositivo, y puede añadirlos y editarlos."},
    # Wi-Fi sync (Sync/MacLink.swift, PairView.swift, MacView.swift)
    "الماك": {"en": "Mac", "fr": "Mac", "es": "Mac"},
    "الماك غير متاح على هذه الشبكة": {"en": "The Mac isn’t available on this network", "fr": "Le Mac n’est pas disponible sur ce réseau", "es": "El Mac no está disponible en esta red"},
    "ألغى الماك الربط مع هذا الآيفون. اربطه من جديد.": {"en": "The Mac unpaired this iPhone. Pair it again.", "fr": "Le Mac a dissocié cet iPhone. Associez-le de nouveau.", "es": "El Mac desvinculó este iPhone. Vuelve a vincularlo."},
    "في وقتي على الماك: الإعدادات › المزامنة مع الآيفون › «ربط آيفون». يجب أن يكون الجهازان على شبكة Wi-Fi نفسها.": {
        "en": "In Waqti on the Mac: Settings › iPhone Sync › “Pair an iPhone”. Both devices must be on the same Wi-Fi.",
        "fr": "Dans Waqti sur le Mac : Réglages › Synchro avec l’iPhone › « Associer un iPhone ». Les deux appareils doivent être sur le même Wi-Fi.",
        "es": "En Waqti en el Mac: Ajustes › Sincronizar con el iPhone › «Vincular un iPhone». Los dos dispositivos deben estar en la misma Wi-Fi."},
    "في وقتي على الماك: الإعدادات › المزامنة مع الآيفون › «ربط آيفون».": {
        "en": "In Waqti on the Mac: Settings › iPhone Sync › “Pair an iPhone”.",
        "fr": "Dans Waqti sur le Mac : Réglages › Synchro avec l’iPhone › « Associer un iPhone ».",
        "es": "En Waqti en el Mac: Ajustes › Sincronizar con el iPhone › «Vincular un iPhone»."},
    "امسح رمز QR": {"en": "Scan the QR code", "fr": "Scanner le code QR", "es": "Escanear el código QR"},
    "اسمح لوقتي باستخدام الكاميرا من الإعدادات، أو اكتب الرقم.": {"en": "Allow Waqti to use the camera in Settings, or type the code.", "fr": "Autorisez Waqti à utiliser l’appareil photo dans Réglages, ou tapez le code.", "es": "Permite que Waqti use la cámara en Ajustes o escribe el código."},
    "هذا الرمز ليس رمز ربط وقتي.": {"en": "This isn’t a Waqti pairing code.", "fr": "Ce n’est pas un code d’association Waqti.", "es": "Este no es un código de vinculación de Waqti."},
    "أو اكتب الرقم": {"en": "Or type the code", "fr": "Ou tapez le code", "es": "O escribe el código"},
    "اربط": {"en": "Pair", "fr": "Associer", "es": "Vincular"},
    "جارٍ البحث عن الماك…": {"en": "Looking for the Mac…", "fr": "Recherche du Mac…", "es": "Buscando el Mac…"},
    "اربط عبر Wi-Fi": {"en": "Pair over Wi-Fi", "fr": "Associer via le Wi-Fi", "es": "Vincular por Wi-Fi"},
    "عبر شبكة Wi-Fi": {"en": "Over Wi-Fi", "fr": "Via le Wi-Fi", "es": "Por Wi-Fi"},
    "الرقم غير صحيح أو انتهت صلاحيته. افتح «ربط آيفون» على الماك من جديد.": {
        "en": "The code is wrong or has expired. Open “Pair an iPhone” on the Mac again.",
        "fr": "Le code est faux ou a expiré. Rouvrez « Associer un iPhone » sur le Mac.",
        "es": "El código es incorrecto o caducó. Vuelve a abrir «Vincular un iPhone» en el Mac."},
    "لم يُعثر على الماك. تأكد أن الجهازين على شبكة Wi-Fi نفسها وأن «ربط آيفون» مفتوح على الماك.": {
        "en": "The Mac wasn’t found. Make sure both devices are on the same Wi-Fi and “Pair an iPhone” is open on the Mac.",
        "fr": "Mac introuvable. Vérifiez que les deux appareils sont sur le même Wi-Fi et que « Associer un iPhone » est ouvert sur le Mac.",
        "es": "No se encontró el Mac. Comprueba que los dos dispositivos están en la misma Wi-Fi y que «Vincular un iPhone» está abierto en el Mac."},
    "بدون إنترنت ولا حساب: يتصل الهاتف بوقتي على الماك مباشرة عندما يكونان على شبكة Wi-Fi نفسها. المهام والجلسات تُزامَن في الاتجاهين.": {
        "en": "No internet, no account: your phone connects straight to Waqti on the Mac when both are on the same Wi-Fi. Tasks and sessions sync both ways.",
        "fr": "Sans internet ni compte : votre téléphone se connecte directement à Waqti sur le Mac quand les deux sont sur le même Wi-Fi. Les tâches et les sessions se synchronisent dans les deux sens.",
        "es": "Sin internet ni cuenta: tu teléfono se conecta directamente a Waqti en el Mac cuando ambos están en la misma Wi-Fi. Las tareas y las sesiones se sincronizan en ambos sentidos."},
    "هنا: امسح رمز QR الظاهر على الماك أو اكتب الرقم.": {"en": "Here: scan the QR code on the Mac or type the code.", "fr": "Ici : scannez le code QR affiché sur le Mac ou tapez le code.", "es": "Aquí: escanea el código QR del Mac o escribe el código."},
    "ستُزامَن التعديلات عندما يتصل الماك": {"en": "Your changes will sync when the Mac is reachable", "fr": "Vos modifications seront synchronisées quand le Mac sera joignable", "es": "Tus cambios se sincronizarán cuando el Mac esté disponible"},
    "عنوان الماك": {"en": "Mac address", "fr": "Adresse du Mac", "es": "Dirección del Mac"},
    "تُزامَن المهام وجلسات التركيز عند فتح التطبيق وعند الخروج منه. لا يُرسل شيء إلى أي خادم.": {
        "en": "Tasks and focus sessions sync when you open and leave the app. Nothing is sent to any server.",
        "fr": "Les tâches et les sessions de concentration se synchronisent à l’ouverture et à la sortie de l’app. Rien n’est envoyé à un serveur.",
        "es": "Las tareas y las sesiones de enfoque se sincronizan al abrir y al salir de la app. No se envía nada a ningún servidor."},
    "لا يوجد ملخص بعد. اسحب للأسفل للمزامنة مع الماك.": {"en": "No summary yet. Pull down to sync with the Mac.", "fr": "Pas encore de résumé. Tirez vers le bas pour synchroniser avec le Mac.", "es": "Aún no hay resumen. Desliza hacia abajo para sincronizar con el Mac."},
}

# InfoPlist.strings per language (Arabic is the source in the build settings).
INFOPLIST = {
    "ar": {"CFBundleDisplayName": "وقتي",
           "NSCalendarsFullAccessUsageDescription": "يقرأ وقتي أحداث تقاويمك على هذا الجهاز ليعرض يومك وأسبوعك، ويضيف الأحداث ويعدّلها عندما تطلب ذلك.",
           "NSCameraUsageDescription": "يستخدم وقتي الكاميرا لمسح رمز الربط الظاهر على الماك فقط.",
           "NSLocalNetworkUsageDescription": "يبحث وقتي عن وقتي على الماك في شبكتك المحلية ليزامن مهامك وجلساتك معه مباشرة، بدون إنترنت."},
    "en": {"CFBundleDisplayName": "Waqti",
           "NSCalendarsFullAccessUsageDescription": "Waqti reads your calendars on this device to show your day and week, and adds or edits events when you ask.",
           "NSCameraUsageDescription": "Waqti uses the camera only to scan the pairing code shown on the Mac.",
           "NSLocalNetworkUsageDescription": "Waqti looks for Waqti on your Mac on your local network to sync your tasks and sessions with it directly, without the internet."},
    "fr": {"CFBundleDisplayName": "Waqti",
           "NSCalendarsFullAccessUsageDescription": "Waqti lit vos calendriers sur cet appareil pour afficher votre journée et votre semaine, et ajoute ou modifie des événements à votre demande.",
           "NSCameraUsageDescription": "Waqti utilise l’appareil photo uniquement pour scanner le code d’association affiché sur le Mac.",
           "NSLocalNetworkUsageDescription": "Waqti cherche Waqti sur votre Mac dans votre réseau local pour y synchroniser directement vos tâches et sessions, sans internet."},
    "es": {"CFBundleDisplayName": "Waqti",
           "NSCalendarsFullAccessUsageDescription": "Waqti lee tus calendarios en este dispositivo para mostrar tu día y tu semana, y añade o edita eventos cuando se lo pides.",
           "NSCameraUsageDescription": "Waqti usa la cámara solo para escanear el código de vinculación que muestra el Mac.",
           "NSLocalNetworkUsageDescription": "Waqti busca Waqti en tu Mac en tu red local para sincronizar tus tareas y sesiones directamente, sin internet."},
}
