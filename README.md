# سجّل — Sajjil Attendance & Campus OS

تطبيق **سجّل (Sajjil)** لنظام الحضور الجامعي الموثوق **بدون إنترنت أولًا (Offline-First)** عبر:
- **البلوتوث منخفض الطاقة (BLE)** بوضعين: البث التفاعلي من الطالب أو البث واسع النطاق من الدكتور (SigV2 + HMAC-SHA256 المتزامن مع الخادم + دعم iOS & Android).
- **مسح/توليد QR متزامن وموقّت**.
- **قفل الجهاز المزدوج Anti-Proxy** لمنع تسجيل الحضور بالإنابة أو تبديل أرقام الطلاب بين الهواتف (`student_device_locks` + `register_student_device` + `submit_proof_anywhere`).
- **تقارير PDF عربية متصلّة ومشكّلة (Amiri TTF + `ArabicPdfHelper`)** وتصدير/استيراد **Excel** ذكي (`.xlsx` / `.xls` / `.csv`).
- **مساعد سجل الذكي (AI / AI Pro)** متصل عبر Edge Function `sajjil-assistant` مع نظام حصص متوازن وذاكرة محلية.
- **لوحة إدارة متكاملة (`admin/index.html`)** لإدارة الحسابات، الكتالوج الجامعي (20 جامعة / 240 كلية)، الفواتير والأسعار، والدعم.

---

## البناء والتشغيل (Build & CI)

- **الفرع الرئيسي:** `main` على GitHub (`Mohamedddr/Sajjil`)
- **البناء السحابي المعتمد (Release Signed APK + Analyzer + Unit Tests):** [`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml)
- **ملفات CI القديمة (مؤرشفة فقط للمرجعية):** [`docs/legacy_ci/`](docs/legacy_ci/)
- **خريطة المشروع والملفات:** [`docs/PROJECT_MAP.md`](docs/PROJECT_MAP.md)
- **متابعة التقدم والخطوات:** [`docs/PROGRESS_TRACKER.md`](docs/PROGRESS_TRACKER.md)
- **سياسة الخصوصية:** [`PRIVACY.md`](PRIVACY.md)

## قاعدة البيانات والخدمات السحابية (Supabase)

- المشروع المخصّص لـ **سجّل**: `ewnvyqsmrxtvszhogjtm` (مستقل تمامًا عن أي مشروع آخر).
- Edge Functions:
  - `supabase/functions/sajjil-assistant/index.ts`
  - `supabase/functions/admin-accounts/index.ts`
- لتحديث خطط Supabase أو قاعدة البيانات، راجع [`backend/schema.sql`](backend/schema.sql).
