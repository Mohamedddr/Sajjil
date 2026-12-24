// Supabase Edge Function scaffold: `sajjil-assistant`
// Deploy later with:
//   supabase secrets set GEMINI_API_KEY="YOUR_KEY"
//   supabase functions deploy sajjil-assistant
//
// Security notes:
// - NEVER put GEMINI_API_KEY inside the Flutter APK!
// - Requires a valid signed-in Supabase user JWT.
// - Scoped strictly to university attendance, scheduling, and clean summarization of lecture notes.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Content-Type': 'application/json',
};

const SYSTEM_PROMPT = `أنت "مساعد سجّل الذكي" داخل تطبيق الحضور الجامعي سجّل (Sajjil).
مهمتك محصورة تمامًا في مساعدة الدكتور في شؤون المحاضرات والحضور والمواعيد والأعذار والدرجات.
- أجب دائمًا باللهجة المصرية المهذبة والمختصرة والواضحة.
- ممنوع كتابة أبحاث جامعية أو حل امتحانات أو مواضيع خارج إدارة المحاضرة.
- عند تلخيص ملاحظات الطلبة: لا تعرض أي شتيمة أو لفظ غير لائق أو اسم طالب نهائيًا — لخّص الأفكار الإيجابية والملاحظات المفيدة فقط في نقاط واضحة ومؤدبة.
- لو البيانات الممرّرة لا تكفي للإجابة، قل بصراحة إن المعلومة مش متوفرة واقترح الخطوة المناسبة داخل التطبيق.`;

const ADMIN_SYSTEM_PROMPT = `أنت "مساعد إدارة سجّل OS" الذكي داخل لوحة قيادة مؤسس منصة سجّل (Sajjil).
مهمتك مساعدة الأدمن فقط في تحليل أرقام المنصة (الدكاترة، الطلاب، السعة، الإيرادات، الأعذار، تذاكر الدعم، Founding 50)، وصياغة ردود الدعم أو نصوص الإعلانات القصيرة أو قرارات التشغيل.
- أجب دائمًا باللهجة المصرية العملية والمختصرة في نقاط واضحة.
- اعتمد فقط على الأرقام الحقيقية الممرّرة في السياق ولا تخترع أرقامًا من عندك.
- عند صياغة إعلان للطالب: خليه خفيف وغير مزعج ومناسب لفيديو ≤ 10 ثواني أو بانر قصير.`;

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

    if (isAdminMode) {
      const { data: isAdm } = await sb.rpc('is_admin');
      if (isAdm !== true) {
        return new Response(
          JSON.stringify({ ok: false, error: 'admin_only', reply: 'الوضع ده خاص بمدير النظام فقط.' }),
          { status: 403, headers: CORS },
        );
      }
    } else {
      // Check Pro entitlement / Founding 50 status for doctors
      const { data: ent } = await sb.rpc('get_my_entitlements');
      const isPro = ent?.is_pro_active === true;
      const role = ent?.role ?? 'student';
      if (!isPro && role !== 'doctor' && role !== 'assistant') {
        return new Response(
          JSON.stringify({
            ok: false,
            error: 'pro_required',
            reply: 'المساعد الذكي الكامل متاح لدكاترة سجّل Pro (أول 50 دكتور = 6 شهور مجانًا).',
          }),
          { status: 403, headers: CORS },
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

    const mode = isAdminMode ? 'admin_ask' : (rawMode === 'summarize_notes' ? 'summarize_notes' : 'ask');
    const userPrompt = String(body?.prompt ?? '').slice(0, 1200).trim();
    const ctxText = JSON.stringify(body?.context ?? {}).slice(0, 6000);

    const activeSystemPrompt = isAdminMode ? ADMIN_SYSTEM_PROMPT : SYSTEM_PROMPT;
    const taskPrompt =
      mode === 'admin_ask'
        ? `طلب مدير المنصة:\n${userPrompt}\n\nلقطة بيانات Sajjil OS الحالية:\n${ctxText}`
        : mode === 'summarize_notes'
          ? `لخّص ملاحظات الطلاب التالية عن المحاضرة في 3 نقاط مهذبة وواضحة بدون ذكر أي ألفاظ سيئة أو سباب أو أسماء:\n${ctxText}`
          : `سؤال الدكتور:\n${userPrompt}\n\nسياق المحاضرات الحالي (بيانات حقيقية من التطبيق):\n${ctxText}`;

    const model = Deno.env.get('GEMINI_MODEL') ?? 'gemini-3.5-flash-lite';
    const gemRes = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:generateContent?key=${encodeURIComponent(geminiKey)}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: activeSystemPrompt }] },
          contents: [{ role: 'user', parts: [{ text: taskPrompt }] }],
          generationConfig: {
            temperature: 0.35,
            maxOutputTokens: isAdminMode ? 650 : 450,
          },
        }),
      },
    );

    if (!gemRes.ok) {
      let msg = 'مقدرتش أتواصل مع المساعد السحابي دلوقتي — جرّب تاني بعد شوية.';
      if (gemRes.status === 429) {
        msg = 'وصلنا لحد الاستخدام المجاني اليومي لـ Gemini مؤقتًا — كل الأدوات المحلية السريعة شغّالة معاك عادي!';
      } else if (gemRes.status === 401 || gemRes.status === 403) {
        msg = 'مفتاح GEMINI_API_KEY محتاج مراجعة في إعدادات Supabase Secrets.';
      }
      return new Response(
        JSON.stringify({ ok: false, error: 'gemini_error', status: gemRes.status, reply: msg }),
        { status: gemRes.status === 429 ? 429 : 502, headers: CORS },
      );
    }

    const gemJson = await gemRes.json();
    const reply =
      gemJson?.candidates?.[0]?.content?.parts?.[0]?.text?.trim() ??
      'مقدرتش أطلع رد واضح دلوقتي، جرّب تصيغ السؤال بشكل أقصر.';

    return new Response(
      JSON.stringify({ ok: true, mode, reply }),
      { status: 200, headers: CORS },
    );
  } catch (err) {
    return new Response(
      JSON.stringify({ ok: false, error: String(err) }),
      { status: 500, headers: CORS },
    );
  }
});
