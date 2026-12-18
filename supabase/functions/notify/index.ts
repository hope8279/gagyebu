// 결제 알림 푸시: 자동으로 기록된 결제를 같은 가족의 다른 기기에 ‘어디서 얼마’로 알려요.
//
// 앱(결제를 기록한 폰)이 가족 가계부에 올린 다음 이 함수를 불러요:
//   POST /functions/v1/notify  { household: "<uuid>", items: [{ memo, amount, kind }] }
// 로그인한 가족만 부를 수 있고(같은 가족인지 서버 함수가 확인), 보낸 사람 기기에는 보내지 않아요.
//
// 필요한 비밀값 (Edge Functions → Secrets):
//   VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY   알림 서명 키 (앱의 lib/push/vapid.dart 와 같은 공개키)
//   VAPID_SUBJECT (선택)                   기본값: 웹앱 주소
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type Item = { memo?: string; amount?: number; kind?: string; title?: string };

const won = (n: number) => Math.round(n).toLocaleString("ko-KR");

function line(i: Item): string {
  const where = (i.memo ?? "").trim() || "결제";
  const amt = won(Math.abs(i.amount ?? 0));
  if (i.kind === "cancel") return `${where} ${amt}원 취소`;
  return i.kind === "income" ? `${where} +${amt}원 입금` : `${where} ${amt}원`;
}

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "method" }, 405);

  const pub = Deno.env.get("VAPID_PUBLIC_KEY");
  const priv = Deno.env.get("VAPID_PRIVATE_KEY");
  if (!pub || !priv) return json({ error: "VAPID 키가 설정되지 않았어요" }, 500);

  let body: { household?: string; items?: Item[] };
  try {
    body = await req.json();
  } catch {
    return json({ error: "bad json" }, 400);
  }
  const household = body.household ?? "";
  const items = (body.items ?? []).filter((i) => typeof i.amount === "number").slice(0, 20);
  if (!household || items.length === 0) return json({ sent: 0 });

  // 부른 사람의 로그인으로 서버 함수를 불러요 (같은 가족인지는 push_targets 가 확인).
  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, req.headers.get("apikey") ?? "", {
    global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } },
    auth: { persistSession: false },
  });
  const { data: targets, error } = await supabase.rpc("push_targets", { p_household: household });
  if (error) return json({ error: error.message }, 403);
  if (!targets || targets.length === 0) return json({ sent: 0 });

  const sender = (targets[0].sender as string | null)?.trim() || "가족";
  // 결제·취소 알림과 카드 실적 알림은 따로 보내요
  const pays = items.filter((i) => i.kind !== "perf");
  const perfs = items.filter((i) => i.kind === "perf");
  const payloads: string[] = [];
  if (pays.length > 0) {
    payloads.push(JSON.stringify({
      title: pays.every((i) => i.kind === "cancel")
        ? (pays.length === 1 ? `${sender} 결제 취소` : `${sender} 결제 취소 ${pays.length}건`)
        : (pays.length === 1 ? `${sender} 결제` : `${sender} 결제 ${pays.length}건`),
      body: pays.map(line).join("\n"),
      tag: `pay-${Date.now()}`,
    }));
  }
  // 카드 실적·결제 예정 알림: 제목(title)별로 묶어서
  const titles = [...new Set(perfs.map((i) => (i.title ?? "").trim() || "카드 실적"))];
  for (const [n, title] of titles.entries()) {
    const group = perfs.filter((i) => ((i.title ?? "").trim() || "카드 실적") === title);
    payloads.push(JSON.stringify({
      title: title.slice(0, 30),
      body: group.map((i) => (i.memo ?? "").trim()).filter((m) => m).join("\n"),
      tag: `perf-${Date.now()}-${n}`,
    }));
  }

  webpush.setVapidDetails(Deno.env.get("VAPID_SUBJECT") ?? "https://myw-gagyebu.netlify.app", pub, priv);
  let sent = 0;
  await Promise.all(
    targets.map(async (t: { endpoint: string; p256dh: string; auth: string }) => {
      try {
        for (const payload of payloads) {
          await webpush.sendNotification(
            { endpoint: t.endpoint, keys: { p256dh: t.p256dh, auth: t.auth } },
            payload,
            { TTL: 60 * 60 * 24, urgency: "high" },
          );
          sent++;
        }
      } catch (e) {
        const code = (e as { statusCode?: number }).statusCode;
        // 앱을 지웠거나 알림을 끈 기기: 목록에서 빼요
        if (code === 404 || code === 410) {
          await supabase.rpc("drop_push_sub", { p_household: household, p_endpoint: t.endpoint });
        } else {
          console.error("push failed", code, (e as Error).message);
        }
      }
    }),
  );
  return json({ sent });
});
