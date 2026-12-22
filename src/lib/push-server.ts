import "server-only";

import webpush, { WebPushError } from "web-push";

import { isGoneStatus, type PushPayload } from "./push";

type Sub = { id: string; endpoint: string; p256dh: string; auth: string };
export type SendOutcome = { sent: number; removed: string[]; failed: string[] };

/** VAPID keys from server-only environment variables; null when push is not configured. */
function vapid() {
  const publicKey = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY;
  const privateKey = process.env.VAPID_PRIVATE_KEY;
  const subject = process.env.VAPID_SUBJECT;
  if (!publicKey || !privateKey || !subject) return null;
  return { publicKey, privateKey, subject };
}

export function pushConfigured(): boolean {
  return vapid() !== null;
}

/**
 * Sends one payload to each subscription. Gone endpoints (404/410) are reported
 * in `removed` for the caller to delete; other failures in `failed`.
 */
export async function sendToSubscriptions(subs: Sub[], payload: PushPayload): Promise<SendOutcome> {
  const keys = vapid();
  if (!keys) throw new Error("Browser push is not configured (VAPID keys missing).");
  const out: SendOutcome = { sent: 0, removed: [], failed: [] };
  const body = JSON.stringify(payload);
  await Promise.all(
    subs.map(async (s) => {
      try {
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, body, {
          vapidDetails: { subject: keys.subject, publicKey: keys.publicKey, privateKey: keys.privateKey },
          TTL: 86_400,
          urgency: "normal",
          topic: payload.tag.replace(/[^A-Za-z0-9_-]/g, "").slice(0, 32),
          timeout: 8_000,
        });
        out.sent++;
      } catch (e) {
        if (e instanceof WebPushError && isGoneStatus(e.statusCode)) out.removed.push(s.id);
        else out.failed.push(s.id);
      }
    }),
  );
  return out;
}
