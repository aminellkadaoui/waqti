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
}

# InfoPlist.strings per language (Arabic is the source in the build settings).
INFOPLIST = {
    "ar": {"CFBundleDisplayName": "وقتي",
           "NSCalendarsFullAccessUsageDescription": "يقرأ وقتي أحداث تقاويمك على هذا الجهاز ليعرض يومك وأسبوعك، ويضيف الأحداث ويعدّلها عندما تطلب ذلك."},
    "en": {"CFBundleDisplayName": "Waqti",
           "NSCalendarsFullAccessUsageDescription": "Waqti reads your calendars on this device to show your day and week, and adds or edits events when you ask."},
    "fr": {"CFBundleDisplayName": "Waqti",
           "NSCalendarsFullAccessUsageDescription": "Waqti lit vos calendriers sur cet appareil pour afficher votre journée et votre semaine, et ajoute ou modifie des événements à votre demande."},
    "es": {"CFBundleDisplayName": "Waqti",
           "NSCalendarsFullAccessUsageDescription": "Waqti lee tus calendarios en este dispositivo para mostrar tu día y tu semana, y añade o edita eventos cuando se lo pides."},
}
