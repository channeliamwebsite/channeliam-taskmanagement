"use client";

import { Loader2 } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect } from "@/components/ui/native-select";
import { setHybridRemoteDays, setWorkArrangement } from "@/lib/actions/geofence";
import { formatDay } from "@/lib/attendance";
import { WEEKDAY_LABELS, WORK_MODE_HELP, WORK_MODE_LABELS, WORK_MODES, workModeOn, type WorkArrangement, type WorkMode } from "@/lib/hr/geofence";

/**
 * Super admin: an employee's work arrangement (Office / Remote / Hybrid) from
 * an effective date. Earlier arrangements are kept as history; saving the same
 * date again replaces that entry. Employees can see theirs but never change it.
 */
export function WorkArrangementForm({
  userId,
  history,
  today,
  remoteDays,
  weeklyOffDays,
}: {
  userId: string;
  history: WorkArrangement[];
  today: string;
  /** HYBRID remote weekdays (0 = Sunday); every other weekday is an office day (071). */
  remoteDays: number[];
  weeklyOffDays: number[];
}) {
  const [pending, startTransition] = useTransition();
  const current = workModeOn(history, today);
  const upcoming = history.filter((a) => a.effectiveFrom > today).sort((a, b) => a.effectiveFrom.localeCompare(b.effectiveFrom));
  const [mode, setMode] = useState<WorkMode>(current);
  const [effectiveFrom, setEffectiveFrom] = useState(today);
  const [remote, setRemote] = useState<number[]>(remoteDays);
  const showSchedule = current === "HYBRID" || mode === "HYBRID" || upcoming.some((a) => a.mode === "HYBRID");
  const scheduleChanged = remote.join(",") !== remoteDays.join(",");

  return (
    <div className="grid gap-4">
      <div className="text-sm">
        <p>
          Now: <span className="font-medium">{WORK_MODE_LABELS[current]}</span>
          {history.length === 0 ? <span className="text-muted-foreground"> (default)</span> : null}
        </p>
        <p className="text-xs text-muted-foreground">{WORK_MODE_HELP[current]}</p>
        {upcoming.map((a) => (
          <p key={a.id} className="mt-1 text-xs text-muted-foreground">
            From {formatDay(a.effectiveFrom)}: {WORK_MODE_LABELS[a.mode]}
          </p>
        ))}
      </div>

      <form
        className="grid gap-3 sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto] sm:items-end"
        onSubmit={(e) => {
          e.preventDefault();
          startTransition(async () => {
            const r = await setWorkArrangement(userId, { mode, effectiveFrom });
            if (r.ok) toast.success(`Work arrangement set to ${WORK_MODE_LABELS[mode]} from ${formatDay(effectiveFrom)}.`);
            else toast.error(r.error);
          });
        }}
      >
        <div className="grid gap-1.5">
          <Label htmlFor="wa-mode">Arrangement</Label>
          <NativeSelect id="wa-mode" value={mode} onChange={(e) => setMode(e.target.value as WorkMode)}>
            {WORK_MODES.map((m) => (
              <option key={m} value={m}>
                {WORK_MODE_LABELS[m]}
              </option>
            ))}
          </NativeSelect>
        </div>
        <div className="grid gap-1.5">
          <Label htmlFor="wa-from">Effective from</Label>
          <Input id="wa-from" type="date" value={effectiveFrom} onChange={(e) => setEffectiveFrom(e.target.value)} className="h-9" required />
        </div>
        <Button type="submit" disabled={pending || !effectiveFrom}>
          {pending ? <Loader2 className="animate-spin" aria-hidden="true" /> : null}
          Save
        </Button>
      </form>

      {showSchedule ? (
        <fieldset className="grid gap-2 border-t pt-3">
          <legend className="text-sm font-medium">Hybrid remote days</legend>
          <p className="text-xs text-muted-foreground">
            Ticked weekdays need no office location. Every other working day is an office day.
          </p>
          <div className="flex flex-wrap gap-x-4 gap-y-2">
            {WEEKDAY_LABELS.map((label, day) =>
              weeklyOffDays.includes(day) ? null : (
                <label key={day} className="flex items-center gap-1.5 text-sm">
                  <input
                    type="checkbox"
                    className="size-4 accent-primary"
                    checked={remote.includes(day)}
                    onChange={(e) => setRemote((r) => (e.target.checked ? [...r, day].sort((a, b) => a - b) : r.filter((d) => d !== day)))}
                  />
                  {label.slice(0, 3)}
                </label>
              ),
            )}
          </div>
          <div>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={pending || !scheduleChanged}
              onClick={() =>
                startTransition(async () => {
                  const r = await setHybridRemoteDays(userId, remote);
                  if (r.ok) toast.success(remote.length ? `Remote days: ${remote.map((d) => WEEKDAY_LABELS[d]!.slice(0, 3)).join(", ")}.` : "Every working day is an office day.");
                  else toast.error(r.error);
                })
              }
            >
              Save remote days
            </Button>
          </div>
        </fieldset>
      ) : null}

      {history.length > 0 ? (
        <details className="text-sm">
          <summary className="cursor-pointer text-muted-foreground">History ({history.length})</summary>
          <ul className="mt-2 grid gap-1">
            {history.map((a) => (
              <li key={a.id} className="flex justify-between gap-3 tabular-nums">
                <span>{formatDay(a.effectiveFrom)}</span>
                <span className="font-medium">{WORK_MODE_LABELS[a.mode]}</span>
              </li>
            ))}
          </ul>
        </details>
      ) : null}
    </div>
  );
}
