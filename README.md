# سجّل — Sajjil

تطبيق حضور جامعي موحّد (أستاذ + طالب) يعمل **أوفلاين بالكامل** بدون إنترنت، مصمم بمعمارية **Flutter** نظيفة ومقسّمة ومنفصلة تماماً عن Mawgood Prof.

## أهم المزايا (الفرق عن Mawgood Prof)
- **تطبيق واحد موحّد** لكل المنصات: Android / iOS / Windows (مع دعم `sqflite_common_ffi` لتفادي شاشة الويندوز البيضاء).
- **تحضير هجين ضد الغش:**
  1. **BLE Offline** (بث/مسح بلوتوث بكود المحاضرة 4 أرقام + معرف الجهاز).
  2. **Dynamic QR Code** يتغيّر تلقائياً كل **10 ثواني** (HMAC-SHA256) على شاشة الدكتور/البروجيكتور — مثالي للمدرجات الكبيرة والموبايلات القديمة.
  3. **Device Binding** (ربط الرقم الجامعي بالجهاز + مهلة 3 دقائق قبل تعديل بيانات الطالب + كشف أي جهاز يحاول تسجيل رقمين في نفس المحاضرة).
- **استيراد/تصدير كامل:**
  - استيراد طلاب المادة من ملف **Excel** (مع اختيار الأعمدة تلقائياً).
  - تصدير حضور المادة كـ **Excel** أو تقرير **PDF** جاهز للمشاركة على جروب الدفعة.
- **مخطط الطالب + الأعذار:** جدول مواد الطالب + سجل حضوره + تقديم أعذار محلية جاهزة للمزامنة.
- **جاهز للمزامنة السحابية Row-Level Sync:** كل سجل يحمل `id` (UUID) و`updated_at` و`deleted` (تجنّب تعارض الـ JSON blob).

## البناء على Codemagic (500 دقيقة مجانية/شهر على M2 Mac)
1. ارفع فولدر `C:\MY\Sajjil` إلى مستودع Git جديد (على **GitHub** أو **GitLab** أو **Bitbucket** — الاستضافة مجانية حتى لو دقايق GitHub Actions خلصت).
2. افتح **Codemagic** → **Add application** → اختر المستودع الجديد.
3. Codemagic هتقرأ ملف `codemagic.yaml` تلقائياً وتظهرلك 2 workflows:
   - `Sajjil Android APK (Free M2)` → يطلعلك ملف **`.apk` جاهز** للتحميل.
   - `Sajjil iOS Unsigned IPA` → يطلعلك ملف **`.ipa`** جاهز لـ Sideloadly أو تجهيز TestFlight.
4. اضغط **Start new build** وحمّل الملف من **Artifacts**.

## هيكل المشروع
```text
lib/
  main.dart                    # نقطة التشغيل + تهيئة SQLite (موبايل + ويندوز)
  core/
    i18n.dart                  # ترجمة عربي / إنجليزي (RTL/LTR)
    theme.dart                 # Material 3 Navy + Emerald (Light / Dark)
    security.dart              # Dynamic QR token (HMAC-SHA256 كل 10 ثواني) + Device ID
  data/
    models.dart                # University, Subject, Student, Session, Attendance, Adjustment, Excuse
    local_db.dart              # SQLite offline-first + Row-level sync metadata
  features/
    onboarding/                # اختيار اللغة + اختيار الدور (دكتور / طالب)
    professor/                 # الجامعات، المواد، الطلاب، المحاضرة الحية (BLE + QR)، تقارير Excel/PDF
    student/                   # تسجيل البيانات (Device Binding)، تسجيل الحضور (BLE + QR)، جدول موادي، الأعذار
    settings/                  # اللغة، المظهر (فاتح/داكن)، تغيير الدور، معلومات الجهاز
```
