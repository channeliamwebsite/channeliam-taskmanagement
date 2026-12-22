import { createAdminClient } from "@/lib/supabase/admin";
import { bearerMatches, isPushType, pushPayload } from "@/lib/push";
import { pushConfigured, sendToSubscriptions } from "@/lib/push-server";
import { isUuid } from "@/lib/actions/shared";

/**
 * Called by the database (076 trigger private.enqueue_push, via pg_net) when a
 * notification is created for someone with a push subscription. Authenticated
 * with PUSH_WEBHOOK_SECRET (also stored in Supabase Vault). The body carries
 * only the notification id; everything else is read here with the service role.
 *
 * Exactly once: the notification is claimed (push_sent_at set where null)
 * before sending, so a retried or duplicated call sends nothing.
 */
export async function POST(request: Request) {
  if (!bearerMatches(request.headers.get("authorization"), process.env.PUSH_WEBHOOK_SECRET)) {
    return new Response("Unauthorized", { status: 401 });
  }
  if (!pushConfigured()) return Response.json({ skipped: "not-configured" }, { status: 503 });

  let id: unknown;
  try {
    id = ((await request.json()) as { notification_id?: unknown }).notification_id;
  } catch {
    return new Response("Bad request", { status: 400 });
  }
  if (typeof id !== "string" || !isUuid(id)) return new Response("Bad request", { status: 400 });

  const admin = createAdminClient();
  const { data: n, error } = await admin
    .from("notifications")
    .update({ push_sent_at: new Date().toISOString() })
    .eq("id", id)
    .is("push_sent_at", null)
    .select("id, user_id, type, title, message, task_id, created_at")
    .maybeSingle();
  if (error) return Response.json({ error: "claim-failed" }, { status: 500 });
  if (!n) return Response.json({ skipped: "already-sent-or-missing" });
  if (!isPushType(n.type)) return Response.json({ skipped: "type" });
  // Stale (e.g. delivered late after an outage): in the inbox, not pushed.
  if (Date.now() - Date.parse(n.created_at) > 6 * 3_600_000) return Response.json({ skipped: "stale" });

  const [{ data: profile }, { data: subs }, { data: task }] = await Promise.all([
    admin.from("profiles").select("is_active").eq("id", n.user_id).maybeSingle(),
    admin.from("push_subscriptions").select("id, endpoint, p256dh, auth, failure_count").eq("user_id", n.user_id),
    n.task_id
      ? admin.from("tasks").select("parent_task_id, workflow_type").eq("id", n.task_id).maybeSingle()
      : Promise.resolve({ data: null }),
  ]);
  if (!profile?.is_active || !subs?.length) return Response.json({ skipped: "no-recipient" });

  const workItem = !!task && task.parent_task_id === null && task.workflow_type !== "NONE";
  const payload = pushPayload({ id: n.id, type: n.type, title: n.title, message: n.message, taskId: n.task_id }, workItem);
  const result = await sendToSubscriptions(subs, payload);

  const now = new Date().toISOString();
  const sentIds = subs.filter((s) => !result.removed.includes(s.id) && !result.failed.includes(s.id)).map((s) => s.id);
  // Endpoints that keep failing (10 in a row) are dropped like gone ones.
  const dropped = [...result.removed, ...subs.filter((s) => result.failed.includes(s.id) && s.failure_count >= 9).map((s) => s.id)];
  await Promise.all([
    dropped.length ? admin.from("push_subscriptions").delete().in("id", dropped) : null,
    sentIds.length ? admin.from("push_subscriptions").update({ last_success_at: now, failure_count: 0 }).in("id", sentIds) : null,
    ...subs
      .filter((s) => result.failed.includes(s.id) && !dropped.includes(s.id))
      .map((s) => admin.from("push_subscriptions").update({ failure_count: s.failure_count + 1 }).eq("id", s.id)),
  ]);
  return Response.json({ sent: result.sent, removed: dropped.length, failed: result.failed.length });
}
