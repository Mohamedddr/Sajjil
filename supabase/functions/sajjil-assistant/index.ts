// Supabase Edge Function: `sajjil-assistant` (v5)
// - Weighted real-cost credit ledger (`ai_get_my_quota` + `ai_record_usage`)
// - True DAILY rollover (any unused day rolls forward automatically!)
// - Expanded `ai_pro_agent` with 12 whitelisted real actions (Confirm Cards mandatory!)
// - Rich multi-subject doctor analytics + custom phone reminders (`schedule_reminder`)
// - Admin executive AI (`admin_ask`) protected by `is_admin()`.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Content-Type': 'application/json',
};

const SYSTEM_PROMPT = `أنت "مساعد سجّل الذكي" داخل تطبيق الحضور الجامعي سجّل (Sajjil).
مهمتك مساعدة الدكتور في شؤون المحاضرات والحضور والمواعيد والسكاشن والأعذار والدرجات.
- أجب دائمًا باللهجة المصرية المهذبة والمختصرة والعملية.
- اعتمد على الأرقام الحقيقية الممررة في السياق فقط ولا تخترع بيانات.
- عند تلخيص ملاحظات الطلبة: لا تعرض أي شتيمة أو لفظ غير لائق أو اسم طالب نهائيًا.`;

const AGENT_PROMPT = `أنت "وكيل AI Pro" الذكي داخل تطبيق سجّل (Sajjil).
تقدر تنفذ أوامر حقيقية ومعقدة للدكتور (أو تجيب عن أسئلته التحليلية عبر كل مواده) عبر كارت تأكيد يظهرله فورًا!
أجب **بصيغة JSON صالحة فقط** بدون markdown أو \`\`\` وبنفس الشكل:
{
  "reply": "رد مصري مختصر وواضح يوضح التحليل أو ما ستجهزه للتأكيد",
  "action": null أو أحد الأفعال الـ 12 المسموحة أدناه
}

الأفعال المسموحة (Whitelist):
1) إضافة مادة جديدة: {"type":"add_subject","name":"اسم المادة","code":"كود مثل CS401","university_query":"اختياري اسم الجامعة"}
2) حذف مادة: {"type":"delete_subject","subject_query":"اسم أو كود المادة مثل OS"}
3) إضافة طالب لمادة: {"type":"add_student","student_id":"الرقم الجامعي","student_name":"الاسم","subject_query":"اسم أو كود المادة"}
4) حذف طالب من مادة: {"type":"delete_student","student_query":"الاسم أو الرقم الجامعي","subject_query":"اسم/كود المادة أو فارغ لكل المواد"}
5) إضافة سكشن/معمل: {"type":"add_section","subject_query":"اسم/كود المادة","name":"سكشن 1","kind":"section|lab","day_of_week":0-6,"start_time":"09:00","end_time":"11:00","room":"اختياري","guest_policy":"allow_flag|pending|deny"}
   (أيام الأسبوع: 0=السبت، 1=الأحد، 2=الاثنين، 3=الثلاثاء، 4=الأربعاء، 5=الخميس، 6=الجمعة)
6) بدء محاضرة جديدة فورًا: {"type":"start_lecture","subject_query":"اسم أو كود المادة","mode":"br|at"}
7) قاعدة بونص/ماينص ذكية عبر مادة أو كل المواد: {"type":"bulk_bonus_rule","operator":"gte|lte","threshold_pct":90,"points":5,"reason":"مكافأة التزام","subject_query":"فارغ لكل المواد أو اسم/كود مادة"}
8) بونص/ماينص لطالب محدد: {"type":"adjust_student","student_query":"الاسم أو الرقم","subject_query":"اسم/كود المادة","points":2,"reason":"مشاركة مميزة"}
9) إرسال إشعار إلغاء/تأجيل/تنبيه لمادة أو لكل المواد: {"type":"send_lecture_alert","subject_query":"اسم/كود المادة أو فارغ لكل المواد","kind":"cancelled|delayed|info","message":"نص الإشعار"}
10) جدولة إشعار تذكير على موبايل الدكتور: {"type":"schedule_reminder","title":"عنوان التذكير","body":"التفاصيل","delay_minutes":60}
11) تصدير تقرير Excel لمادة: {"type":"export_subject_excel","subject_query":"اسم أو كود المادة"}
12) البحث عن طالب: {"type":"find_student","student_query":"الاسم أو الرقم الجامعي"}

قواعد أمان وجودة:
- لو الدكتور طلب أي مهمة قابلة للتنفيذ من القائمة فوق، رجّع "action" كاملة ودقيقة ولا تقل "لا أستطيع".
- لو طلب مقارنة/تحليل/خطة/ملخص، خلي "action": null واكتب تحليل عملي مبني على الأرقام الممررة في السياق.
- ممنوع أي فعل خارج الـ 12.`;

const ADMIN_SYSTEM_PROMPT = `أنت "مساعد إدارة سجّل OS" الذكي داخل لوحة قيادة مؤسس منصة سجّل (Sajjil).
مهمتك مساعدة الأدمن فقط في تحليل أرقام المنصة (الدكاترة، الطلاب، السعة، الإيرادات، الفواتير، الأعذار، تذاكر الدعم)، وصياغة ردود الدعم أو الإعلانات القصيرة.
- أجب دائمًا باللهجة المصرية العملية والمختصرة في نقاط واضحة.
- اعتمد فقط على الأرقام الحقيقية الممرّرة في السياق ولا تخترع أرقامًا.`;

const ALLOWED_ACTIONS = new Set([
  'add_subject',
  'delete_subject',
  'add_student',
  'delete_student',
  'add_section',
  'start_lecture',
  'bulk_bonus_rule',
  'adjust_student',
  'send_lecture_alert',
  'schedule_reminder',
  'export_subject_excel',
  'find_student',
]);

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
            reply: 'المساعد السحابي متاح لباقتي Pro و AI Pro. تقدر تستخدم الأزرار المحلية السريعة مجانًا دائمًا!',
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
        const msg =
          Number(q.remaining_month ?? 0) <= 0
            ? `استهلكت كامل رصيدك الشهري (${q.used_month}/${q.monthly_cap} وحدة). بيتجدد تلقائيًا بداية الشهر الجديد!`
            : `استهلكت الرصيد المتاح حتى اليوم (${q.used_month}/${q.unlocked_so_far} من إجمالي ${q.monthly_cap} وحدة). بينضافلك ${q.daily_rate ?? 34} وحدة جديدة بكرة تلقائيًا!`;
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
          reply: 'المساعد السحابي لسه بيتجهز على السيرفر — كل الأدوات المحلية شغّالة معاك علطول!',
        }),
        { status: 503, headers: CORS },
      );
    }

    const mode = isAdminMode
      ? 'admin_ask'
      : (rawMode === 'ai_pro_agent' ? 'ai_pro_agent' : (rawMode === 'summarize_notes' ? 'summarize_notes' : 'ask'));
    const userPrompt = String(body?.prompt ?? '').slice(0, 1400).trim();
    const ctxText = JSON.stringify(body?.context ?? {}).slice(0, 8000);

    const activeSystemPrompt = isAdminMode
      ? ADMIN_SYSTEM_PROMPT
      : (mode === 'ai_pro_agent' ? AGENT_PROMPT : SYSTEM_PROMPT);

    const taskPrompt =
      mode === 'admin_ask'
        ? `طلب مدير المنصة:\n${userPrompt}\n\nلقطة بيانات Sajjil OS الحالية:\n${ctxText}`
        : mode === 'ai_pro_agent'
          ? `أمر الدكتور:\n${userPrompt}\n\nالبيانات الحالية للتطبيق:\n${ctxText}`
          : mode === 'summarize_notes'
            ? `لخّص ملاحظات الطلاب التالية في 3 نقاط مهذبة وواضحة بدون ذكر أي ألفاظ سيئة أو أسماء:\n${ctxText}`
            : `سؤال الدكتور:\n${userPrompt}\n\nسياق المحاضرات الحالي:\n${ctxText}`;

    const model = Deno.env.get('GEMINI_MODEL') ?? 'gemini-3.5-flash-lite';
    const gemBody: Record<string, unknown> = {
      systemInstruction: { parts: [{ text: activeSystemPrompt }] },
      contents: [{ role: 'user', parts: [{ text: taskPrompt }] }],
      generationConfig: {
        temperature: mode === 'ai_pro_agent' ? 0.15 : 0.35,
        maxOutputTokens: isAdminMode ? 700 : 600,
        ...(mode === 'ai_pro_agent' ? { responseMimeType: 'application/json' } : {}),
      },
    };

    const gemRes = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(geminiKey)}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(gemBody),
      },
    );

    if (!gemRes.ok) {
      let msg = 'مقدرتش أتواصل مع المساعد السحابي دلوقتي — جرّب تاني بعد شوية.';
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
      try {
        const cleaned = rawText.replace(/^```json\s*/i, '').replace(/```\s*$/, '').trim();
        const parsed = JSON.parse(cleaned);
        reply = String(parsed?.reply ?? '').trim() || 'جاهز لتنفيذ طلبك — راجع كارت التأكيد تحت.';
        if (parsed?.action && typeof parsed.action === 'object') {
          const t = String((parsed.action as Record<string, unknown>).type ?? '');
          if (ALLOWED_ACTIONS.has(t)) {
            action = parsed.action as Record<string, unknown>;
          }
        }
      } catch (_) {
        // Fallback plain text
      }
      return new Response(
        JSON.stringify({
          ok: true,
          mode,
          reply,
          action,
          credits_charged: chargeInfo?.credits_charged ?? 1,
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
        quota: chargeInfo?.quota ?? quotaBefore,
      }),
      { status: 200, headers: CORS },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ ok: false, error: String(err) }),
      { status: 500, headers: CORS },
    );
  }
});
