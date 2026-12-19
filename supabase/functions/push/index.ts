// Ferienhaus-Planer: verschickt vorgemerkte Push-Benachrichtigungen (Tabelle push_outbox).
// Braucht das Secret VAPID_KEYS. "Aufruf kommt aus der Datenbank (Trigger task_notify) mit dem Publishable Key.
import * as webpush from "jsr:@negrel/webpush@0.5.0";
import { createClient } from "jsr:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const app = await webpush.ApplicationServer.new({
  contactInformation: "https://danielhieronimus.github.io/ferienhaus-planer/",
  vapidKeys: await webpush.importVapidKeys(JSON.parse(Deno.env.get("VAPID_KEYS")!)),
});

Deno.serve(async () => {
  const { data: rows, error } = await db.from("push_outbox").select("*").order("id").limit(200);
  if (error) return new Response(error.message, { status: 500 });
  if (!rows?.length) return Response.json({ sent: 0 });
  await db.from("push_outbox").delete().in("id", rows.map((r) => r.id));
  const { data: subs } = await db.from("push_subs").select("*").in("user_id", [...new Set(rows.map((r) => r.user_id))]);
  let sent = 0;
  for (const r of rows) {
    for (const s of (subs ?? []).filter((x) => x.user_id === r.user_id)) {
      try {
        await app.subscribe({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } })
          // deno-lint-ignore no-explicit-any
          .pushTextMessage(JSON.stringify({ title: r.title, body: r.body, url: r.url }), { ttl: 86400 } as any);
        sent++;
      } catch (e) {
        if (e instanceof webpush.PushMessageError && e.isGone()) await db.from("push_subs").delete().eq("endpoint", s.endpoint);
        else console.error(String(e));
      }
    }
  }
  return Response.json({ sent });
});
