(() => {
  const dict = {
    ar: {
      brandName: 'سجّل — Sajjil',
      brandSub: 'نظام الحضور الجامعي الذكي',
      navModes: 'آلية العمل',
      navProf: 'للدكتور والمعيد',
      navShield: 'مكافحة الغش',
      navAi: 'المساعد Prof',
      navFaq: 'الأسئلة',
      navSupport: 'الدعم الفني',
      navPrivacy: 'الخصوصية',
      navDownload: 'تحميل التطبيق',
      roleProfBtn: '👨‍🏫 تطبيق الدكتور',
      roleStuBtn: '🎓 تطبيق الطالب',
      simDocTitle: 'تطبيق الدكتور',
      simStuTitle: 'هاتف الطالب',
      aiTag1: 'Google Sign-In سريع',
      aiTag2: 'تبديل حساب ودور بضغطة',
      aiTag3: 'نسخ احتياطي سحابي مضغوط',
      faq1Q: 'هل يشتغل سجّل لو المدرج مفهوش إنترنت لا عند الدكتور ولا عند الطلبة؟',
      faq1A: 'نعم. البث والاستقبال عبر البلوتوث (BLE) والـ QR المحلي يتمون 100% بدون إنترنت، وتُحفظ إثباتات الحضور في طابور محلي مع توقيت الالتقاط الفعلي لتُزامَن تلقائيًا لاحقًا.',
      faq2Q: 'لو طالب حاول يسجّل لزميله بنفس الموبايل أو يغيّر رقمه الجامعي، ماذا يحدث؟',
      faq2A: 'السيرفر يربط كل رقم جامعي ببصمة الجهاز لمدة 7 أيام (Two-Way Lock)، ويرفض محاولة التسجيل بالإنابة مع توضيح سبب الرفض. ولو طالب غيّر موبايله فعليًا يقدر الدكتور يفك الربط من صفحته.',
      faq3Q: 'هل يستهلك التطبيق باقة موبايل الطالب بسرعة؟',
      faq3A: 'لا؛ سجّل يتضمن وضع توفير الباقة (Data Saver)، وإشارات الحضور تُبث بالبلوتوث محليًا، والمزامنة ترسل حزم بيانات نصية مضغوطة صغيرة جدًا.',
      faq4Q: 'ما هي صيغ ملفات الطلاب المدعومة في الاستيراد؟',
      faq4A: 'يدعم ملفات .xlsx (مع معالج استرجاع مباشر للأرشيف التالف أو المضغوط بالبث المباشر)، وملفات .ods، و.csv، وجداول .docx، وحتى الجداول المصدرة من بوابات الجامعات المصرية.',
      heroPill: 'يعمل أوفلاين بالكامل • بلوتوث BLE + QR متغيّر',
      heroTitleStart: 'أخذ الغياب وإدارة المحاضرات',
      heroTitleGrad: 'في 5 دقائق — حتى بدون إنترنت',
      heroSub:
        'تطبيق موحّد للدكتور والطالب: بث سريع بالبلوتوث والـ QR المتجدد كل 10 ثوانٍ، منع تسجيل الحضور بالإنابة بقفل الأجهزة المزدوج، وتقارير Excel وPDF عربية جاهزة فورًا.',
      ctaDownload: 'تحميل النسخة الأحدث للأندرويد',
      ctaDemo: 'جرّب المحاكاة الحية ↓',
      trustOffline: 'أوفلاين 100%',
      trustProxy: 'حماية من التحايل',
      trustData: 'وضع توفير الباقة',
      trustUni: '20 جامعة • 240 كلية',
      badgeRadar: 'رادار BLE + QR كل 10ث',
      badgeLock: 'قفل جهازين 7 أيام',
      kpi1Num: '400+',
      kpi1Lbl: 'طالب في المدرج في دقائق',
      kpi2Num: '240',
      kpi2Lbl: 'كلية مصرية في الكتالوج',
      kpi3Num: '3',
      kpi3Lbl: 'حالات مزامنة أوفلاين ولايف',
      kpi4Num: '10ث',
      kpi4Lbl: 'تجدد رمز الـ QR لمنع التصوير',
      modesKicker: 'تقنية سجّل للمدرجات المصرية',
      modesTitle: 'تحت سيطرتك في كل ظروف الشبكة',
      modesSub: 'اضغط على أي سيناريو شبكة لترى كيف يحفظ سجّل الحضور بدقة التوقيت الفعلي دون ضياع طالب واحد.',
      mode1Title: '1. الدكتور والطالب متصلين',
      mode1Sub: 'تسجيل لايف فوري في لحظتها',
      mode2Title: '2. الدكتور متصل والطالب أوفلاين',
      mode2Sub: 'حفظ محلي + مهلة رفع تلقائية',
      mode3Title: '3. الدكتور أوفلاين والطلبة متصلين',
      mode3Sub: 'مطابقة ذكية عبر السيرفر لاحقًا',
      profKicker: 'قوة كاملة لهيئة التدريس',
      profTitle: 'كل أدوات الكلية في شاشة واحدة واضحة',
      profSub: 'من استيراد قوائم الطلبة المعقدة إلى توزيع الدرجات السرية وتقارير الـ PDF العربية المتصلة.',
      b1Title: 'استيراد Excel ذكي لأي صيغة جامعية',
      b1Desc:
        'يقرأ ملفات .xlsx و .ods و .csv وجداول .docx وحتى ملفات .xls المصنوعة بـ HTML من بوابات مثل ابن الهيثم، مع كشف تلقائي لعمود الاسم والرقم الجامعي بدون أخطاء الصيغة العلمية.',
      b2Title: 'تقارير PDF عربية متصلّة ومشكّلة',
      b2Desc: 'تصدير تقارير الحضور بالمحاضرة أو الفلترة المخصّصة بخط Amiri العربي الواضح مع نسب الغياب والبونص.',
      b3Title: 'الدرجات السرية بالرقم الجامعي',
      b3Desc: 'ارفع شيت درجات الميدتيرم أو الأعمال، وكل طالب يوصله رقمه ودرجته سرًا على هاتفه فقط بدل نشر ملف عام.',
      b4Title: 'بونص وخصم + سكاشن بمواعيد متعددة',
      b4Desc: 'إدارة أكثر من سكشن لنفس المادة، بونص فردي أو جماعي لكل الحاضرين، صندوق أعذار بموافقة ورفض، واستبيانات فورية.',
      b5Title: 'حماية مزدوجة ضد الحضور بالإنابة (Anti-Proxy)',
      b5Desc:
        'قفل الجهازين على السيرفر يربط الرقم الجامعي بهاتف الطالب لمدة 7 أيام لمنع تسجيل زميله بنفس الهاتف، مع مهلة تعديل محمية وتوقيت التقاط فعلي للإشارة لا يتأثر بتأخر الإنترنت.',
      aiKicker: 'Prof AI & Admin OS',
      aiTitle: 'تعرف على Prof — مساعدك الجامعي الذكي + لوحة الإدارة',
      aiDesc:
        'شخصية تفاعلية عائمة بذاكرة محلية، ينشئ الجامعات وينقل المواد، يصدر تقارير الدرجات والحضور، يلخص آراء الطلبة بعد تنقية الألفاظ، وينفذ الأوامر المجمّعة بعد تأكيدك.',
      aiU1: '«اعملي جامعتين وانقل المواد وصدرلي إكسيل اللي درجاتهم أقل من 60%»',
      aiB1: 'جهّزتلك خطة من 4 خطوات + ملف Excel جاهز. هل أعتمد التنفيذ؟',
      aiYes: 'تأكيد التنفيذ ✓',
      aiNo: 'إلغاء',
      supKicker: 'الدعم المباشر',
      supTitle: 'تواصل مع فريق دعم سجّل',
      supSub: 'واجهت مشكلة في التسجيل، نسيت كلمة المرور، أو عايز تفعل باقة Pro / AI Pro لكلية أو دكتور؟ ابعتلنا رسالتك وهتوصل مباشرة لمكتب الدعم في لوحة الإدارة.',
      supAdminLink: 'بوابة الإدارة',
      supSendBtn: 'إرسال رسالة الدعم ←',
      faqKicker: 'أسئلة متكررة',
      faqTitle: 'كل ما يهم الدكتور والطالب',
      ctaTitle: 'جاهز لتجربة سجّل في محاضرتك القادمة؟',
      ctaSub: 'حمّل نسخة الأندرويد الموقّعة مباشرة من GitHub أو راجع لوحة الإدارة وسياسة الخصوصية.',
      ctaBtn1: 'تحميل الـ APK من GitHub',
      ctaBtn2: 'سياسة الخصوصية',
      footCopy: '© 2026 سجّل (Sajjil) — نظام الحضور الجامعي الذكي',
      footRepo: 'المستودع الرسمي على GitHub',
      footActions: 'تحديثات البناء (APK)',
      footSupport: 'تواصل مع الدعم',
      footPrivacy: 'سياسة الخصوصية',
    },
    en: {
      brandName: 'Sajjil — سجّل',
      brandSub: 'Smart Campus Attendance OS',
      navModes: 'How It Works',
      navProf: 'Professors',
      navShield: 'Anti-Proxy',
      navAi: 'Prof AI',
      navFaq: 'FAQ',
      navSupport: 'Support',
      navPrivacy: 'Privacy',
      navDownload: 'Download App',
      roleProfBtn: '👨‍🏫 Professor App',
      roleStuBtn: '🎓 Student App',
      simDocTitle: 'Professor App',
      simStuTitle: 'Student Phone',
      aiTag1: '1-Tap Google Sign-In',
      aiTag2: 'Instant Account & Role Switcher',
      aiTag3: 'Gzip Cloud Backups',
      faq1Q: 'Does Sajjil work if neither the professor nor students have internet in the hall?',
      faq1A: 'Yes. BLE broadcast/scan and local QR work 100% offline. Attendance proofs stay sealed locally with exact capture timestamps and sync automatically once online.',
      faq2Q: 'What happens if a student tries to mark attendance for a classmate or swap IDs?',
      faq2A: 'The server binds each Student ID to one phone for 7 days (Two-Way Lock) and rejects proxy attempts with a clear reason. Doctors can unbind legitimate new phones in one tap.',
      faq3Q: 'Does Sajjil consume much mobile data?',
      faq3A: 'No. BLE runs completely offline, Data Saver shrinks payloads, and queued proofs upload in tiny compressed JSON calls.',
      faq4Q: 'Which student roster file formats are supported?',
      faq4A: 'Supports .xlsx (including broken-EOCD/Data-Descriptor recovery), .ods, .csv, .docx roster tables, and portal HTML-table .xls exports.',
      heroPill: '100% Offline-First • BLE Radar + Rotating 10s QR',
      heroTitleStart: 'Take Hall Attendance & Manage Courses',
      heroTitleGrad: 'in 5 Minutes — Even Offline',
      heroSub:
        'One unified Flutter app for professors and students: fast BLE & 10-second rotating QR, two-way server device binding to stop proxy attendance, and clean Arabic/English Excel & PDF reports.',
      ctaDownload: 'Download Latest Android APK',
      ctaDemo: 'Try Live Simulator ↓',
      trustOffline: '100% Offline',
      trustProxy: 'Anti-Proxy Lock',
      trustData: 'Data Saver Mode',
      trustUni: '20 Universities • 240 Faculties',
      badgeRadar: 'BLE Radar + 10s QR',
      badgeLock: '7-Day Device Lock',
      kpi1Num: '400+',
      kpi1Lbl: 'Students checked in minutes',
      kpi2Num: '240',
      kpi2Lbl: 'Egyptian faculties preloaded',
      kpi3Num: '3',
      kpi3Lbl: 'Resilient offline & live sync modes',
      kpi4Num: '10s',
      kpi4Lbl: 'QR rotation against screenshot sharing',
      modesKicker: 'Built for Real Campus Connectivity',
      modesTitle: 'Total Control Under Any Network Condition',
      modesSub: 'Click any scenario below to watch how Sajjil preserves true capture timestamps without dropping a student.',
      mode1Title: '1. Both Online (Live Sync)',
      mode1Sub: 'Instant verification on professor screen',
      mode2Title: '2. Professor Online, Student Offline',
      mode2Sub: 'Local proof queue + flexible upload deadline',
      mode3Title: '3. Professor Offline, Students Online',
      mode3Sub: 'Cloud holding + automatic reconciliation later',
      profKicker: 'Professor & TA Power Suite',
      profTitle: 'Everything in One Clear Workflow',
      profSub: 'From messy university portal spreadsheets to private grade drops and formatted Arabic PDFs.',
      b1Title: 'Smart Spreadsheet Importer',
      b1Desc:
        'Reads .xlsx, .ods, .csv, .docx roster tables, and HTML-table fake .xls exports from university portals with automatic ID/Name detection and ZIP recovery.',
      b2Title: 'Connected Arabic PDF & Excel Reports',
      b2Desc: 'Generates legible RTL Arabic PDF sheets (Amiri font) and Excel workbooks tracking attendance rates, bonuses, and deductions.',
      b3Title: 'Private Student Grade Drops',
      b3Desc: 'Upload an exam sheet keyed by Student ID — each student receives only their own score privately instead of leaking the whole class.',
      b4Title: 'Multi-Section Schedules & Bonus Tools',
      b4Desc: 'Run multiple lab/section time slots per course, award bulk attendance bonuses, review excuses with replies, and send live surveys.',
      b5Title: 'Two-Way Anti-Proxy Security Shield',
      b5Desc:
        'Server-enforced 7-day device binding blocks one phone from marking attendance for a classmate, paired with 10s rotating QR tokens and true capture-time validation.',
      aiKicker: 'Prof AI & Admin OS',
      aiTitle: 'Meet Prof — Your Smart Campus AI + Operations Dashboard',
      aiDesc:
        'Playful floating mascot with local memory: creates universities, moves courses, exports grade/attendance threshold sheets, moderates feedback, and asks before every bulk mutation.',
      aiU1: '"Create 2 universities, move my courses, and export students under 60% grade"',
      aiB1: 'Prepared a 4-step plan + filtered Excel sheet. Confirm execution?',
      aiYes: 'Confirm Action ✓',
      aiNo: 'Cancel',
      supKicker: 'Direct Support',
      supTitle: 'Contact Sajjil Support Team',
      supSub: 'Need account recovery, institution onboarding, or Pro / AI Pro activation? Send us a message straight into the Sajjil Admin Support Desk.',
      supAdminLink: 'Admin Portal',
      supSendBtn: 'Send Support Message →',
      faqKicker: 'FAQ',
      faqTitle: 'Common Questions',
      ctaTitle: 'Ready to Run Sajjil in Your Next Lecture?',
      ctaSub: 'Grab the signed Android APK directly from GitHub Actions or review our Privacy Policy.',
      ctaBtn1: 'Get APK on GitHub',
      ctaBtn2: 'Privacy Policy',
      footCopy: '© 2026 Sajjil — Smart University Attendance System',
      footRepo: 'Official GitHub Repository',
      footActions: 'APK Builds (Actions)',
      footSupport: 'Contact Support',
      footPrivacy: 'Privacy Policy',
    },
  };

  let curLang = localStorage.getItem('sajjil_site_lang') || 'ar';
  let curMode = 'both_online';
  let curRole = 'prof';
  let curTab = 'live';
  let bonusAdded = false;

  const modeStates = {
    both_online: {
      ar: {
        docStatus: 'متصل • يبث إشارة BLE + QR كل 10ث',
        a1: 'بث مباشر بالبلوتوث',
        midTitle: 'سحابة سجّل (تأكيد فوري)',
        midSub: 'فحص التوقيع + قفل الجهاز خلال ثانية',
        a2: 'تأكيد فوري',
        stuStatus: 'متصل • التقط الإشارة وسجّل ✓',
        caption: 'الحالة 1 (متصلان): الدكتور يبث، الطالب يلتقط، والسيرفر يظهر الحضور لحظيًا على شاشة الدكتور مع إشعار تأكيد فوري للطالب.',
      },
      en: {
        docStatus: 'Online • Broadcasting BLE + 10s QR',
        a1: 'Live BLE / QR signal',
        midTitle: 'Sajjil Cloud (Instant Match)',
        midSub: 'Validates HMAC + device lock in <1s',
        a2: 'Instant confirm',
        stuStatus: 'Online • Captured & Confirmed ✓',
        caption: 'Mode 1 (Both Online): Professor broadcasts, students capture, and live names appear instantly on the professor dashboard.',
      },
    },
    student_offline: {
      ar: {
        docStatus: 'متصل • فتح مهلة رفع اختيارية (12–336 ساعة)',
        a1: 'التقاط بدون نت',
        midTitle: 'طابور الهاتف المحلي',
        midSub: 'محفوظ بتوقيت الالتقاط الحقيقي',
        a2: 'يرسل تلقائيًا بالنت',
        stuStatus: 'أوفلاين • تم الحفظ — بانتظار الإنترنت',
        caption: 'الحالة 2 (الطالب بدون إنترنت): يتسجّل إثبات الحضور محليًا على جهاز الطالب بتوقيت الالتقاط، ويرتفع تلقائيًا للسيرفر فور رجوع الشبكة ضمن مهلة الدكتور.',
      },
      en: {
        docStatus: 'Online • Sets optional upload window (12–336h)',
        a1: 'Offline capture',
        midTitle: 'Student Local Proof Queue',
        midSub: 'Sealed with true capture timestamp',
        a2: 'Auto-syncs online',
        stuStatus: 'Offline • Saved locally — awaits internet',
        caption: 'Mode 2 (Student Offline): Proof stays sealed locally with exact capture time and uploads automatically once internet returns within the professor’s deadline.',
      },
    },
    doctor_offline: {
      ar: {
        docStatus: 'أوفلاين • حُفظ الكود والسر محليًا بالمحاضرة',
        a1: 'التقط الطلاب البث',
        midTitle: 'قائمة انتظار الدكتور السحابية',
        midSub: 'السيرفر يحفظ إثباتات الطلبة المتصلين',
        a2: 'مطابقة عند اتصال الدكتور',
        stuStatus: 'متصل • أرسل الإثبات وبانتظار الدكتور',
        caption: 'الحالة 3 (الدكتور بدون إنترنت): يسجّل الدكتور المحاضرة محليًا ويبث عاديًا؛ الطلبة المتصلون يرسلون إثباتهم للسيرفر ليطابقهم فور اتصال الدكتور.',
      },
      en: {
        docStatus: 'Offline • Session & HMAC key stored locally',
        a1: 'Students captured BLE',
        midTitle: 'Cloud Waiting Buffer',
        midSub: 'Holds online students’ proofs safely',
        a2: 'Matches when Prof syncs',
        stuStatus: 'Online • Uploaded — waiting for professor',
        caption: 'Mode 3 (Professor Offline): Professor teaches and broadcasts offline; online students upload proofs to the cloud, and auto-reconciliation runs the moment professor reconnects.',
      },
    },
  };

  function renderPhoneMockup() {
    const ar = curLang === 'ar';
    const tabsWrap = document.getElementById('phone-subtabs');
    const body = document.getElementById('phone-body');
    const statusLbl = document.getElementById('phone-status-role');
    if (!tabsWrap || !body) return;

    statusLbl.textContent = curRole === 'prof' ? (ar ? 'وضع الدكتور' : 'Prof Mode') : (ar ? 'وضع الطالب' : 'Student Mode');

    const tabs = curRole === 'prof'
      ? [
          { id: 'live', l: ar ? 'البث والـ QR' : 'Live BLE/QR' },
          { id: 'excel', l: ar ? 'الطلاب & Excel' : 'Excel Roster' },
          { id: 'grades', l: ar ? 'بونص ودرجات' : 'Marks & Grades' },
        ]
      : [
          { id: 'radar', l: ar ? 'تسجيل الحضور' : 'Attend Now' },
          { id: 'history', l: ar ? 'سجل الإثباتات' : 'Proof Log' },
          { id: 'excuse', l: ar ? 'الدرجات والأعذار' : 'Grades/Excuses' },
        ];

    if (!tabs.some((t) => t.id === curTab)) curTab = tabs[0].id;

    tabsWrap.innerHTML = tabs
      .map((t) => `<button type="button" class="${t.id === curTab ? 'on' : ''}" data-ptab="${t.id}">${t.l}</button>`)
      .join('');

    tabsWrap.querySelectorAll('button').forEach((btn) => {
      btn.addEventListener('click', () => {
        curTab = btn.dataset.ptab;
        renderPhoneMockup();
      });
    });

    if (curRole === 'prof') {
      if (curTab === 'live') {
        body.innerHTML = `
          <div class="sim-card sim-hero-card">
            <div class="sim-row">
              <div>
                <small style="opacity:.85;font-size:.7rem">${ar ? 'شبكات الحاسب (CS301)' : 'Computer Networks'}</small>
                <div style="font-weight:900;font-size:1.15rem">${ar ? 'كود البث: 58412' : 'Code: 58412'}</div>
              </div>
              <button type="button" class="sim-mini-btn" id="demo-bonus-btn">${bonusAdded ? (ar ? 'تمت الإضافة ✓' : 'Awarded ✓') : (ar ? '+2 بونص للحضور' : '+2 Present Bonus')}</button>
            </div>
            <div style="margin-top:8px;font-size:.73rem;opacity:.92">${ar ? 'QR يتغيّر كل 10 ثوانٍ • قفزات BLE نشطة (0-2)' : 'QR rotates every 10s • BLE relay hops active'}</div>
          </div>
          <div class="sim-card">
            <div class="sim-row">
              <b>${ar ? 'الحضور المؤكد الآن' : 'Confirmed Live'}</b>
              <span class="sim-pill">${ar ? '142 / 150 طالب' : '142 / 150 Present'}</span>
            </div>
            <div style="margin-top:7px;font-size:.76rem;color:#475569">
              ${ar ? '• أحمد خالد (202610012) — تأكيد مباشر' : '• Ahmed Khaled (202610012) — Direct BLE'}<br>
              ${ar ? '• مريم عادل (202610019) — عبر QR متجدد' : '• Mariam Adel (202610019) — Rotating QR'}
            </div>
          </div>
          <div class="sim-card">
            <div class="sim-row">
              <span>${ar ? 'محاولة تبديل هاتف لصديق' : 'Blocked Proxy Attempt'}</span>
              <span class="sim-pill warm">${ar ? 'مرفوض (قفل 7 أيام)' : 'Blocked (7d Lock)'}</span>
            </div>
          </div>
        `;
        document.getElementById('demo-bonus-btn')?.addEventListener('click', () => {
          bonusAdded = !bonusAdded;
          renderPhoneMockup();
        });
      } else if (curTab === 'excel') {
        body.innerHTML = `
          <div class="sim-card">
            <div class="sim-row">
              <b>${ar ? 'استيراد قوائم الجامعة' : 'Smart Roster Importer'}</b>
              <span class="sim-pill">XLSX / ODS / HTML</span>
            </div>
            <p style="margin:6px 0 0;font-size:.76rem;color:#475569">
              ${ar ? 'تم التعرّف تلقائيًا على عمود الرقم الجامعي والاسم من ملف portal_students.xlsx (215 طالب).' : 'Auto-mapped ID & Name columns from portal_students.xlsx (215 students).'}
            </p>
          </div>
          <div class="sim-card">
            <div class="sim-row">
              <b>${ar ? 'تقارير عربية جاهزة' : 'Arabic PDF & Excel Export'}</b>
              <span class="sim-pill violet">Amiri PDF ✓</span>
            </div>
            <p style="margin:6px 0 0;font-size:.75rem;color:#475569">
              ${ar ? 'نسب الحضور، البونص، الغياب بعذر، وترتيب الدفعة بضغطة واحدة.' : 'Attendance %, bonus marks, excuses & rankings exported in 1 tap.'}
            </p>
          </div>
        `;
      } else {
        body.innerHTML = `
          <div class="sim-card sim-hero-card">
            <b style="font-size:.9rem">${ar ? 'الدرجات السرية بالرقم الجامعي' : 'Private Exam Grade Drop'}</b>
            <p style="margin:5px 0 0;font-size:.75rem;opacity:.92">
              ${ar ? 'أرسل شيت الميدتيرم، وكل طالب يشوف درجته هو فقط!' : 'Drop the Midterm sheet — every student sees only their own score.'}
            </p>
          </div>
          <div class="sim-card">
            <div class="sim-row"><b>${ar ? 'ملخص آراء المحاضرة (AI)' : 'AI Lecture Feedback'}</b><span class="sim-pill violet">AI Pro</span></div>
            <p style="margin:6px 0 0;font-size:.76rem;color:#475569">
              ${ar ? '«88% فهموا الجزء العملي، طلبوا مثال إضافي على التوجيه.» (بعد تنقية الألفاظ تلقائيًا)' : '"88% liked the lab demo; asked for one extra routing example."'}
            </p>
          </div>
        `;
      }
    } else {
      if (curTab === 'radar') {
        body.innerHTML = `
          <div class="sim-card sim-hero-card">
            <small style="opacity:.85;font-size:.7rem">${ar ? 'مربوط رسميًا بجهازك' : 'Device Bound • Anti-Proxy'}</small>
            <div style="font-weight:900;font-size:1.08rem;margin-top:2px">${ar ? 'جاهز لتسجيل الحضور' : 'Ready to Check In'}</div>
            <div style="font-size:.74rem;opacity:.92;margin-top:4px">${ar ? 'التقط بالبلوتوث أو امسح QR الدكتور' : 'Capture BLE signal or scan Doctor QR'}</div>
          </div>
          <div class="sim-card">
            <div class="sim-row"><b>${ar ? 'وضع توفير الباقة' : 'Data Saver Mode'}</b><span class="sim-pill">${ar ? 'مفعّل' : 'Active'}</span></div>
            <p style="margin:5px 0 0;font-size:.75rem;color:#475569">
              ${ar ? 'يقلل استهلاك باقة الموبايل لأقل حجم ممكن أثناء المزامنة.' : 'Minimizes cellular usage when syncing queued proofs.'}
            </p>
          </div>
        `;
      } else if (curTab === 'history') {
        body.innerHTML = `
          <div class="sim-card"><div class="sim-row"><b>${ar ? 'محاضرة 58412' : 'Lecture 58412'}</b><span class="sim-pill">${ar ? 'وصل وتأكد ✓' : 'Confirmed ✓'}</span></div></div>
          <div class="sim-card"><div class="sim-row"><b>${ar ? 'محاضرة 49120' : 'Lecture 49120'}</b><span class="sim-pill violet">${ar ? 'بانتظار الدكتور' : 'Waiting Doc'}</span></div></div>
          <div class="sim-card"><div class="sim-row"><b>${ar ? 'محاولة جهاز آخر' : 'Other Device'}</b><span class="sim-pill warm">${ar ? 'مرفوض: قفل الجهاز' : 'Rejected: Lock'}</span></div></div>
        `;
      } else {
        body.innerHTML = `
          <div class="sim-card"><div class="sim-row"><b>${ar ? 'درجة الميدتيرم' : 'Midterm Grade'}</b><span class="sim-pill">18.5 / 20</span></div></div>
          <div class="sim-card"><div class="sim-row"><b>${ar ? 'عذر طبي (22/12)' : 'Medical Excuse'}</b><span class="sim-pill">${ar ? 'مقبول من الدكتور ✓' : 'Approved ✓'}</span></div></div>
        `;
      }
    }
  }

  function renderMode(modeId) {
    curMode = modeId;
    const data = modeStates[modeId][curLang];
    document.querySelectorAll('.sync-tab').forEach((btn) => {
      btn.classList.toggle('on', btn.dataset.mode === modeId);
    });
    const docS = document.getElementById('sim-doc-status');
    const a1 = document.getElementById('sim-arrow-1');
    const midT = document.getElementById('sim-mid-title');
    const midS = document.getElementById('sim-mid-sub');
    const a2 = document.getElementById('sim-arrow-2');
    const stuS = document.getElementById('sim-stu-status');
    const cap = document.getElementById('sim-caption');
    if (docS) docS.textContent = data.docStatus;
    if (a1) a1.textContent = data.a1;
    if (midT) midT.textContent = data.midTitle;
    if (midS) midS.textContent = data.midSub;
    if (a2) a2.textContent = data.a2;
    if (stuS) {
      stuS.textContent = data.stuStatus;
      stuS.classList.toggle('warn', modeId !== 'both_online');
    }
    if (cap) cap.textContent = data.caption;
  }

  function applyLang(lang) {
    curLang = lang;
    localStorage.setItem('sajjil_site_lang', lang);
    document.documentElement.lang = lang;
    document.documentElement.dir = lang === 'ar' ? 'rtl' : 'ltr';
    const toggleBtn = document.getElementById('lang-toggle');
    if (toggleBtn) toggleBtn.textContent = lang === 'ar' ? 'EN' : 'عربي';

    document.querySelectorAll('[data-i18n]').forEach((el) => {
      const k = el.getAttribute('data-i18n');
      if (dict[lang][k]) el.textContent = dict[lang][k];
    });
    renderMode(curMode);
    renderPhoneMockup();
  }

  // Interactive Particle Canvas (lightweight, blue & violet signals)
  function initCanvas() {
    const canvas = document.getElementById('hero-canvas');
    if (!canvas || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    const ctx = canvas.getContext('2d');
    let w = (canvas.width = canvas.offsetWidth);
    let h = (canvas.height = canvas.offsetHeight);

    const nodes = Array.from({ length: 26 }, () => ({
      x: Math.random() * w,
      y: Math.random() * h,
      vx: (Math.random() - 0.5) * 0.45,
      vy: (Math.random() - 0.5) * 0.45,
      r: 2 + Math.random() * 2.5,
      c: Math.random() > 0.5 ? 'rgba(37, 99, 235, 0.32)' : 'rgba(124, 58, 237, 0.28)',
    }));

    window.addEventListener('resize', () => {
      w = canvas.width = canvas.offsetWidth;
      h = canvas.height = canvas.offsetHeight;
    });

    function tick() {
      if (document.hidden) {
        requestAnimationFrame(tick);
        return;
      }
      ctx.clearRect(0, 0, w, h);
      for (let i = 0; i < nodes.length; i++) {
        const n = nodes[i];
        n.x += n.vx;
        n.y += n.vy;
        if (n.x < 0 || n.x > w) n.vx *= -1;
        if (n.y < 0 || n.y > h) n.vy *= -1;

        ctx.beginPath();
        ctx.arc(n.x, n.y, n.r, 0, Math.PI * 2);
        ctx.fillStyle = n.c;
        ctx.fill();

        for (let j = i + 1; j < nodes.length; j++) {
          const m = nodes[j];
          const dx = n.x - m.x;
          const dy = n.y - m.y;
          const dist = Math.hypot(dx, dy);
          if (dist < 140) {
            ctx.beginPath();
            ctx.moveTo(n.x, n.y);
            ctx.lineTo(m.x, m.y);
            ctx.strokeStyle = `rgba(37, 99, 235, ${(1 - dist / 140) * 0.12})`;
            ctx.lineWidth = 1;
            ctx.stroke();
          }
        }
      }
      requestAnimationFrame(tick);
    }
    requestAnimationFrame(tick);
  }

  // Reveal & Counter animations
  function initObservers() {
    const revObs = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add('revealed');
            revObs.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.04, rootMargin: '0px 0px -20px 0px' }
    );
    document.querySelectorAll('[data-reveal]').forEach((el) => revObs.observe(el));

    // Navbar scroll styling
    const nav = document.getElementById('navbar');
    window.addEventListener('scroll', () => {
      if (nav) nav.classList.toggle('scrolled', window.scrollY > 24);
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    document.getElementById('lang-toggle')?.addEventListener('click', () => {
      applyLang(curLang === 'ar' ? 'en' : 'ar');
    });

    document.getElementById('menu-btn')?.addEventListener('click', () => {
      document.getElementById('nav-links')?.classList.toggle('open');
    });

    document.querySelectorAll('.nav-links a').forEach((a) => {
      a.addEventListener('click', () => document.getElementById('nav-links')?.classList.remove('open'));
    });

    document.querySelectorAll('.role-switch button').forEach((btn) => {
      btn.addEventListener('click', () => {
        curRole = btn.dataset.role;
        document.querySelectorAll('.role-switch button').forEach((b) => b.classList.toggle('on', b === btn));
        curTab = curRole === 'prof' ? 'live' : 'radar';
        renderPhoneMockup();
      });
    });

    document.querySelectorAll('.sync-tab').forEach((btn) => {
      btn.addEventListener('click', () => renderMode(btn.dataset.mode));
    });

    document.querySelectorAll('.faq-q').forEach((btn) => {
      btn.addEventListener('click', () => {
        const item = btn.closest('.faq-item');
        const ans = item.querySelector('.faq-a');
        const isOpen = item.classList.contains('open');
        document.querySelectorAll('.faq-item.open').forEach((o) => {
          o.classList.remove('open');
          o.querySelector('.faq-a').style.maxHeight = null;
        });
        if (!isOpen) {
          item.classList.add('open');
          ans.style.maxHeight = ans.scrollHeight + 'px';
        }
      });
    });

    document.getElementById('web-support-form')?.addEventListener('submit', async (e) => {
      e.preventDefault();
      const btn = document.getElementById('sup-submit');
      const status = document.getElementById('sup-status');
      const ar = curLang === 'ar';
      const name = document.getElementById('sup-name').value.trim();
      const contact = document.getElementById('sup-contact').value.trim();
      const role = document.getElementById('sup-role').value;
      const subject = document.getElementById('sup-subject').value.trim();
      const body = document.getElementById('sup-body').value.trim();
      status.className = 'sup-status';
      status.textContent = '';
      btn.disabled = true;
      try {
        const res = await fetch('https://ewnvyqsmrxtvszhogjtm.supabase.co/rest/v1/rpc/support_web_send', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            apikey: 'sb_publishable_0MtnRPuiE9r5GM57WfYezg_WcQ09JdO',
          },
          body: JSON.stringify({
            p_name: name,
            p_contact: contact,
            p_role: role,
            p_subject: subject,
            p_body: body,
          }),
        });
        const data = await res.json();
        if (res.ok && data && data.ok) {
          status.className = 'sup-status ok';
          status.textContent = ar
            ? '✓ وصلت رسالتك لمكتب الدعم في سجّل بنجاح! هنتواصل معاك على البيانات اللي كتبتها قريبًا.'
            : '✓ Support ticket sent to Sajjil Admin Desk! We will reach out shortly.';
          e.target.reset();
        } else {
          throw new Error(data?.reason || 'failed');
        }
      } catch (_) {
        status.className = 'sup-status err';
        status.textContent = ar
          ? 'تعذر الإرسال حاليًا — تأكد من البيانات أو افتح تذكرة على GitHub Issues.'
          : 'Could not submit right now — please check your inputs or use GitHub Issues.';
      } finally {
        btn.disabled = false;
      }
    });

    applyLang(curLang);
    initObservers();
    initCanvas();
  });
})();
