"use client";

import { Loader2, Pause, Play, Square } from "lucide-react";
import { useTransition } from "react";
import { toast } from "sonner";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { setRecurringScheduleStatus } from "@/lib/actions/recurring-schedules";
import { RECURRING_SCHEDULE_STATUS_LABELS, formatClockTime, formatDate, type RecurringScheduleStatus } from "@/lib/domain";
import { describeRecurrence } from "@/lib/recurrence";
import type { RecurringSchedule } from "@/lib/data/recurring-schedules";

const STATUS_TONE: Record<RecurringScheduleStatus, "success" | "warning" | "default"> = {
  ACTIVE: "success",
  PAUSED: "warning",
  STOPPED: "default",
};

/**
 * Pause / resume / stop an existing schedule (Admin/Operational Manager,
 * canManage=true), or a read-only company-wide list (Super Admin,
 * canManage=false -- "monitoring only", 046). The server actions themselves
 * are the real authorization boundary (RLS, migration 054); canManage here
 * only controls whether the buttons are shown.
 */
export function RecurringSchedulesList({ schedules, canManage }: { schedules: RecurringSchedule[]; canManage: boolean }) {
  const [pendingId, startTransition] = useTransition();

  if (!schedules.length) {
    return <p className="text-sm text-muted-foreground">No recurring schedules yet.</p>;
  }

  function setStatus(id: string, status: RecurringScheduleStatus) {
    startTransition(async () => {
      const r = await setRecurringScheduleStatus(id, status);
      if (r.ok) toast.success(`Schedule ${status === "ACTIVE" ? "resumed" : status === "PAUSED" ? "paused" : "stopped"}`);
      else toast.error(r.error);
    });
  }

  return (
    <ul className="-my-1 divide-y divide-border/70">
      {schedules.map((s) => (
        <li key={s.id} className="flex flex-wrap items-center gap-x-3 gap-y-1.5 py-2.5 text-sm">
          <div className="min-w-0 flex-1">
            <p className="truncate font-medium">{s.title}</p>
            <p className="truncate text-xs text-muted-foreground">
              {describeRecurrence(s)} · {formatClockTime(s.scheduledTime)} · from {formatDate(s.startDate)}
              {s.endDate ? ` to ${formatDate(s.endDate)}` : ""}
            </p>
          </div>
          <Badge variant={STATUS_TONE[s.status]}>{RECURRING_SCHEDULE_STATUS_LABELS[s.status]}</Badge>
          {canManage ? (
            <div className="flex shrink-0 gap-1.5">
              {s.status === "ACTIVE" ? (
                <Button size="sm" variant="outline" className="h-7" disabled={pendingId} onClick={() => setStatus(s.id, "PAUSED")}>
                  {pendingId ? <Loader2 className="animate-spin" /> : <Pause aria-hidden="true" />} Pause
                </Button>
              ) : s.status === "PAUSED" ? (
                <Button size="sm" variant="outline" className="h-7" disabled={pendingId} onClick={() => setStatus(s.id, "ACTIVE")}>
                  {pendingId ? <Loader2 className="animate-spin" /> : <Play aria-hidden="true" />} Resume
                </Button>
              ) : null}
              {s.status !== "STOPPED" ? (
                <Button size="sm" variant="outline" className="h-7" disabled={pendingId} onClick={() => setStatus(s.id, "STOPPED")}>
                  {pendingId ? <Loader2 className="animate-spin" /> : <Square aria-hidden="true" />} Stop
                </Button>
              ) : null}
            </div>
          ) : null}
        </li>
      ))}
    </ul>
  );
}
