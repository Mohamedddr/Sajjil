# متابعة إنجازات وخطوات مشروع سجّل (Progress Tracker)

> سجل حي واضح لكل ما اكتمل بالفعل، وما يخص الجهاز والبناء، والخطوة القادمة في Google Cloud، والمؤجلات المستقبلية.

---

## 1) ما تم إنجازه وتثبيته (Done ✓)

### أ. المصادقة والحسابات والتبديل السريع
- **واجهة دخول/إنشاء حساب مبسّطة:** زر **المتابعة بحساب Google** يظهر فورًا في المقدمة (سواء في "دخول" أو "إنشاء حساب") بينما نموذج البريد مخفي اختياريًا لمن يحتاجه.
- **إصلاح تثبيت الدور مع Google Sign-In:** عند دخول الدكتور أو المعيد بحساب Google لأول مرة، يستدعي التطبيق الدالة الآمنة `claim_onboarding_role` على Supabase ليأخذ دوره الحقيقي (`professor` / `assistant`) ومزايا البداية بدلًا من بقائه طالبًا.
- **شاشة تبديل الحساب والدور (`AccountPage`):** تبديل حساب Google بضغطة واحدة مع فتح منتقي الحسابات (`forceAccountPicker: true`)، تبديل لحساب بريد آخر، أو تبديل الدور من الإعدادات دون الحاجة لحذف بيانات التطبيق.

### ب. مكافحة تحايل الطلاب (Anti-Proxy Two-Way Device Lock)
- **على السيرفر (Supabase PostgreSQL `ewnvyqsmrxtvszhogjtm`):**
  - جدول `student_device_locks` مع سياسات RLS وفهرس `idx_sdl_device_tag`.
  - دالة `register_student_device` لمنع ربط الهاتف بأكثر من رقم جامعي (حظر 12 ساعة / 7 أيام) أو نقل نفس الرقم الجامعي لهاتف ثانٍ إلا بعد المهلة أو فك القيد من الدكتور.
  - ترقية دالة `submit_proof_anywhere` لرفض بصمات الحضور المرسلة من جهاز مرتبط بطالب آخر أو لحساب منقول لجهاز ثانٍ مع إعادة سبب رفض صريح.
  - دالة `doctor_unbind_student_device` لتمكين الدكتور من فك قفل جهاز طالب شرعي غيّر هاتفه عبر `StudentHubPage`.
- **على التطبيق (`local_db.dart` + `student_home_page.dart` + `offline_sync_service.dart`):**
  - التحقق من قفل الجهاز أثناء التسجيل وتعديل الرقم الجامعي (`_saveProfile` / `_StudentRegistrationView` / `_EditInfoCooldownPage`).
  - حفظ `reject_reason` في جدول `proof_queue` محليًا وعرض السبب الواضح للطالب بالعربية/الإنجليزية في البانر وسجل الحضور.

### ج. المرحلة 1 & 2 (جودة التقارير والبيانات)
- **تقارير PDF عربية حقيقية:** تضمين خطوط `Amiri-Regular.ttf` و`Amiri-Bold.ttf` وبناء [`ArabicPdfHelper`](../lib/core/arabic_pdf.dart) لمعالجة الحروف المتصلة ولام ألف وعكس الاتجاه RTL داخل `shareSessionPdf` و`exportCustomPdf`.
- **البيانات الكتاتوجية:** 20 جامعة و240 كلية في Supabase + `CatalogService` + تبويب الكتالوج في لوحة الإدارة.
- **حماية البيانات والخصوصية:** إنشاء [`PRIVACY.md`](../PRIVACY.md) وتقليص استهلاك الباقة في وضع توفير البيانات، وإبقاء محادثات المساعد محلية.

### د. تنظيم الملفات واللابتوب والاختبارات
- أرشفة ملفات CI القديمة (`.gitlab-ci.yml` و`codemagic.yaml`) في `docs/legacy_ci/` للإبقاء على `.github/workflows/build-apk.yml` فقط.
- الحفاظ على مفتاح التوقيع الدائم (`sajjil-release.jks`) بأمان خارج المستودع في `C:\MY\Sajjil_Secrets`.
- إضافة اختبارات وحدية في `test/sajjil_core_test.dart` للتحقق من `ArabicPdfHelper`، وتوليد بايتات PDF فعلية بخط `Amiri` (`%PDF-`)، وترجمة أسباب الرفض من السيرفر.

---

## 2) ما ينتظر لمسة يدوية منك (فقط في Google Cloud Console)

1. في صفحة **Google Auth Platform → Branding**:
   - تأكد من إضافة نطاق `github.com` ضمن **Authorized domains** (إلى جانب `ewnvyqsmrxtvszhogjtm.supabase.co`).
   - أضف رابط سياسة الخصوصية:
     `https://github.com/Mohamedddr/Sajjil/blob/main/PRIVACY.md`
   - اضغط **Save**.
2. من **Google Auth Platform → Audience**:
   - بمجرد حفظ Branding، سيُفتح زر **Publish app** — اضغطه ليتمكن جميع الدكاترة والطلبة من الدخول بحساب Google دون الاقتصار على قائمة Test Users.

---

## 3) مؤجل للمراحل القادمة (حسب قرارك)

- **بوابة الدفع الإلكتروني** (فودافون كاش / إنستاباي) بعد بدء الاشتراكات الفعلية.
- **نسخة iOS على App Store** عند تجهيز حساب Apple Developer.
- **محاضرات الأونلاين + مشاركة الشاشة** (بديل Zoom / LiveKit) بعد استقرار السيرفر.
- **نظام الشبكة الكليّاتية / White-Label** لإدارات الكليات والجامعات المتعاقدة.
