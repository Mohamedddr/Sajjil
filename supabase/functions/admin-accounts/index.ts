// Supabase Edge Function: `admin-accounts`
// Secure Admin Account Provisioning & Temporary Password Reset (like university portals / Ibn El-Haitham)
// - Strictly requires `is_admin()` === true (returns 403 for everyone else!)
// - NEVER stores plaintext passwords in the database — uses Supabase Auth Admin API safely on the server!

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Content-Type': 'application/json',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: CORS });
  }

  try {
    const authHeader = req.headers.get('Authorization') ?? '';
    if (!authHeader.startsWith('Bearer ')) {
      return new Response(JSON.stringify({ ok: false, error: 'unauthorized' }), { status: 401, headers: CORS });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const supabaseAnon = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const serviceRole = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

    if (!serviceRole) {
      return new Response(JSON.stringify({ ok: false, error: 'missing_service_role' }), { status: 500, headers: CORS });
    }

    const userClient = createClient(supabaseUrl, supabaseAnon, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userRes, error: userErr } = await userClient.auth.getUser();
    if (userErr || !userRes?.user) {
      return new Response(JSON.stringify({ ok: false, error: 'invalid_session' }), { status: 401, headers: CORS });
    }
    const { data: isAdm } = await userClient.rpc('is_admin');
    if (isAdm !== true) {
      return new Response(JSON.stringify({ ok: false, error: 'admin_only' }), { status: 403, headers: CORS });
    }

    const adminClient = createClient(supabaseUrl, serviceRole, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const body = await req.json();
    const action = String(body?.action ?? '');

    if (action === 'create') {
      const email = String(body?.email ?? '').trim().toLowerCase();
      const password = String(body?.password ?? '');
      const fullName = String(body?.full_name ?? '').trim();
      const role = ['doctor', 'assistant', 'student'].includes(body?.role) ? body.role : 'doctor';
      const plan = ['free', 'pro', 'ai_pro', 'institution'].includes(body?.plan) ? body.plan : 'free';
      const freeUntil = body?.free_until ? String(body.free_until).trim() : null;

      if (!email.includes('@') || password.length < 6) {
        return new Response(
          JSON.stringify({ ok: false, error: 'invalid_input', message: 'اكتب بريد إلكتروني صحيح وكلمة مرور 6 أحرف على الأقل.' }),
          { status: 400, headers: CORS },
        );
      }

      const { data: created, error: cErr } = await adminClient.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
        user_metadata: { full_name: fullName, role },
      });
      if (cErr || !created?.user) {
        return new Response(
          JSON.stringify({ ok: false, error: 'create_failed', message: cErr?.message ?? 'تعذّر إنشاء الحساب' }),
          { status: 400, headers: CORS },
        );
      }

      await adminClient.from('profiles').update({
        full_name: fullName,
        role,
        plan,
        free_until: freeUntil || null,
        status: 'active',
        locked: false,
      }).eq('id', created.user.id);

      try {
        await adminClient.from('audit_logs').insert({
          actor_id: userRes.user.id,
          action: 'admin_create_user',
          target: email,
          details: { role, plan },
        });
      } catch (_) {}

      return new Response(
        JSON.stringify({ ok: true, id: created.user.id, email, role, plan }),
        { status: 200, headers: CORS },
      );
    }

    if (action === 'reset_password') {
      const userId = String(body?.user_id ?? '').trim();
      const newPassword = String(body?.password ?? '');
      if (!userId || newPassword.length < 6) {
        return new Response(
          JSON.stringify({ ok: false, error: 'invalid_input', message: 'كلمة المرور الجديدة لازم تكون 6 أحرف على الأقل.' }),
          { status: 400, headers: CORS },
        );
      }
      const { data: updated, error: uErr } = await adminClient.auth.admin.updateUserById(userId, {
        password: newPassword,
      });
      if (uErr || !updated?.user) {
        return new Response(
          JSON.stringify({ ok: false, error: 'reset_failed', message: uErr?.message ?? 'تعذّر تغيير كلمة المرور' }),
          { status: 400, headers: CORS },
        );
      }

      try {
        await adminClient.from('audit_logs').insert({
          actor_id: userRes.user.id,
          action: 'admin_reset_password',
          target: updated.user.email ?? userId,
          details: { user_id: userId },
        });
      } catch (_) {}

      return new Response(
        JSON.stringify({ ok: true, id: updated.user.id, email: updated.user.email }),
        { status: 200, headers: CORS },
      );
    }

    return new Response(JSON.stringify({ ok: false, error: 'unknown_action' }), { status: 400, headers: CORS });
  } catch (_err) {
    return new Response(JSON.stringify({ ok: false, error: 'internal_error', message: 'حدث خطأ داخلي في الخادم.' }), { status: 500, headers: CORS });
  }
});
