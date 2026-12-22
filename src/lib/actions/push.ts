"use server";

import { pushPayload, validSubscription } from "@/lib/push";
import { pushConfigured, sendToSubscriptions } from "@/lib/push-server";

import { dbError, fail, getActor, ok, type ActionResult } from "./shared";

/** Saves this browser's push subscription for the signed-in user (076 save_push_subscription). */
export async function savePushSubscription(subscription: unknown, userAgent?: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!validSubscription(subscription)) return fail("This browser returned an invalid push subscription.");
  const { error } = await actor.supabase.rpc("save_push_subscription", {
    p_endpoint: subscription.endpoint,
    p_p256dh: subscription.keys.p256dh,
    p_auth: subscription.keys.auth,
    p_user_agent: typeof userAgent === "string" ? userAgent.slice(0, 400) : undefined,
  });
  if (error) return fail(dbError(error, "Could not enable notifications."));
  return ok();
}

/** Removes this browser's subscription (RLS: own rows only). */
export async function deletePushSubscription(endpoint: string): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (typeof endpoint !== "string" || !endpoint.startsWith("https://")) return fail("Invalid subscription.");
  const { error } = await actor.supabase.from("push_subscriptions").delete().eq("endpoint", endpoint).eq("user_id", actor.userId);
  if (error) return fail(dbError(error, "Could not turn off notifications."));
  return ok();
}

/** Whether the server knows this browser's subscription (for the status line). */
export async function pushSubscriptionStatus(endpoint: string | null): Promise<ActionResult<{ configured: boolean; thisBrowser: boolean; devices: number }>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const { data, error } = await actor.supabase.from("push_subscriptions").select("endpoint").eq("user_id", actor.userId);
  if (error) return fail(dbError(error, "Could not read notification settings."));
  return ok({ configured: pushConfigured(), thisBrowser: !!endpoint && data.some((d) => d.endpoint === endpoint), devices: data.length });
}

/** Sends a test push to the caller's own subscriptions only. */
export async function sendTestPush(): Promise<ActionResult<{ sent: number }>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!pushConfigured()) return fail("Browser notifications are not configured on the server yet.");
  const { data: subs, error } = await actor.supabase.from("push_subscriptions").select("id, endpoint, p256dh, auth").eq("user_id", actor.userId);
  if (error) return fail(dbError(error, "Could not read notification settings."));
  if (!subs.length) return fail("Enable notifications in this browser first.");
  const payload = pushPayload({ id: `test-${Date.now()}`, type: "SYSTEM", title: "Notifications are working", message: "You will be notified about your tasks and workflow hand-offs.", taskId: null });
  const result = await sendToSubscriptions(subs, payload);
  if (result.removed.length) await actor.supabase.from("push_subscriptions").delete().in("id", result.removed);
  if (!result.sent) return fail(result.removed.length ? "This browser's subscription had expired and was removed. Enable notifications again." : "The push service did not accept the test. Try again in a minute.");
  return ok({ sent: result.sent });
}
