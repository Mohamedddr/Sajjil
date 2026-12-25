# خريطة ملفات ومجلدات مشروع سجّل (Sajjil Project Map)

> مرجع عملي محدّث لكل ملف مهم في مشروع **سجّل (Sajjil)** على اللابتوب وداخل مستودع Git.

---

## 1) المسارات الرئيسية على اللابتوب

| المسار | الغرض | يُرفع على GitHub؟ |
|---|---|---|
| `C:\MY\Sajjil` | مجلد التطبيق الأساسي وقاعدة البيانات ولوحة الإدارة والاختبارات | نعم (`Mohamedddr/Sajjil`) |
| `C:\MY\Sajjil_Secrets` | نسخة احتياطية لمفتاح التوقيع الدائم (`sajjil-release.jks`) وبيانات الاعتماد الحساسة | **لا أبدًا** (خارج Git للحماية) |
| `C:\MY\Sajjil\docs\legacy_ci` | ملفات البناء القديمة المؤرشفة (`.gitlab-ci.yml`, `codemagic.yaml`) | نعم (مرجع أرشيفي) |

---

## 2) هيكلة كود التطبيق (`lib/`)

### الأساس والإعدادات (`lib/core/`)
- [`lib/main.dart`](../lib/main.dart) — نقطة البداية (`SajjilApp`) وبوابة اختيار/تبديل الدور (`_RootGate`).
- [`lib/core/theme.dart`](../lib/core/theme.dart) — الهوية البصرية وألوان `SajjilTheme`.
- [`lib/core/i18n.dart`](../lib/core/i18n.dart) — نصوص الواجهات بالعربية والإنجليزية.
- [`lib/core/security.dart`](../lib/core/security.dart) — التشفير، HMAC، الأرقام، وثابت مهلة تعديل البيانات (`editCooldownMs`).
- [`lib/core/signal_v2.dart`](../lib/core/signal_v2.dart) — بروتوكول الإشارات الموحّد (BLE + v2).
- [`lib/core/arabic_pdf.dart`](../lib/core/arabic_pdf.dart) — مُشكّل الحروف العربية (Lam-Alef + Presentation Forms-B) وعكس اتجاه الأسطر RTL لتقارير PDF.
- [`lib/core/supabase_config.dart`](../lib/core/supabase_config.dart) — رابط ومفاتيح الاتصال العامة لمشروع Supabase (`ewnvyqsmrxtvszhogjtm`).

### البيانات المحلية والنماذج (`lib/data/`)
- [`lib/data/local_db.dart`](../lib/data/local_db.dart) — قاعدة SQLite المحلية (`PRAGMA busy_timeout = 5000`, KV store، جدول `proof_queue` مع `reject_reason`، وبصمة الجهاز المحلي `getOrCreateDeviceId()`).
- [`lib/data/models.dart`](../lib/data/models.dart) — نماذج الجامعات، المواد، السكاشن، الطلاب، والمحاضرات.

### الخدمات (`lib/services/`)
- [`lib/services/supabase_service.dart`](../lib/services/supabase_service.dart) — المصادقة (Google Sign-In الأصلي مع منتقي الحساب + البريد)، تثبيت الدور (`claimOnboardingRole`)، قفل الجهاز المزدوج (`registerStudentDevice` / `unbindStudentDevice`)، ترجمة أسباب الرفض (`friendlyProofRejectReason`)، ومزامنة السحابة.
- [`lib/services/offline_sync_service.dart`](../lib/services/offline_sync_service.dart) — طابور الحضور أوفلاين (3 حالات: لايف / أوفلاين طالب / أوفلاين دكتور) + حفظ سبب الرفض الحقيقي.
- [`lib/services/ble_service.dart`](../lib/services/ble_service.dart) — البث والاستقبال عبر البلوتوث (Android & iOS).
- [`lib/services/report_service.dart`](../lib/services/report_service.dart) — استيراد Excel/CSV، وتصدير Excel + تقارير PDF عربية احترافية بخطوط `Amiri`.
- [`lib/services/catalog_service.dart`](../lib/services/catalog_service.dart) — كتالوج الجامعات والكليات المصرية (20 جامعة / 240 كلية).
- [`lib/services/backup_service.dart`](../lib/services/backup_service.dart) — النسخ الاحتياطي السحابي المشفّر المضغوط (`gzip` + `base64`).
- [`lib/services/entitlement_service.dart`](../lib/services/entitlement_service.dart) — باقات Free / Pro / AI Pro والمهلة والرصيد.
- [`lib/services/ad_service.dart`](../lib/services/ad_service.dart) — إدارة الإعلانات والكورسات غير المزعجة للطالب.

### الشاشات (`lib/features/` & `lib/widgets/`)
- **الدخول والحساب والإعدادات:**
  - [`lib/features/onboarding/onboarding_pages.dart`](../lib/features/onboarding/onboarding_pages.dart) — شاشة ترحيب مبسطة تضع زر Google أولًا للطلبة والدكاترة.
  - [`lib/features/shared/account_page.dart`](../lib/features/shared/account_page.dart) — بطاقة الحساب + تبديل حساب Google فورًا + تبديل البريد + تبديل الدور.
  - [`lib/features/settings/settings_page.dart`](../lib/features/settings/settings_page.dart) — إعدادات توفير الباقة (`Data Saver`) وبصمة أمان الجهاز.
  - [`lib/features/profile/profile_page.dart`](../lib/features/profile/profile_page.dart) — ملف المستخدم.
  - [`lib/features/shared/support_page.dart`](../lib/features/shared/support_page.dart) و [`lib/features/shared/surveys_pages.dart`](../lib/features/shared/surveys_pages.dart).
- **الدكتور / المعيد (`lib/features/professor/`):**
  - [`prof_home_page.dart`](../lib/features/professor/prof_home_page.dart), [`live_lecture_page.dart`](../lib/features/professor/live_lecture_page.dart), [`student_hub_page.dart`](../lib/features/professor/student_hub_page.dart) (يتضمن فك ربط جهاز الطالب), [`bonus_page.dart`](../lib/features/professor/bonus_page.dart), [`grades_page.dart`](../lib/features/professor/grades_page.dart), [`excuses_inbox_page.dart`](../lib/features/professor/excuses_inbox_page.dart), [`backup_page.dart`](../lib/features/professor/backup_page.dart), [`ai_assistant_page.dart`](../lib/features/professor/ai_assistant_page.dart).
- **الطالب (`lib/features/student/`):**
  - [`student_home_page.dart`](../lib/features/student/student_home_page.dart) (قفل الجهاز عند التسجيل والتعديل + عرض سبب رفض البصمة في السجل)، [`student_alerts_page.dart`](../lib/features/student/student_alerts_page.dart), [`student_bonus_page.dart`](../lib/features/student/student_bonus_page.dart), [`student_grades_page.dart`](../lib/features/student/student_grades_page.dart), [`courses_catalog_page.dart`](../lib/features/student/courses_catalog_page.dart).
- **الويدجت (`lib/widgets/`):**
  - [`floating_ai_orb.dart`](../lib/widgets/floating_ai_orb.dart), [`live_widgets.dart`](../lib/widgets/live_widgets.dart), [`ad_banner_dialog.dart`](../lib/widgets/ad_banner_dialog.dart).

---

## 3) الأصول، البناء، لوحة الإدارة، والباك إند

- [`assets/fonts/Amiri-Regular.ttf`](../assets/fonts/Amiri-Regular.ttf) و [`assets/fonts/Amiri-Bold.ttf`](../assets/fonts/Amiri-Bold.ttf) — خطوط PDF العربية.
- [`assets/icon/sajjil_icon.png`](../assets/icon/sajjil_icon.png) — أيقونة تطبيق `SG`.
- [`admin/index.html`](../admin/index.html) — لوحة الإدارة الشاملة.
- [`backend/schema.sql`](../backend/schema.sql) — مخطط PostgreSQL + RLS + RPCs (بما فيها `student_device_locks`, `register_student_device`, `doctor_unbind_student_device`, `claim_onboarding_role`, `submit_proof_anywhere`).
- [`backend/load_test_800.py`](../backend/load_test_800.py) — سكربت محاكاة الضغط.
- [`supabase/functions/`](../supabase/functions/) — Edge Functions (`sajjil-assistant`, `admin-accounts`).
- [`test/sajjil_core_test.dart`](../test/sajjil_core_test.dart) — الاختبارات الوحدية الأساسية.
- [`.github/workflows/build-apk.yml`](../.github/workflows/build-apk.yml) — مسار البناء السحابي المعتمد.
- [`PRIVACY.md`](../PRIVACY.md) — سياسة الخصوصية الرسمية للتطبيق.
- [`website/`](../website/index.html) + [`.github/workflows/deploy-pages.yml`](../.github/workflows/deploy-pages.yml) — الموقع التعريفي التفاعلي وصفحة الخصوصية المنشوران عبر GitHub Pages.
