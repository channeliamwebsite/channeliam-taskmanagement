// Browser push (076): what is pushed and what a push says. Pure (unit-tested).
import { timingSafeEqual } from "node:crypto";

import { notificationHref } from "./notification-links.ts";

/** Notification types that reach the phone or desktop; everything else stays in the inbox only. */
export const PUSH_TYPES = ["TASK_ASSIGNED", "TASK_STATUS_CHANGED", "TASK_COMPLETED", "TASK_DUE_SOON", "TASK_OVERDUE"] as const;

export function isPushType(type: string): boolean {
  return (PUSH_TYPES as readonly string[]).includes(type);
}

export type PushPayload = { title: string; body: string; url: string; tag: string };

const clip = (s: string, n: number) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);

/**
 * The message the service worker shows. `workItem` is true when the task is a
 * workflow item (opens /workflow/<id>); stages and plain tasks open /tasks/<id>.
 * The tag is the notification id, so a repeated delivery replaces, never stacks.
 */
export function pushPayload(
  n: { id: string; type: string; title: string; message: string | null; taskId: string | null },
  workItem = false,
): PushPayload {
  const url = n.taskId && workItem ? `/workflow/${n.taskId}` : notificationHref({ type: n.type, taskId: n.taskId });
  return { title: clip(n.title || "TaskManagement", 120), body: clip(n.message ?? "", 240), url, tag: `n-${n.id}` };
}

/** Constant-time check of an "Authorization: Bearer <secret>" header; false when no secret is configured. */
export function bearerMatches(header: string | null, secret: string | undefined): boolean {
  if (!secret || secret.length < 32 || !header) return false;
  const a = Buffer.from(header);
  const b = Buffer.from(`Bearer ${secret}`);
  return a.length === b.length && timingSafeEqual(a, b);
}

/** Push service answers that mean the subscription is gone for good. */
export function isGoneStatus(status: number | undefined): boolean {
  return status === 404 || status === 410;
}

/** Only endpoints of real push services are stored: HTTPS, bounded size. */
export function validSubscription(s: unknown): s is { endpoint: string; keys: { p256dh: string; auth: string } } {
  if (!s || typeof s !== "object") return false;
  const v = s as { endpoint?: unknown; keys?: { p256dh?: unknown; auth?: unknown } };
  return (
    typeof v.endpoint === "string" && /^https:\/\//.test(v.endpoint) && v.endpoint.length <= 2048 &&
    typeof v.keys?.p256dh === "string" && v.keys.p256dh.length > 0 && v.keys.p256dh.length <= 200 &&
    typeof v.keys?.auth === "string" && v.keys.auth.length > 0 && v.keys.auth.length <= 100
  );
}
