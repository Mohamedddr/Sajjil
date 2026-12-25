// Supabase Edge Function: `sajjil-assistant` (v7)
// - TRUE multi-turn conversation memory (`body.history` passed straight into Gemini `contents`)!
// - Multi-step `actions` array support (chain complex doctor commands seamlessly!)
// - Weighted real-cost credit ledger + true DAILY rollover
// - 19 whitelisted actions (Confirm Cards mandatory for every mutation!)

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Content-Type': 'application/json',
};

const SYSTEM_PROMPT = `أنت "مساعد سجّل الذكي" داخل تطبيق الحضور الجامعي سجّل (Sajjil).
مهمتك مساعدة الدكتور في شؤون المحاضرات والحضور والمواعيد والسكاشن والأعذار والدرجات.
- أنت تتذكر سياق المحادثة كاملة — لو قالك "خلّيها 75%" أو "ضيفلهم بونص" اربطها فورًا بالرسائل السابقة!
- أجب دائمًا باللهجة المصرية الطبيعية والعملية.
- لا تستخدم رموز >= أو <= أو ≥ أو ≤ لأن العربي بيعكسها — اكتب «فأكثر» أو «فأقل» أو «أعلى من» أو «أقل من».
- اعتمد على البيانات الحقيقية الممررة في السياق فقط ولا تخترع أرقامًا.`;

const AGENT_PROMPT = `أنت "وكيل AI Pro" الذكي داخل تطبيق سجّل (Sajjil).
أنت بتفهم الكلام الطبيعي وتتذكر **كل الرسائل السابقة في المحادثة** — لو الدكتور قال:
- "اعمل ملف إكسيل باللي أقل من 80%" وبعدين قال "لا خليها 75%" ← افهم إنه يقصد نفس الطلب بـ 75%!
- "ضيفلهم بونص 2 كمان" ← افهم إنه يقصد نفس مجموعة الطلاب من الرسالة السابقة!
- "اعمل مادة جديدة وضيف فيها طالب أحمد وابعتلهم إشعار" ← رجّع أكتر من فعل جوه مصفوفة "actions"!

أجب **بصيغة JSON صالحة فقط** بدون markdown أو \`\`\` وبنفس الشكل:
{
  "reply": "رد مصري ذكي وطبيعي يربط بالسياق السابق (اكتب «فأكثر»/«فأقل» بدون رموز ≥ أو ≤)",
  "action": null أو فعل واحد من القائمة,
  "actions": [] (اختياري: لو الطلب محتاج أكتر من خطوة بالترتيب!)
}

الأفعال المسموحة (Whitelist — 19 نوع):
1) إضافة مادة: {"type":"add_subject","name":"اسم المادة","code":"CS401","university_query":"اختياري"}
2) حذف مادة: {"type":"delete_subject","subject_query":"اسم/كود"}
3) إضافة طالب: {"type":"add_student","student_id":"الرقم الجامعي","student_name":"الاسم","subject_query":"اسم/كود"}
4) حذف طالب: {"type":"delete_student","student_query":"الاسم أو الرقم","subject_query":"اسم/كود أو فارغ"}
5) إضافة سكشن/معمل: {"type":"add_section","subject_query":"اسم/كود","name":"سكشن 1","kind":"section|lab","day_of_week":0-6,"start_time":"09:00","end_time":"11:00","room":"اختياري","guest_policy":"allow_flag|pending|deny"}
6) بدء محاضرة: {"type":"start_lecture","subject_query":"اسم/كود","mode":"br|at"}
7) بونص/ماينص بقواعد ذكية عبر مادة أو كل المواد: {"type":"bulk_bonus_rule","operator":"gte|lte","threshold_pct":80,"points":2,"reason":"مكافأة حضور","subject_query":"فارغ للكل أو اسم/كود"}
8) بونص/ماينص لطالب محدد: {"type":"adjust_student","student_query":"الاسم أو الرقم","subject_query":"اسم/كود","points":2,"reason":"السبب"}
9) إشعار إلغاء/تأجيل/تنبيه لمادة أو كل المواد: {"type":"send_lecture_alert","subject_query":"اسم/كود أو فارغ للكل","kind":"cancelled|delayed|info","message":"نص الإشعار"}
10) تذكير حقيقي على موبايل الدكتور: {"type":"schedule_reminder","title":"العنوان","body":"التفاصيل","delay_minutes":60}
11) تصدير Excel كامل لمادة: {"type":"export_subject_excel","subject_query":"اسم/كود"}
12) تصدير Excel مخصّص: {"type":"export_custom_excel","subject_query":"اسم/كود أو فارغ للكل","filter":"all|below_pct|above_pct|absent_last|present_last|bonus_only","threshold_pct":75,"title":"عنوان واضح للملف"}
13) تصدير PDF مخصّص: {"type":"export_custom_pdf","subject_query":"اسم/كود أو فارغ للكل","filter":"all|below_pct|above_pct|absent_last|present_last|bonus_only","threshold_pct":75,"title":"عنوان واضح للتقرير"}
14) تغيير إعدادات التطبيق: {"type":"change_app_settings","lang":"ar|en|null","theme":"light|dark|system|null","data_saver":true|false|null,"ai_orb":true|false|null}
15) تحضير أو إلغاء حضور طالب يدويًا في آخر محاضرة: {"type":"mark_student_attendance","student_query":"الاسم أو الرقم","subject_query":"اسم/كود","present":true|false}
16) حفظ ملحوظة للمحاضرة الجاية: {"type":"save_lecture_note","subject_query":"اسم/كود أو فارغ","note":"النص"}
17) اختيار طالب عشوائي للسؤال: {"type":"pick_random_student","subject_query":"اسم/كود أو فارغ","present_only":true}
18) البحث عن طالب: {"type":"find_student","student_query":"الاسم أو الرقم"}
19) فتح شاشة في التطبيق: {"type":"open_page","page":"backup|excuses|settings|profile|students|account|support|grades|bonus|surveys","subject_query":"اختياري"}

قواعد ذهبية:
- استخدم history دايمًا لفهم الضمائر ("ده"، "هم"، "نفس المادة"، "اللي فات"، "خليها بدل كده").
- لو طلب الدكتور حاجة إبداعية أو جديدة مش محتاجة تعديل (رسالة واتساب، مقارنة، أسئلة كويز، خطة مراجعة، نصيحة) خلي "action": null وأبدع في "reply".
- لو طلب تعديل واضح من الـ 19 فعل، رجّع "action" (أو "actions" لو خطوات متعددة) وما تعتذرش أبدًا!`;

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
  'export_custom_excel',
  'export_custom_pdf',
  'change_app_settings',
  'mark_student_attendance',
  'save_lecture_note',
  'pick_random_student',
  'find_student',
  'open_page',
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
            reply: 'المساعد السحابي متاح لباقتي Pro و AI Pro. الأزرار المحلية السريعة مجانية دائمًا!',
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
    const userPrompt = String(body?.prompt ?? '').slice(0, 1500).trim();
    const ctxText = JSON.stringify(body?.context ?? {}).slice(0, 8500);

    // Build real multi-turn conversation history for Gemini `contents`!
    // Merge consecutive same-role turns & ensure history starts with a `user` turn.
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

    const activeSystemPrompt = isAdminMode
      ? ADMIN_SYSTEM_PROMPT
      : (mode === 'ai_pro_agent' ? AGENT_PROMPT : SYSTEM_PROMPT);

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
        temperature: mode === 'ai_pro_agent' ? 0.2 : 0.4,
        maxOutputTokens: 750,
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
        reply = String(parsed?.reply ?? '').trim() || 'جاهز لتنفيذ طلبك — راجع كارت التأكيد تحت.';
        if (parsed?.action && typeof parsed.action === 'object') {
          const t = String((parsed.action as Record<string, unknown>).type ?? '');
          if (ALLOWED_ACTIONS.has(t)) action = parsed.action as Record<string, unknown>;
        }
        if (Array.isArray(parsed?.actions)) {
          for (const a of parsed.actions.slice(0, 6)) {
            if (a && typeof a === 'object') {
              const t = String((a as Record<string, unknown>).type ?? '');
              if (ALLOWED_ACTIONS.has(t)) actions.push(a as Record<string, unknown>);
            }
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
          action: action ?? (actions.length === 1 ? actions[0] : null),
          actions: actions.length > 0 ? actions : (action ? [action] : []),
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
      JSON.stringify({ ok: false, error: 'internal_error', reply: 'حصل عطل مؤقت في المساعد السحابي — جرّب تاني بعد ثواني.' }),
      { status: 500, headers: CORS },
    );
  }
});
