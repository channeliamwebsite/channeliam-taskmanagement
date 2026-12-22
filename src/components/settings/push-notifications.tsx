"use client";

import { BellOff, BellRing, Loader2, Send } from "lucide-react";
import { useCallback, useEffect, useState, useTransition } from "react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { deletePushSubscription, pushSubscriptionStatus, savePushSubscription, sendTestPush } from "@/lib/actions/push";

type State =
  | { kind: "loading" }
  | { kind: "unsupported" }
  | { kind: "not-configured" }
  | { kind: "denied" }
  | { kind: "off"; devices: number }
  | { kind: "on"; devices: number; endpoint: string };

const PUBLIC_KEY = process.env.NEXT_PUBLIC_VAPID_PUBLIC_KEY ?? "";

function keyBytes(base64url: string): Uint8Array<ArrayBuffer> {
  const pad = "=".repeat((4 - (base64url.length % 4)) % 4);
  const raw = atob((base64url + pad).replace(/-/g, "+").replace(/_/g, "/"));
  const out = new Uint8Array(new ArrayBuffer(raw.length));
  for (let i = 0; i < raw.length; i++) out[i] = raw.charCodeAt(i);
  return out;
}

async function registration() {
  // The app registers /sw.js in production builds; register it here too (same
  // file and scope, so this is a no-op when it already is).
  return (await navigator.serviceWorker.getRegistration("/")) ?? navigator.serviceWorker.register("/sw.js", { scope: "/", updateViaCache: "none" });
}

/** Permission, this browser's subscription and the server's record of it. */
async function readState(): Promise<State> {
  if (!("serviceWorker" in navigator) || !("PushManager" in window) || !("Notification" in window)) return { kind: "unsupported" };
  if (!PUBLIC_KEY) return { kind: "not-configured" };
  if (Notification.permission === "denied") return { kind: "denied" };
  const reg = await navigator.serviceWorker.getRegistration("/");
  const sub = reg ? await reg.pushManager.getSubscription() : null;
  const r = await pushSubscriptionStatus(sub?.endpoint ?? null);
  if (!r.ok) return { kind: "off", devices: 0 };
  if (!r.data.configured) return { kind: "not-configured" };
  if (sub && Notification.permission === "granted") {
    // Known to the browser but not the server (e.g. removed after it expired): save it again.
    if (!r.data.thisBrowser) {
      const saved = await savePushSubscription(sub.toJSON(), navigator.userAgent);
      if (!saved.ok) return { kind: "off", devices: r.data.devices };
    }
    return { kind: "on", devices: Math.max(r.data.devices, 1), endpoint: sub.endpoint };
  }
  return { kind: "off", devices: r.data.devices };
}

/** Settings card: browser push for this browser (enable, status, test, turn off). */
export function PushNotifications() {
  const [state, setState] = useState<State>({ kind: "loading" });
  const [pending, start] = useTransition();

  const load = useCallback(async () => setState(await readState()), []);

  useEffect(() => {
    let live = true;
    void readState().then((next) => {
      if (live) setState(next);
    });
    return () => {
      live = false;
    };
  }, []);

  const enable = () =>
    start(async () => {
      const permission = await Notification.requestPermission();
      if (permission !== "granted") {
        toast.error(permission === "denied" ? "Notifications are blocked for this site." : "Notifications were not allowed.");
        return void load();
      }
      try {
        const reg = await registration();
        await navigator.serviceWorker.ready;
        const sub = (await reg.pushManager.getSubscription()) ?? (await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: keyBytes(PUBLIC_KEY) }));
        const r = await savePushSubscription(sub.toJSON(), navigator.userAgent);
        if (!r.ok) {
          toast.error(r.error);
          return;
        }
        toast.success("Notifications enabled on this browser");
      } catch {
        toast.error("This browser could not subscribe to notifications. Try again, or use Chrome.");
      }
      await load();
    });

  const disable = (endpoint: string) =>
    start(async () => {
      const reg = await navigator.serviceWorker.getRegistration("/");
      const sub = reg ? await reg.pushManager.getSubscription() : null;
      await sub?.unsubscribe().catch(() => false);
      const r = await deletePushSubscription(endpoint);
      if (r.ok) toast.success("Notifications turned off on this browser");
      else toast.error(r.error);
      await load();
    });

  const test = () =>
    start(async () => {
      const r = await sendTestPush();
      if (r.ok) toast.success("Test sent. It should appear in a few seconds.");
      else toast.error(r.error);
      await load();
    });

  const status = (() => {
    switch (state.kind) {
      case "loading": return <Badge variant="neutral">Checking…</Badge>;
      case "unsupported": return <Badge variant="neutral">Not supported in this browser</Badge>;
      case "not-configured": return <Badge variant="neutral">Not available yet</Badge>;
      case "denied": return <Badge variant="danger">Blocked in browser settings</Badge>;
      case "off": return <Badge variant="warning">Off on this browser</Badge>;
      case "on": return <Badge variant="success">On for this browser</Badge>;
    }
  })();

  return (
    <div className="grid gap-3">
      <div className="flex flex-wrap items-center gap-2 text-sm">
        <span className="font-medium">Browser notifications</span>
        {status}
        {"devices" in state && state.devices > 0 ? (
          <span className="text-xs text-muted-foreground">
            {state.devices} browser{state.devices === 1 ? "" : "s"} subscribed
          </span>
        ) : null}
      </div>
      <p className="text-sm text-muted-foreground">
        Get a notification on this device, even when the app is closed, when a task is assigned to you, work is handed off to you, your work is sent back, a deadline is near or a workflow is completed. Your in-app inbox is unchanged.
      </p>
      {state.kind === "denied" ? (
        <p className="text-sm text-muted-foreground">
          Notifications are blocked for this site. In Chrome, click the icon left of the address, set Notifications to Allow, then reload this page.
        </p>
      ) : null}
      {state.kind === "unsupported" ? (
        <p className="text-sm text-muted-foreground">Use Chrome, Edge or Firefox on a computer or Android. On iPhone, add the app to the Home Screen first.</p>
      ) : null}
      <div className="flex flex-wrap gap-2">
        {state.kind === "off" ? (
          <Button size="sm" onClick={enable} disabled={pending}>
            {pending ? <Loader2 className="animate-spin" /> : <BellRing aria-hidden="true" />}Enable notifications
          </Button>
        ) : null}
        {state.kind === "on" ? (
          <>
            <Button size="sm" variant="outline" onClick={test} disabled={pending}>
              {pending ? <Loader2 className="animate-spin" /> : <Send aria-hidden="true" />}Send a test
            </Button>
            <Button size="sm" variant="outline" onClick={() => disable(state.endpoint)} disabled={pending}>
              <BellOff aria-hidden="true" />Turn off on this browser
            </Button>
          </>
        ) : null}
      </div>
    </div>
  );
}
