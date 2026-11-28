// Sends the emails waiting in public.email_outbox.
// It only ever sends rows that database triggers already queued, so calling it
// cannot make it send anything new. Safe to call from the browser.
// Needs two secrets for real sending: RESEND_API_KEY and MAIL_FROM (for example
// "Catling Advocacy <portal@your-domain.org>"). Without them, rows stay queued.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "apikey, authorization, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  const url = Deno.env.get("SUPABASE_URL")!;
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const resend = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("MAIL_FROM");
  const db = (path: string, init: RequestInit = {}) =>
    fetch(`${url}/rest/v1/${path}`, {
      ...init,
      headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json", ...(init.headers || {}) },
    });

  const q = await db("email_outbox?select=id,to_email,subject,body&status=eq.queued&order=created_at.asc&limit=50");
  const rows: { id: string; to_email: string; subject: string; body: string }[] = q.ok ? await q.json() : [];
  if (!resend || !from) return json({ sent: 0, queued: rows.length, note: "Email service not connected yet. Messages stay queued." });

  let sent = 0, failed = 0;
  for (const m of rows) {
    await new Promise((r) => setTimeout(r, 550)); // stay under Resend's 2 emails a second
    try {
      const r = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: { Authorization: `Bearer ${resend}`, "Content-Type": "application/json" },
        body: JSON.stringify({ from, to: [m.to_email], subject: m.subject, text: m.body }),
      });
      if (r.ok) {
        sent++;
        await db(`email_outbox?id=eq.${m.id}`, { method: "PATCH", body: JSON.stringify({ status: "sent", sent_at: new Date().toISOString(), error: null }) });
      } else {
        failed++;
        const t = (await r.text()).slice(0, 300);
        await db(`email_outbox?id=eq.${m.id}`, { method: "PATCH", body: JSON.stringify({ status: "failed", error: t }) });
      }
    } catch (e) {
      failed++;
      await db(`email_outbox?id=eq.${m.id}`, { method: "PATCH", body: JSON.stringify({ status: "failed", error: String(e).slice(0, 300) }) });
    }
  }
  return json({ sent, failed });
});
