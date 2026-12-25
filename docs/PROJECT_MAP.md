# خريطة مشروع سجّل (Sajjil Project Map)

دليل منظم لكل الملفات والفولدرات المهمة في المشروع — عشان كل حاجة تكون قدام عينك وتحت السيطرة.

---

## 1. مسارات مهمة على جهازك (Windows)
| المسار | الوصف | ملاحظات أمان |
|---|---|---|
| `C:\MY\Sajjil\` | المشروع الرئيسي (Flutter + Supabase + Admin OS) | مربوط بـ GitHub (`Mohamedddr/Sajjil`) |
| `C:\MY\Sajjil_Secrets\` | **مفتاح التوقيع الدائم (`sajjil-release.jks`)** + `KEYSTORE_BACKUP_INFO.txt` | **برّه الريبو تمامًا!** احفظ نسخة خاصة على Google Drive / USB ولا ترفعه لـ GitHub أبدًا |

---

## 2. هيكل المشروع جوه `C:\MY\Sajjil\`
- **`lib/main.dart`** — نقطة البداية وتشغيل التطبيق + زر الكرة الذكية العائمة.
- **`lib/core/`**
  - `i18n.dart` — الترجمة (عربي / إنجليزي) + `normalizeDigits`.
  - `theme.dart` — الألوان والتصميم (داكن / فاتح).
  - `security.dart` — QR المتغيّر الموقّع (`HMAC-SHA256` مع `bslot` / `btok`).
  - `signal_v2.dart` — بروتوكول البلوتوث المعزول (`0x534A` / `SA` / `SB` / `SigV2` للآيفون).
  - `supabase_config.dart` — رابط مشروع **Sajjil** المستقل فقط (`ewnvyqsmrxtvszhogjtm`).
- **`lib/data/`**
  - `local_db.dart` — قاعدة البيانات المحلية (SQLite v3): الجامعات، المواد، السكاشن، الطلاب، المحاضرات، الحضور، البونص، الملاحظات، **سجل محادثات AI (`ai_messages`)**.
  - `models.dart` — تعريف الكلاسات الأساسية.
- **`lib/services/`**
  - `supabase_service.dart` — كل اتصالات السحابة، الحضور اللايف، النسخ الاحتياطي السحابي، الدرجات، الاستبيانات، والذكاء الاصطناعي.
  - `ble_service.dart` — البث والاستقبال (Android/iOS) وإدارة الأذونات.
  - `offline_sync_service.dart` — المزامنة في الخلفية (`Workmanager`) + الإشعارات والتذكيرات المجدولة.
  - `backup_service.dart` — **النسخ الاحتياطي والاستعادة** (ملف `.json.gz` مضغوط + السحابة + توافق مع تصدير الإدارة).
  - `report_service.dart` — قارئ جداول ذكي ومحمي (`archive`+XML / HTML `.xls` / SpreadsheetML / UTF-16LE / UTF-8 CSV + حارس بايتات) وتصدير Excel وPDF.
  - `catalog_service.dart` — كتالوج الجامعات والكليات المصرية (أوفلاين أولًا بكاش صغير من Supabase).
  - `entitlement_service.dart` — إدارة الباقات (`free` / `pro` / `ai_pro` / `institution`) مع الكاش الأوفلاين.
  - `ad_service.dart` — الإعلانات الخفيفة (Wi-Fi مفتوح / حد 10 MB يوميًا على باقة الموبايل).
- **`lib/features/professor/`**
  - `prof_home_page.dart` — واجهة الدكتور الرئيسية (الجامعات، المواد، السكاشن، الأدوات السريعة).
  - `live_lecture_page.dart` — شاشة المحاضرة الحية (بث `BR` / `QR` لايف / رادار `AT` / حاضرين / غايبين / بونص للكل / جولات التأكيد).
  - `ai_assistant_page.dart` — **مساعد سجّل الذكي (`AI Pro v6`)** مع سجل محلي محفوظ + شريط الرصيد الواضح + كروت التأكيد.
  - `backup_page.dart` — شاشة النسخ الاحتياطي والاستعادة.
  - `student_hub_page.dart` — البحث الشامل عن الطلاب وبطاقة الطالب 360°.
  - `bonus_page.dart` / `grades_page.dart` / `excuses_inbox_page.dart` — البونص، الدرجات السرية، صندوق الأعذار.
- **`lib/features/student/`** — واجهة الطالب (`student_home_page.dart`، `student_alerts_page.dart`، `courses_catalog_page.dart`، البونص، الدرجات، الاستبيانات، الأعذار).
- **`lib/features/shared/`** — الحساب والسحابة (`account_page.dart`)، الدعم (`support_page.dart`)، الاستبيانات (`surveys_pages.dart`).
- **`lib/features/settings/`** — الإعدادات (`settings_page.dart`).
- **`lib/features/profile/`** — البروفايل الجامعي (`profile_page.dart`).
- **`lib/widgets/`** — الكرة الذكية العائمة (`floating_ai_orb.dart`)، الرادار الحي (`live_widgets.dart`)، الإعلان الخفيف (`ad_banner_dialog.dart`).
- **`admin/index.html`** — لوحة قيادة المؤسس (**Sajjil OS**): إدارة الدكاترة، الباقات، الحصص، الفواتير، تصدير **تقرير Excel كامل** و**نسخة JSON للاستعادة**.
- **`supabase/functions/sajjil-assistant/index.ts`** — Edge Function الذكاء الاصطناعي (`v8`, `gemini-3.5-flash-lite`، ذاكرة متعددة الرسائل + 19 فعل).
- **`supabase/functions/admin-accounts/index.ts`** — Edge Function إدارة حسابات الدكاترة والمعيدين وتعيين كلمات السر المؤقتة (`v2`).
- **`.github/workflows/build-apk.yml`** — البناء السحابي المجاني الموقّع رسميًا للـ APK (ARM64 + ARM).
- **`docs/Sajjil_Study_2026.pdf`** — الدراسة المالية والتقنية (6 صفحات عربية).
- **`backend/schema.sql`** — نسخة مرجعية من مخطط قاعدة البيانات.

---

## 3. الخدمات السحابية المرتبطة
- **GitHub:** `https://github.com/Mohamedddr/Sajjil` (Public — بناء APK سحابي مجاني غير محدود، والأسرار مشفّرة في Actions Secrets).
- **Supabase Project:** `Sajjil` (`ewnvyqsmrxtvszhogjtm`) — **منفصل تمامًا** عن أي مشروع قديم (`MVega` / `Radar-Prof`).
- **Gemini API:** عبر سر `GEMINI_API_KEY` داخل Supabase Secrets فقط (مش داخل التطبيق أبدًا).

---

## 4. روتين النسخ الاحتياطي السليم
1. **من التطبيق (دكتور):** `النسخ الاحتياطي` ← `نسخ الآن` (سحابي — آخر 5 نسخ) أو `حفظ ملف نسخة` (`.json.gz` صغير على Google Drive).
2. **من لوحة الإدارة (`Sajjil OS`):**
   - `تقرير Excel شامل (.xls)`: يفتح فورًا في **Excel** بكل الجداول (المواد، الطلاب، المحاضرات، الحضور، البونص، الأعذار).
   - `نسخة استعادة (.json)`: تُستخدم للاستعادة داخل التطبيق أو الحفظ على Google Drive / الهارد.
3. **من اللابتوب:** احتفظ بنسخة من `C:\MY\Sajjil_Secrets` على Google Drive خاص.
