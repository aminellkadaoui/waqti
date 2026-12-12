# Reminder sources (Prayer screen)

The Prayer screen shows one item from `Resources/Reminders/reminders.json`: a short Qur'an passage or an authentic hadith from **Sahih al-Bukhari** or **Sahih Muslim** only. The texts are copied, never paraphrased, and must not be edited by hand.

## How the texts were taken

- **Qur'an**: Arabic from the `quran-simple` edition and English from `en.sahih` (Saheeh International) of the alquran.cloud API (`https://api.alquran.cloud/v1/ayah/{surah}:{ayah}/editions/quran-simple,en.sahih`), copied as returned. For ayah 1 of a surah, the API puts the basmala in front of the ayah; it was removed because it is not part of the ayah. Passages of several ayahs are the ayahs joined with a space; the reference gives the range. The app shows the verse between ﴿ ﴾ and keeps the pause marks (ۖ ۗ ۚ) on the line of the word before them (a no-break space); the letters are unchanged.
- **Hadith**: each hadith page on sunnah.com was opened (`https://sunnah.com/bukhari:N`, `https://sunnah.com/muslim:N`). The Arabic is the exact character sequence of the page (diacritics included), taken programmatically from the page between the first and last words of the quoted part, so nothing was retyped; only the page's direction marks (U+200F) were removed and its ASCII quotes around the Prophet's words were replaced by « ». The quoted part is the Prophet's words (ﷺ), with the narrator's question kept where it is needed (Bukhari 527, 528). The English is sunnah.com's English text for the same hadith, copied verbatim for the same part.
- A hadith is cited «رواه البخاري (N) ومسلم (M)» only when both pages have the same wording (Bukhari 574 / Muslim 635); otherwise only the collection whose wording is shown.
- French and Spanish show the Arabic text (no verbatim translation from these sources).

## Items

| id | Reference | Source |
|---|---|---|
| `q2_45` | [البقرة: 45] · Qur'an 2:45 (Al-Baqarah), Saheeh International | https://api.alquran.cloud/v1/ayah/2:45/editions/quran-simple,en.sahih |
| `q2_152` | [البقرة: 152] · Qur'an 2:152 (Al-Baqarah), Saheeh International | https://api.alquran.cloud/v1/ayah/2:152/editions/quran-simple,en.sahih |
| `q2_153` | [البقرة: 153] · Qur'an 2:153 (Al-Baqarah), Saheeh International | https://api.alquran.cloud/v1/ayah/2:153/editions/quran-simple,en.sahih |
| `q2_238` | [البقرة: 238] · Qur'an 2:238 (Al-Baqarah), Saheeh International | https://api.alquran.cloud/v1/ayah/2:238/editions/quran-simple,en.sahih |
| `q13_28` | [الرعد: 28] · Qur'an 13:28 (Ar-Ra'd), Saheeh International | https://api.alquran.cloud/v1/ayah/13:28/editions/quran-simple,en.sahih |
| `q20_14` | [طه: 14] · Qur'an 20:14 (Taha), Saheeh International | https://api.alquran.cloud/v1/ayah/20:14/editions/quran-simple,en.sahih |
| `q23_1_2` | [المؤمنون: 1–2] · Qur'an 23:1–2 (Al-Mu'minun), Saheeh International | https://api.alquran.cloud/v1/ayah/23:1/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/23:2/editions/quran-simple,en.sahih |
| `q103_1_3` | [العصر: 1–3] · Qur'an 103:1–3 (Al-'Asr), Saheeh International | https://api.alquran.cloud/v1/ayah/103:1/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/103:2/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/103:3/editions/quran-simple,en.sahih |
| `q94_5_6` | [الشرح: 5–6] · Qur'an 94:5–6 (Ash-Sharh), Saheeh International | https://api.alquran.cloud/v1/ayah/94:5/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/94:6/editions/quran-simple,en.sahih |
| `q94_7_8` | [الشرح: 7–8] · Qur'an 94:7–8 (Ash-Sharh), Saheeh International | https://api.alquran.cloud/v1/ayah/94:7/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/94:8/editions/quran-simple,en.sahih |
| `q33_41_42` | [الأحزاب: 41–42] · Qur'an 33:41–42 (Al-Ahzab), Saheeh International | https://api.alquran.cloud/v1/ayah/33:41/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/33:42/editions/quran-simple,en.sahih |
| `q17_78` | [الإسراء: 78] · Qur'an 17:78 (Al-Isra), Saheeh International | https://api.alquran.cloud/v1/ayah/17:78/editions/quran-simple,en.sahih |
| `q11_114` | [هود: 114] · Qur'an 11:114 (Hud), Saheeh International | https://api.alquran.cloud/v1/ayah/11:114/editions/quran-simple,en.sahih |
| `q50_39` | [ق: 39] · Qur'an 50:39 (Qaf), Saheeh International | https://api.alquran.cloud/v1/ayah/50:39/editions/quran-simple,en.sahih |
| `q3_200` | [آل عمران: 200] · Qur'an 3:200 (Ali 'Imran), Saheeh International | https://api.alquran.cloud/v1/ayah/3:200/editions/quran-simple,en.sahih |
| `q29_69` | [العنكبوت: 69] · Qur'an 29:69 (Al-'Ankabut), Saheeh International | https://api.alquran.cloud/v1/ayah/29:69/editions/quran-simple,en.sahih |
| `q99_7` | [الزلزلة: 7] · Qur'an 99:7 (Az-Zalzalah), Saheeh International | https://api.alquran.cloud/v1/ayah/99:7/editions/quran-simple,en.sahih |
| `q20_25_26` | [طه: 25–26] · Qur'an 20:25–26 (Taha), Saheeh International | https://api.alquran.cloud/v1/ayah/20:25/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/20:26/editions/quran-simple,en.sahih |
| `q62_10` | [الجمعة: 10] · Qur'an 62:10 (Al-Jumu'ah), Saheeh International | https://api.alquran.cloud/v1/ayah/62:10/editions/quran-simple,en.sahih |
| `q87_14_15` | [الأعلى: 14–15] · Qur'an 87:14–15 (Al-A'la), Saheeh International | https://api.alquran.cloud/v1/ayah/87:14/editions/quran-simple,en.sahih, https://api.alquran.cloud/v1/ayah/87:15/editions/quran-simple,en.sahih |
| `q51_56` | [الذاريات: 56] · Qur'an 51:56 (Adh-Dhariyat), Saheeh International | https://api.alquran.cloud/v1/ayah/51:56/editions/quran-simple,en.sahih |
| `q3_139` | [آل عمران: 139] · Qur'an 3:139 (Ali 'Imran), Saheeh International | https://api.alquran.cloud/v1/ayah/3:139/editions/quran-simple,en.sahih |
| `q76_25` | [الإنسان: 25] · Qur'an 76:25 (Al-Insan), Saheeh International | https://api.alquran.cloud/v1/ayah/76:25/editions/quran-simple,en.sahih |
| `q29_45` | [العنكبوت: 45] · Qur'an 29:45 (Al-'Ankabut), Saheeh International | https://api.alquran.cloud/v1/ayah/29:45/editions/quran-simple,en.sahih |
| `b527` | رواه البخاري (527) · Sahih al-Bukhari 527 (sunnah.com English) | https://sunnah.com/bukhari:527 |
| `b6412` | رواه البخاري (6412) · Sahih al-Bukhari 6412 (sunnah.com English) | https://sunnah.com/bukhari:6412 |
| `b6416` | رواه البخاري (6416) · Sahih al-Bukhari 6416 (sunnah.com English) | https://sunnah.com/bukhari:6416 |
| `b6464` | رواه البخاري (6464) · Sahih al-Bukhari 6464 (sunnah.com English) | https://sunnah.com/bukhari:6464 |
| `b1` | رواه البخاري (1) · Sahih al-Bukhari 1 (sunnah.com English) | https://sunnah.com/bukhari:1 |
| `b6406` | رواه البخاري (6406) · Sahih al-Bukhari 6406 (sunnah.com English) | https://sunnah.com/bukhari:6406 |
| `b6407` | رواه البخاري (6407) · Sahih al-Bukhari 6407 (sunnah.com English) | https://sunnah.com/bukhari:6407 |
| `b574` | رواه البخاري (574) ومسلم (635) · Sahih al-Bukhari 574, Sahih Muslim 635 (sunnah.com English) | https://sunnah.com/bukhari:574, https://sunnah.com/muslim:635 |
| `b528` | رواه البخاري (528) · Sahih al-Bukhari 528 (sunnah.com English) | https://sunnah.com/bukhari:528 |
| `b69` | رواه البخاري (69) · Sahih al-Bukhari 69 (sunnah.com English) | https://sunnah.com/bukhari:69 |
| `b39` | رواه البخاري (39) · Sahih al-Bukhari 39 (sunnah.com English) | https://sunnah.com/bukhari:39 |
| `b7405` | رواه البخاري (7405) · Sahih al-Bukhari 7405 (sunnah.com English) | https://sunnah.com/bukhari:7405 |
| `b631` | رواه البخاري (631) · Sahih al-Bukhari 631 (sunnah.com English) | https://sunnah.com/bukhari:631 |
| `m2664` | رواه مسلم (2664) · Sahih Muslim 2664 (sunnah.com English) | https://sunnah.com/muslim:2664 |
| `m223` | رواه مسلم (223) · Sahih Muslim 223 (sunnah.com English) | https://sunnah.com/muslim:223 |
| `m2999` | رواه مسلم (2999) · Sahih Muslim 2999 (sunnah.com English) | https://sunnah.com/muslim:2999 |
| `m482` | رواه مسلم (482) · Sahih Muslim 482 (sunnah.com English) | https://sunnah.com/muslim:482 |
| `m1955` | رواه مسلم (1955) · Sahih Muslim 1955 (sunnah.com English) | https://sunnah.com/muslim:1955 |
| `m671` | رواه مسلم (671) · Sahih Muslim 671 (sunnah.com English) | https://sunnah.com/muslim:671 |
| `m2699` | رواه مسلم (2699) · Sahih Muslim 2699 (sunnah.com English) | https://sunnah.com/muslim:2699 |
| `m233` | رواه مسلم (233) · Sahih Muslim 233 (sunnah.com English) | https://sunnah.com/muslim:233a |

Checked on 2026-12-12.
