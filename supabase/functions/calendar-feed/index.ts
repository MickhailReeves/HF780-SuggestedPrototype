// Calendar subscription feed (.ics) of the meetings Amy has scheduled.
// Amy adds the link once in Google Calendar, Apple Calendar or Outlook ("add by URL"),
// and her calendar keeps itself up to date. The link holds a secret token (app_settings.calendar_token).
// Anyone with the link can see the feed, so keep it private. The Admin page can make a new one.
// The feed shows each meeting (the parent's name, which child it is about, phone, email, how they will meet and the topic) and each town hall or event Amy posted.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const esc = (s: string) => s.replace(/\\/g, "\\\\").replace(/;/g, "\\;").replace(/,/g, "\\,").replace(/\r?\n/g, "\\n");
const fold = (line: string) => {
  const enc = new TextEncoder(); let out = "", cur = "";
  for (const ch of line) {
    if (enc.encode(cur + ch).length > 73) { out += cur + "\r\n "; cur = ch; } else cur += ch;
  }
  return out + cur;
};
const stamp = (d: Date) => d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");

Deno.serve(async (req: Request) => {
  const u = new URL(req.url);
  const token = u.searchParams.get("t") || "";
  const base = Deno.env.get("SUPABASE_URL")!, key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const db = (p: string) => fetch(`${base}/rest/v1/${p}`, { headers: { apikey: key, Authorization: `Bearer ${key}` } });
  const t = await db("app_settings?select=value&key=eq.calendar_token");
  const real = t.ok ? ((await t.json())[0]?.value ?? "") : "";
  if (!token || !real || token.length !== real.length || token !== real) return new Response("Not found", { status: 404 });
  const since = new Date(Date.now() - 90 * 864e5).toISOString();
  const r = await db(`meeting_requests?select=id,m_name,m_child,m_email,m_phone,m_method,m_type,admin_note,scheduled_start,duration_min&status=eq.scheduled&scheduled_start=gte.${encodeURIComponent(since)}&order=scheduled_start.asc&limit=1000`);
  const rows: any[] = r.ok ? await r.json() : [];
  const L = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Catling Advocacy//Family Portal//EN", "CALSCALE:GREGORIAN", "METHOD:PUBLISH",
    "X-WR-CALNAME:Catling Advocacy meetings", "X-WR-TIMEZONE:America/New_York", "REFRESH-INTERVAL;VALUE=DURATION:PT1H", "X-PUBLISHED-TTL:PT1H"];
  for (const m of rows) {
    const s = new Date(m.scheduled_start), e = new Date(s.getTime() + (m.duration_min || 30) * 60000);
    const desc = [m.m_child ? `Child: ${m.m_child}` : "", `How: ${m.m_method || ""}`, m.m_phone ? `Phone: ${m.m_phone}` : "", m.m_email ? `Email: ${m.m_email}` : "",
      m.m_type ? `Topic: ${m.m_type}` : "", m.admin_note ? `Your note: ${m.admin_note}` : ""].filter(Boolean).join("\n");
    L.push("BEGIN:VEVENT", `UID:${m.id}@catling-portal`, `DTSTAMP:${stamp(new Date())}`, `DTSTART:${stamp(s)}`, `DTEND:${stamp(e)}`,
      `SUMMARY:${esc(`Meeting: ${m.m_name || "family"} (${m.m_method || "to confirm"})`)}`, `DESCRIPTION:${esc(desc)}`,
      `LOCATION:${esc(m.m_method || "")}`, "END:VEVENT");
  }
  const er = await db(`events?select=id,title,kind,starts_at,duration_min,format,location,details&starts_at=gte.${encodeURIComponent(since)}&order=starts_at.asc&limit=1000`);
  const evs: any[] = er.ok ? await er.json() : [];
  for (const v of evs) {
    const s = new Date(v.starts_at), e = new Date(s.getTime() + (v.duration_min || 60) * 60000);
    const desc = [`${v.kind} (${v.format})`, v.location ? `Where: ${v.location}` : "", (v.details || "").slice(0, 600)].filter(Boolean).join("\n");
    L.push("BEGIN:VEVENT", `UID:event-${v.id}@catling-portal`, `DTSTAMP:${stamp(new Date())}`, `DTSTART:${stamp(s)}`, `DTEND:${stamp(e)}`,
      `SUMMARY:${esc(`${v.kind}: ${v.title}`)}`, `DESCRIPTION:${esc(desc)}`, `LOCATION:${esc(v.location || "")}`, "END:VEVENT");
  }
  L.push("END:VCALENDAR");
  return new Response(L.map(fold).join("\r\n") + "\r\n", {
    headers: { "Content-Type": "text/calendar; charset=utf-8", "Cache-Control": "no-store", "Content-Disposition": 'inline; filename="meetings.ics"' },
  });
});
