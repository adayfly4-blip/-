// 피지오모션 예약앱 · 푸시 알림 발송 함수 (Supabase Edge Function 이름: push)
// - public_key : 앱이 알림 구독할 때 쓰는 공개 키를 돌려줌 (처음 부르면 키를 만들어 저장)
// - send       : 방금 만든 알림(notifications/...)을 받는 사람 휴대폰으로 보냄
// - reminders  : 내일 예약이 있는 회원에게 "내일 수업" 알림 (매일 저녁 자동 실행)
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });

let cachedKeys: { public_key: string; private_key: string } | null = null;
async function keys() {
  if (cachedKeys) return cachedKeys;
  let { data } = await sb.from("push_keys").select("public_key, private_key").eq("id", 1).maybeSingle();
  if (!data) {
    const k = webpush.generateVAPIDKeys();
    await sb.from("push_keys").insert({ id: 1, public_key: k.publicKey, private_key: k.privateKey });
    ({ data } = await sb.from("push_keys").select("public_key, private_key").eq("id", 1).single());
  }
  cachedKeys = data!;
  return cachedKeys;
}

async function usersFor(to: string): Promise<string[]> {
  if (to === "admin") {
    const { data } = await sb.from("staff").select("user_id");
    return (data || []).map((r) => r.user_id);
  }
  if (to === "all") {
    const { data } = await sb.from("push_subs").select("user_id");
    return [...new Set((data || []).map((r) => r.user_id))];
  }
  const { data } = await sb.from("docs").select("data").eq("path", "members/" + to).maybeSingle();
  const uid = data?.data?.userId;
  return uid ? [uid] : [];
}

async function sendTo(uids: string[], payload: Record<string, unknown>) {
  if (!uids.length) return 0;
  const k = await keys();
  webpush.setVapidDetails("mailto:noreply@physiomotion.app", k.public_key, k.private_key);
  const { data: subs } = await sb.from("push_subs").select("endpoint, sub").in("user_id", uids);
  let sent = 0;
  await Promise.all((subs || []).map(async (s) => {
    try {
      await webpush.sendNotification(s.sub, JSON.stringify(payload), { TTL: 60 * 60 * 24 });
      sent++;
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await sb.from("push_subs").delete().eq("endpoint", s.endpoint);
    }
  }));
  return sent;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const body = await req.json().catch(() => ({}));
  try {
    if (body.action === "public_key") {
      return json({ publicKey: (await keys()).public_key });
    }

    if (body.action === "send") {
      const path = String(body.path || "");
      if (!path.startsWith("notifications/")) return json({ error: "bad_path" }, 400);
      const { data: row } = await sb.from("docs").select("data, updated_at").eq("path", path).maybeSingle();
      if (!row) return json({ error: "not_found" }, 404);
      const d = row.data || {};
      if (d.pushed || Date.now() - new Date(row.updated_at).getTime() > 10 * 60 * 1000) return json({ sent: 0 });
      await sb.from("docs").update({ data: { ...d, pushed: true } }).eq("path", path);
      const sent = await sendTo(await usersFor(String(d.to || "")), { title: d.title || "피지오모션", body: d.body || "", tag: path });
      return json({ sent });
    }

    if (body.action === "reminders") {
      const kst = new Date(Date.now() + 9 * 3600 * 1000);
      kst.setUTCDate(kst.getUTCDate() + 1);
      const day = kst.toISOString().slice(0, 10);
      const { data: rows } = await sb.from("docs").select("path, data").eq("col", "bookings");
      const due = (rows || []).filter((r) => r.data?.date === day && r.data?.status === "booked" && r.data?.memberId && !r.data?.reminded);
      const { data: st } = await sb.from("docs").select("data").eq("path", "settings/main").maybeSingle();
      const types = (st?.data?.lessonTypes || []) as { id: string; name: string }[];
      const { data: insts } = await sb.from("docs").select("path, data").eq("col", "instructors");
      let sent = 0;
      for (const r of due) {
        const b = r.data;
        const typeName = types.find((t) => t.id === b.lessonType)?.name || "수업";
        const inst = (insts || []).find((i) => i.path === "instructors/" + b.instructorId)?.data?.name || "";
        const title = "내일 수업 알림";
        const text = `내일 ${b.time} ${typeName}${inst ? ` (${inst})` : ""} 수업이 있어요.`;
        sent += await sendTo(await usersFor(b.memberId), { title, body: text, tag: r.path });
        await sb.from("docs").insert({ path: "notifications/r" + crypto.randomUUID().replace(/-/g, "").slice(0, 16), data: { to: b.memberId, title, body: text, kind: "remind", createdAt: Date.now(), pushed: true } });
        await sb.from("docs").update({ data: { ...b, reminded: true } }).eq("path", r.path);
      }
      return json({ day, bookings: due.length, sent });
    }

    return json({ error: "unknown_action" }, 400);
  } catch (e) {
    return json({ error: String((e as Error).message || e) }, 500);
  }
});
