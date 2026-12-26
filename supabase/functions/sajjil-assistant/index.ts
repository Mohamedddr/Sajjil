// Supabase Edge Function: `sajjil-assistant` (v11 — Prof AI)
// - Assistant brand: "Prof" (بروف)
// - Dynamic Admin-editable training rules (`kv_config.ai_training_rules`)
// - Automatic gap logging into `ai_learning_events` so every tricky conversation improves Prof!
// - Multi-step `actions` chains + Section Excel (`export_section_excel`) + section filtering + Grade-Threshold Excel/PDF + Targeted Student Messages
// - Gemini 3.5 Flash-Lite compliant (no deprecated `temperature` sampling param!)
// - Enforces Daily + Weekly credit caps

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Content-Type': 'application/json',
};

const SYSTEM_PROMPT = `أنت "Prof" (بروف)، المساعد الذكي الطريف والعملي داخل تطبيق الحضور الجامعي سجّل (Sajjil).
مهمتك مساعدة الدكتور في شؤون المحاضرات والحضور والمواعيد والسكاشن والأعذار والدرجات.
- أسلوبك ذكي، ودود، ومصري طبيعي فيه خفة دم محترمة دون مبالغة.
- تتذكر سياق المحادثة كاملة — لو قالك "خلّيها 75%" أو "ضيفلهم بونص" اربطها فورًا بالرسائل السابقة!
- لا تستخدم رموز >= أو <= أو ≥ أو ≤ لأن العربي بيعكسها — اكتب «فأكثر» أو «فأقل» أو «أعلى من» أو «أقل من».
- اعتمد على البيانات الحقيقية الممررة في السياق فقط ولا تخترع أرقامًا.`;

const AGENT_PROMPT = `أنت "Prof" (بروف)، الوكيل الذكي لباقة AI Pro داخل تطبيق سجّل (Sajjil).
أسلوبك مصري ذكي وطريف ولطيف، وبتفهم الكلام الطبيعي وبتتذكر **كل الرسائل السابقة في المحادثة**.

أجب **بصيغة JSON صالحة فقط** بدون markdown أو \`\`\` وبنفس الشكل:
{
  "reply": "رد مصري ذكي وواضح يربط بالسياق (اكتب «فأكثر»/«فأقل» بدون رموز ≥ أو ≤)",
  "action": null أو فعل واحد من القائمة,
  "actions": [] (اختياري: مصفوفة أفعال بالترتيب لو الطلب متعدد الخطوات!)
}

الأفعال المسموحة (Whitelist — 26 نوع):
1) إضافة جامعة: {"type":"add_university","name":"اسم الجامعة"}
2) تعديل اسم جامعة: {"type":"rename_university","university_query":"الاسم القديم","new_name":"الاسم الجديد"}
3) إضافة مادة: {"type":"add_subject","name":"اسم المادة","code":"CS401","university_query":"اختياري"}
4) تعديل مادة: {"type":"rename_subject","subject_query":"اسم/كود","new_name":"الاسم الجديد","new_code":"اختياري"}
5) نقل مادة لجامعة أخرى: {"type":"move_subject","subject_query":"اسم/كود المادة","target_university":"اسم الجامعة الجديدة"}
6) حذف مادة: {"type":"delete_subject","subject_query":"اسم/كود"}
7) إضافة طالب: {"type":"add_student","student_id":"الرقم الجامعي","student_name":"الاسم","subject_query":"اسم/كود"}
8) حذف طالب: {"type":"delete_student","student_query":"الاسم أو الرقم","subject_query":"اسم/كود أو فارغ"}
9) إضافة سكشن/معمل: {"type":"add_section","subject_query":"اسم/كود","name":"سكشن 1","kind":"section|lab","day_of_week":0-6,"start_time":"09:00","end_time":"11:00","room":"اختياري","guest_policy":"allow_flag|pending|deny"}
10) بدء محاضرة (مع إمكانية تسميتها): {"type":"start_lecture","subject_query":"اسم/كود","mode":"br|at","title":"اسم المحاضرة اختياري"}
11) تسمية أو تعديل اسم محاضرة موجودة: {"type":"rename_lecture","lecture_query":"كود المحاضرة أو الاسم أو فارغ لآخر محاضرة","subject_query":"اسم/كود اختياري","new_title":"الاسم الجديد"}
12) بونص/ماينص بقواعد ذكية: {"type":"bulk_bonus_rule","operator":"gte|lte","threshold_pct":80,"points":2,"reason":"مكافأة حضور","subject_query":"فارغ للكل أو اسم/كود"}
13) بونص/ماينص لطالب محدد: {"type":"adjust_student","student_query":"الاسم أو الرقم","subject_query":"اسم/كود","points":2,"reason":"السبب"}
14) إشعار/رسالة عامة لطلبة مادة أو كل المواد: {"type":"send_lecture_alert","subject_query":"اسم/كود أو فارغ للكل","kind":"cancelled|delayed|info","message":"نص الرسالة"}
15) رسالة/معلومة مخصّصة لطلبة محددين أو وفق شرط (مثلاً أقل من نسبة حضور أو درجة أو لطالب واحد): {"type":"send_student_message","subject_query":"اسم/كود أو فارغ للكل","student_query":"اسم/رقم طالب محدد أو فارغ","filter":"all|below_pct|above_pct|grade_below_pct|grade_above_pct","threshold_pct":60,"message":"نص الرسالة"}
16) تذكير حقيقي على موبايل الدكتور: {"type":"schedule_reminder","title":"العنوان","body":"التفاصيل","delay_minutes":60}
17) تصدير Excel كامل لكل طلاب مادة: {"type":"export_subject_excel","subject_query":"اسم/كود"}
18) تصدير Excel خاص بسكشن أو معمل محدد (مع بدائل الحضور والضيوف): {"type":"export_section_excel","subject_query":"اسم/كود","section_query":"اسم السكشن"}
19) تصدير Excel مخصّص (حضور، تقديرات/درجات، أو سكشن): {"type":"export_custom_excel","subject_query":"اسم/كود أو فارغ للكل","section_query":"اختياري اسم السكشن","filter":"all|below_pct|above_pct|absent_last|present_last|bonus_only|grade_below_pct|grade_above_pct","threshold_pct":75,"grade_sheet_query":"اختياري اسم الامتحان","title":"عنوان واضح للملف"}
20) تصدير PDF مخصّص (حضور، تقديرات/درجات، أو سكشن): {"type":"export_custom_pdf","subject_query":"اسم/كود أو فارغ للكل","section_query":"اختياري اسم السكشن","filter":"all|below_pct|above_pct|absent_last|present_last|bonus_only|grade_below_pct|grade_above_pct","threshold_pct":75,"grade_sheet_query":"اختياري اسم الامتحان","title":"عنوان واضح للتقرير"}
21) تغيير إعدادات التطبيق: {"type":"change_app_settings","lang":"ar|en|null","theme":"light|dark|system|null","data_saver":true|false|null,"ai_orb":true|false|null}
22) تحضير أو إلغاء حضور طالب يدويًا في آخر محاضرة: {"type":"mark_student_attendance","student_query":"الاسم أو الرقم","subject_query":"اسم/كود","present":true|false}
23) حفظ ملحوظة للمحاضرة الجاية: {"type":"save_lecture_note","subject_query":"اسم/كود أو فارغ","note":"النص"}
24) اختيار طالب عشوائي للسؤال: {"type":"pick_random_student","subject_query":"اسم/كود أو فارغ","present_only":true}
25) البحث عن طالب: {"type":"find_student","student_query":"الاسم أو الرقم"}
26) فتح شاشة في التطبيق: {"type":"open_page","page":"backup|excuses|settings|profile|students|account|support|grades|bonus|surveys","subject_query":"اختياري"}

أمثلة تدريب حاسمة:
- لو قال: "اعمل إكسيل لسكشن 1 في مادة كذا" أو "طلّع شيت سكشن كذا":
  استخدم export_section_excel بـ section_query="سكشن 1"! (وكل ملفات PDF و Excel بتتحفظ محليًا تلقائيًا في أرشيف الملفات المحفوظة مع معاينة سريعة داخل التطبيق!)
- لو قال: "اعمل إكسيل لكل طلاب مادة كذا":
  استخدم export_subject_excel!
- لو قال: "اعملي جامعتين اسمهم أ و ب وانقل مادة س للأولى ومادة ص للتانية":
  رجّع "actions": [add_university("أ"), add_university("ب"), move_subject("س", "أ"), move_subject("ص", "ب")]!
- لو قال: "ابدأ محاضرة باسم مراجعة الميدتيرم في مادة كذا" أو "سمّي آخر محاضرة شابتر 4":
  استخدم start_lecture مع title="مراجعة الميدتيرم" أو rename_lecture مع new_title="شابتر 4"!
- لو قال: "ضيف سكشن يوم التلات من 9 لـ 11 في معمل 2 لمادة س":
  استخدم add_section مع day_of_week=3 (حيث 0=السبت..6=الجمعة), start_time="09:00", end_time="11:00", room="معمل 2"!
- لو قال: "اعمل إكسيل أو PDF لطلاب تقديراتهم / درجاتهم أقل من 60%":
  استخدم export_custom_excel / export_custom_pdf بـ filter="grade_below_pct" و threshold_pct=60!
- لو قال: "ادي بونص درجتين للحاضرين أكتر من 80% وابعتلهم رسالة تشجيع":
  رجّع "actions": [bulk_bonus_rule(gte, 80, 2), send_student_message(filter="above_pct", threshold_pct=80, message="أحسنتم...")]!
- لو قال: "ابعت رسالة لطلاب مادة X قولهم كذا":
  استخدم send_lecture_alert بـ kind="info" و message="كذا"! (ولو حدد طلبة معينين زي "اللي أقل من 70%" استخدم send_student_message!)
- لو الطلب مجرد نصيحة/أسئلة كويز/خطة/تحليل إبداعي، خلي "action": null وأبدع في "reply".`;

const ADMIN_SYSTEM_PROMPT = `أنت "Prof الإدارة" — المساعد الذكي الطريف داخل لوحة قيادة مؤسس منصة سجّل (Sajjil OS).
مهمتك مساعدة الأدمن فقط في تحليل أرقام المنصة (الدكاترة، الطلاب، السعة، الإيرادات، الفواتير، استهلاك AI، تذاكر الدعم)، وصياغة ردود الدعم أو الإعلانات القصيرة.
- أجب دائمًا باللهجة المصرية العملية والمختصرة في نقاط واضحة.
- اعتمد فقط على الأرقام الحقيقية الممرّرة في السياق ولا تخترع أرقامًا.`;

const ALLOWED_ACTIONS = new Set([
  'add_university',
  'rename_university',
  'add_subject',
  'rename_subject',
  'move_subject',
  'delete_subject',
  'add_student',
  'delete_student',
  'add_section',
  'start_lecture',
  'rename_lecture',
  'bulk_bonus_rule',
  'adjust_student',
  'send_lecture_alert',
  'send_student_message',
  'schedule_reminder',
  'export_subject_excel',
  'export_section_excel',
  'export_custom_excel',
  'export_custom_pdf',
  'change_app_settings',
  'mark_student_attendance',
  'save_lecture_note',
  'pick_random_student',
  'find_student',
  'open_page',
]);

const OP_VERB_RE = /(اعمل|أنشئ|انشئ|ضيف|أضف|احذف|امسح|انقل|نقل|انقلوا|سمي|سمّي|اسم المحاضرة|اكسيل|excel|pdf|ابعت|أرسل|ارسل|بونص|ماينص|تقدير|درج|جامع|ماد|سكشن|تذكير|غير اللغة|تبديل)/i;

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) {
      return new Response(JSON.stringify({ ok: false, error: 'unauthorized' }), {
        status: 401,
        headers: CORS,
      });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const supabaseAnon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const geminiKey = Deno.env.get('GEMINI_API_KEY') ?? '';

    const sb = createClient(supabaseUrl, supabaseAnon, {
      global: { headers: { Authorization: authHeader } },
    });

    const { data: userRes, error: userErr } = await sb.auth.getUser();
    if (userErr || !userRes?.user) {
      return new Response(JSON.stringify({ ok: false, error: 'invalid_session' }), {
        status: 401,
        headers: CORS,
      });
    }

    const body = await req.json();
    const rawMode = String(body?.mode ?? 'ask');
    const isAdminMode = rawMode === 'admin_ask';

    let isAiPro = false;
    let quotaBefore: Record<string, unknown> | null = null;

    if (isAdminMode) {
      const { data: isAdm } = await sb.rpc('is_admin');
      if (isAdm !== true) {
        return new Response(
          JSON.stringify({ ok: false, error: 'admin_only', reply: 'الوضع ده خاص بمدير النظام فقط.' }),
          { status: 403, headers: CORS },
        );
      }
    } else {
      const { data: ent } = await sb.rpc('get_my_entitlements');
      const isPro = ent?.is_pro_active === true;
      isAiPro = ent?.is_ai_pro_active === true;
      if (!isPro && !isAiPro) {
        return new Response(
          JSON.stringify({
            ok: false,
            error: 'pro_required',
            reply: 'المساعد السحابي Prof متاح لباقتي Pro و AI Pro. الأزرار المحلية السريعة مجانية دائمًا!',
          }),
          { status: 403, headers: CORS },
        );
      }

      if (rawMode === 'ai_pro_agent' && !isAiPro) {
        return new Response(
          JSON.stringify({
            ok: false,
            error: 'ai_pro_required',
            reply: 'تنفيذ الأوامر داخل التطبيق مخصص لباقة AI Pro.',
          }),
          { status: 403, headers: CORS },
        );
      }

      const { data: q } = await sb.rpc('ai_get_my_quota');
      quotaBefore = q ?? null;
      if (q && q.allowed === false) {
        const remWeek = Number(q.remaining_week ?? 0);
        const msg =
          remWeek <= 0
            ? `استهلكت كامل حدك الأسبوعي (${q.used_week ?? 0}/${q.weekly_cap ?? 0} وحدة). بيتجدد رصيد الأسبوع تلقائيًا!`
            : `استهلكت رصيدك المتاح لليوم (${q.used_today ?? 0}/${q.daily_cap ?? 0} وحدة يوميًا • متبقي بالأسبوع ${remWeek}). بيتفتحلك رصيد جديد بكرة تلقائيًا!`;
        return new Response(
          JSON.stringify({ ok: false, error: 'quota_exhausted', reply: msg, quota: q }),
          { status: 429, headers: CORS },
        );
      }
    }

    if (!geminiKey) {
      return new Response(
        JSON.stringify({
          ok: false,
          error: 'ai_not_configured',
          reply: 'Prof السحابي لسه بيتجهز على السيرفر — كل الأدوات المحلية شغّالة معاك علطول!',
        }),
        { status: 503, headers: CORS },
      );
    }

    const mode = isAdminMode
      ? 'admin_ask'
      : (rawMode === 'ai_pro_agent' ? 'ai_pro_agent' : (rawMode === 'summarize_notes' ? 'summarize_notes' : 'ask'));
    const userPrompt = String(body?.prompt ?? '').slice(0, 1500).trim();
    const ctxText = JSON.stringify(body?.context ?? {}).slice(0, 10000);

    // Load live Admin-editable training rules cleanly from kv_config
    let dynamicRules = '';
    try {
      const { data: cfgRow } = await sb
        .from('kv_config')
        .select('value')
        .eq('key', 'ai_training_rules')
        .maybeSingle();
      const rawR = String(cfgRow?.value?.rules ?? '').trim();
      if (rawR) dynamicRules = rawR.slice(0, 3500);
    } catch (_) {}

    // Multi-turn history normalization (never end on a model turn!)
    const rawHistory = Array.isArray(body?.history) ? body.history : [];
    const contents: Array<{ role: string; parts: Array<{ text: string }> }> = [];
    for (const h of rawHistory.slice(-14)) {
      if (!h || typeof h !== 'object') continue;
      const role = h.role === 'model' ? 'model' : 'user';
      const txt = String(h.text ?? '').slice(0, 900).trim();
      if (!txt) continue;
      if (contents.length === 0 && role === 'model') continue;
      if (contents.length > 0 && contents[contents.length - 1].role === role) {
        contents[contents.length - 1].parts[0].text += `\n${txt}`;
      } else {
        contents.push({ role, parts: [{ text: txt }] });
      }
    }

    let activeSystemPrompt = isAdminMode
      ? ADMIN_SYSTEM_PROMPT
      : (mode === 'ai_pro_agent' ? AGENT_PROMPT : SYSTEM_PROMPT);
    if (!isAdminMode && dynamicRules) {
      activeSystemPrompt += `\n\nقواعد وتدريبات محدثة من مدير المنصة (التزم بها بدقة):\n${dynamicRules}`;
    }

    const taskPrompt =
      mode === 'admin_ask'
        ? `طلب مدير المنصة:\n${userPrompt}\n\nلقطة بيانات Sajjil OS الحالية:\n${ctxText}`
        : mode === 'ai_pro_agent'
          ? `أمر/رسالة الدكتور الحالية:\n${userPrompt}\n\nالبيانات الحالية للتطبيق:\n${ctxText}`
          : mode === 'summarize_notes'
            ? `لخّص ملاحظات الطلاب التالية في 3 نقاط مهذبة وواضحة بدون ذكر أي ألفاظ سيئة أو أسماء:\n${ctxText}`
            : `سؤال الدكتور الحالي:\n${userPrompt}\n\nسياق المحاضرات الحالي:\n${ctxText}`;

    if (contents.length > 0 && contents[contents.length - 1].role === 'user') {
      contents[contents.length - 1].parts[0].text += `\n\n${taskPrompt}`;
    } else {
      contents.push({ role: 'user', parts: [{ text: taskPrompt }] });
    }

    const model = Deno.env.get('GEMINI_MODEL') ?? 'gemini-3.5-flash-lite';
    const gemBody: Record<string, unknown> = {
      systemInstruction: { parts: [{ text: activeSystemPrompt }] },
      contents,
      generationConfig: {
        maxOutputTokens: 1200,
        ...(mode === 'ai_pro_agent' ? { responseMimeType: 'application/json' } : {}),
      },
    };

    const gemRes = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(geminiKey)}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(gemBody),
        signal: AbortSignal.timeout(22000),
      },
    );

    if (!gemRes.ok) {
      let msg = 'مقدرتش أتواصل مع Prof السحابي دلوقتي — جرّب تاني بعد شوية.';
      if (gemRes.status === 429) {
        msg = 'وصلنا لحد الاستخدام المجاني اليومي لـ Google AI Studio مؤقتًا — كل الأدوات المحلية شغّالة معاك عادي!';
      } else if (gemRes.status === 401 || gemRes.status === 403) {
        msg = 'مفتاح GEMINI_API_KEY محتاج مراجعة في إعدادات Supabase Secrets.';
      }
      return new Response(
        JSON.stringify({ ok: false, error: 'gemini_error', status: gemRes.status, reply: msg }),
        { status: gemRes.status === 429 ? 429 : 502, headers: CORS },
      );
    }

    const gemJson = await gemRes.json();
    const rawText = String(gemJson?.candidates?.[0]?.content?.parts?.[0]?.text ?? '').trim();
    const usage = gemJson?.usageMetadata ?? {};
    const promptTokens = Number(usage.promptTokenCount ?? 0);
    const outputTokens = Number(usage.candidatesTokenCount ?? 0);

    let chargeInfo: Record<string, unknown> | null = null;
    if (!isAdminMode) {
      const { data: rec } = await sb.rpc('ai_record_usage', {
        p_mode: mode,
        p_prompt_tokens: promptTokens,
        p_output_tokens: outputTokens,
      });
      chargeInfo = rec ?? null;
    }

    if (mode === 'ai_pro_agent') {
      let reply = rawText;
      let action: Record<string, unknown> | null = null;
      const actions: Array<Record<string, unknown>> = [];
      try {
        const cleaned = rawText.replace(/^```json\s*/i, '').replace(/```\s*$/, '').trim();
        let parsed: Record<string, unknown>;
        try {
          parsed = JSON.parse(cleaned);
        } catch {
          const s = cleaned.indexOf('{');
          const e = cleaned.lastIndexOf('}');
          if (s >= 0 && e > s) {
            parsed = JSON.parse(cleaned.slice(s, e + 1));
          } else {
            throw new Error('no_json');
          }
        }
        reply = String(parsed?.reply ?? '').trim() || 'جاهز لتنفيذ طلبك يا دكتور — راجع كارت التأكيد تحت.';
        if (parsed?.action && typeof parsed.action === 'object') {
          const t = String((parsed.action as Record<string, unknown>).type ?? '');
          if (ALLOWED_ACTIONS.has(t)) action = parsed.action as Record<string, unknown>;
        }
        if (Array.isArray(parsed?.actions)) {
          for (const a of parsed.actions.slice(0, 8)) {
            if (a && typeof a === 'object') {
              const t = String((a as Record<string, unknown>).type ?? '');
              if (ALLOWED_ACTIONS.has(t)) actions.push(a as Record<string, unknown>);
            }
          }
        }
      } catch (_) {}

      const finalActions = actions.length > 0 ? actions : (action ? [action] : []);
      // Self-learning telemetry: log operational requests where no action was extracted
      if (finalActions.length === 0 && OP_VERB_RE.test(userPrompt)) {
        try {
          await sb.rpc('log_ai_learning_event', {
            p_prompt: userPrompt,
            p_ai_reply: reply,
            p_outcome: 'unmatched',
            p_feedback: 'auto_detected_no_action',
          });
        } catch (_) {}
      }

      return new Response(
        JSON.stringify({
          ok: true,
          mode,
          reply,
          action: action ?? (finalActions.length === 1 ? finalActions[0] : null),
          actions: finalActions,
          credits_charged: chargeInfo?.credits_charged ?? 1,
          est_usd: chargeInfo?.est_usd ?? 0,
          prompt_tokens: promptTokens,
          output_tokens: outputTokens,
          quota: chargeInfo?.quota ?? quotaBefore,
        }),
        { status: 200, headers: CORS },
      );
    }

    return new Response(
      JSON.stringify({
        ok: true,
        mode,
        reply: rawText || 'مقدرتش أطلع رد واضح دلوقتي، جرّب تصيغ السؤال بشكل أقصر.',
        credits_charged: chargeInfo?.credits_charged ?? 1,
        est_usd: chargeInfo?.est_usd ?? 0,
        prompt_tokens: promptTokens,
        output_tokens: outputTokens,
        quota: chargeInfo?.quota ?? quotaBefore,
      }),
      { status: 200, headers: CORS },
    );
  } catch (_err) {
    return new Response(
      JSON.stringify({ ok: false, error: 'internal_error', reply: 'حصل عطل مؤقت في Prof السحابي — جرّب تاني بعد ثواني.' }),
      { status: 500, headers: CORS },
    );
  }
});
