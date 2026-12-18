"use client";

import { AlertTriangle, Loader2, ShieldCheck, ShieldOff } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { ConfirmDialog } from "@/components/app/confirm-dialog";
import { Button } from "@/components/ui/button";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { setGeofenceEnforcement } from "@/lib/actions/geofence";
import {
  ENFORCEMENT_REASON_MAX,
  ENFORCEMENT_REASON_MIN,
  ENFORCEMENT_WARNING,
  type EnforcementChange,
  type GeofencePolicy,
  type OfficeLocation,
} from "@/lib/hr/geofence";
import { cn } from "@/lib/utils";

function when(iso: string | null, timeZone: string): string {
  if (!iso) return "—";
  return new Intl.DateTimeFormat("en-IN", { dateStyle: "medium", timeStyle: "short", timeZone }).format(new Date(iso));
}

/**
 * Super Admin switch for geofence enforcement (072). Opening this page or
 * saving the office never changes it: only the two confirmed actions below do,
 * and the database checks the role, the office and the reason again.
 */
export function GeofenceEnforcementCard({
  policy,
  office,
  changes,
  timeZone,
}: {
  policy: GeofencePolicy;
  office: OfficeLocation | null;
  changes: EnforcementChange[];
  timeZone: string;
}) {
  const [pending, startTransition] = useTransition();
  const [dialog, setDialog] = useState<"on" | "off" | null>(null);
  const [reason, setReason] = useState("");
  const on = policy.enforcementEnabled;
  const reasonOk = reason.trim().length >= ENFORCEMENT_REASON_MIN && reason.trim().length <= ENFORCEMENT_REASON_MAX;

  function submit(enabled: boolean) {
    startTransition(async () => {
      const result = await setGeofenceEnforcement(enabled, reason);
      if (!result.ok) toast.error(result.error);
      else if (!result.data.changed) toast.info(enabled ? "Enforcement was already on." : "Enforcement was already off.");
      else toast.success(enabled ? "Geofence enforcement is on." : "Geofence enforcement is off. Everyone can check in from anywhere.");
      setDialog(null);
      setReason("");
    });
  }

  return (
    <div className="grid gap-4">
      <div
        className={cn(
          "flex items-start gap-3 rounded-lg border p-3",
          on ? "border-emerald-300 bg-emerald-50 dark:border-emerald-500/40 dark:bg-emerald-500/10" : "bg-muted/40",
        )}
        role="status"
        aria-live="polite"
      >
        {on ? <ShieldCheck className="mt-0.5 size-5 shrink-0 text-emerald-700 dark:text-emerald-300" aria-hidden="true" /> : <ShieldOff className="mt-0.5 size-5 shrink-0 text-muted-foreground" aria-hidden="true" />}
        <div className="min-w-0 text-sm">
          <p className="font-medium">{on ? "Enforcement is ON" : "Enforcement is OFF"}</p>
          <p className="text-muted-foreground">
            {on
              ? "Office check-ins outside the radius, or with a poor or missing location, are refused."
              : "Every check-in is accepted; location outcomes are recorded only."}
          </p>
        </div>
      </div>

      <dl className="grid gap-3 text-sm sm:grid-cols-2">
        <div>
          <dt className="text-xs text-muted-foreground">Active office</dt>
          <dd className="font-medium">{office ? office.name : "None"}</dd>
        </div>
        <div>
          <dt className="text-xs text-muted-foreground">Radius · GPS accuracy needed</dt>
          <dd className="font-medium">{office ? `${office.radiusM} m` : "—"} · {policy.gpsAccuracyMaxM} m or better</dd>
        </div>
        <div>
          <dt className="text-xs text-muted-foreground">Last changed by</dt>
          <dd className="font-medium">{policy.enforcementChangedBy ?? "—"}</dd>
        </div>
        <div>
          <dt className="text-xs text-muted-foreground">Last changed</dt>
          <dd className="font-medium">{when(policy.enforcementChangedAt, timeZone)}</dd>
        </div>
        {policy.enforcementReason ? (
          <div className="sm:col-span-2">
            <dt className="text-xs text-muted-foreground">Reason</dt>
            <dd className="font-medium break-words">{policy.enforcementReason}</dd>
          </div>
        ) : null}
      </dl>

      <div className="flex flex-wrap gap-2">
        {on ? (
          <Button variant="destructive" disabled={pending} onClick={() => setDialog("off")}>
            {pending ? <Loader2 className="animate-spin" aria-hidden="true" /> : <ShieldOff aria-hidden="true" />}
            Turn off now (emergency)
          </Button>
        ) : (
          <Button disabled={pending || !office} onClick={() => setDialog("on")}>
            <ShieldCheck aria-hidden="true" />
            Turn on enforcement
          </Button>
        )}
      </div>
      {!on && !office ? <p className="text-xs text-muted-foreground">Add an active office location before turning enforcement on.</p> : null}

      <section aria-labelledby="enforcement-history" className="grid gap-2">
        <h3 id="enforcement-history" className="text-sm font-medium">
          Change history
        </h3>
        {changes.length === 0 ? (
          <p className="text-sm text-muted-foreground">No changes yet.</p>
        ) : (
          <ol className="grid gap-2 text-sm">
            {changes.map((c) => (
              <li key={c.id} className="rounded-md border p-2">
                <p>
                  <span className={cn("font-medium", c.enabled ? "text-emerald-700 dark:text-emerald-300" : "text-amber-700 dark:text-amber-300")}>
                    {c.enabled ? "Turned on" : "Turned off"}
                  </span>{" "}
                  <span className="text-muted-foreground">
                    by {c.changedBy ?? "—"} · {when(c.changedAt, timeZone)}
                  </span>
                </p>
                {c.reason ? <p className="break-words text-muted-foreground">“{c.reason}”</p> : null}
                {c.enabled && c.officeName ? (
                  <p className="text-xs text-muted-foreground">
                    {c.officeName} · {c.radiusM} m · accuracy {c.accuracyMaxM} m
                  </p>
                ) : null}
              </li>
            ))}
          </ol>
        )}
      </section>

      <ConfirmDialog
        open={dialog === "on"}
        onOpenChange={(open) => {
          if (!open) {
            setDialog(null);
            setReason("");
          }
        }}
        title="Turn on geofence enforcement?"
        description={ENFORCEMENT_WARNING}
        confirmLabel="Turn on"
        pending={pending}
        confirmDisabled={!reasonOk}
        onConfirm={() => submit(true)}
      >
        <div className="grid gap-3">
          <p className="flex items-start gap-2 rounded-md bg-amber-50 p-2 text-amber-900 dark:bg-amber-500/10 dark:text-amber-200">
            <AlertTriangle className="mt-0.5 size-4 shrink-0" aria-hidden="true" />
            <span>
              {office ? `${office.name}, ${office.radiusM} m radius` : "No active office"}; GPS accuracy {policy.gpsAccuracyMaxM} m or better. It takes effect for the
              next check-in.
            </span>
          </p>
          <div className="grid gap-1.5">
            <Label htmlFor="enforcement-reason">Reason (required)</Label>
            <Textarea
              id="enforcement-reason"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              maxLength={ENFORCEMENT_REASON_MAX}
              rows={3}
              placeholder="e.g. Office check-in starts, announced to all staff on …"
            />
            <p className="text-xs text-muted-foreground">At least {ENFORCEMENT_REASON_MIN} characters. Recorded in the change history.</p>
          </div>
        </div>
      </ConfirmDialog>

      <ConfirmDialog
        open={dialog === "off"}
        onOpenChange={(open) => {
          if (!open) {
            setDialog(null);
            setReason("");
          }
        }}
        title="Turn off geofence enforcement now?"
        description="Every employee can check in from anywhere again, immediately. Attendance records and location history are kept."
        confirmLabel="Turn off"
        pending={pending}
        onConfirm={() => submit(false)}
      >
        <div className="grid gap-1.5">
          <Label htmlFor="enforcement-off-reason">Reason (optional)</Label>
          <Textarea id="enforcement-off-reason" value={reason} onChange={(e) => setReason(e.target.value)} maxLength={ENFORCEMENT_REASON_MAX} rows={2} />
        </div>
      </ConfirmDialog>
    </div>
  );
}
