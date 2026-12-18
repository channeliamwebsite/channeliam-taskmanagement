"use client";

import { Loader2 } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect } from "@/components/ui/native-select";
import { setWorkArrangement } from "@/lib/actions/geofence";
import { formatDay } from "@/lib/attendance";
import { WORK_MODE_HELP, WORK_MODE_LABELS, WORK_MODES, workModeOn, type WorkArrangement, type WorkMode } from "@/lib/hr/geofence";

/**
 * Super admin: an employee's work arrangement (Office / Remote / Hybrid) from
 * an effective date. Earlier arrangements are kept as history; saving the same
 * date again replaces that entry. Employees can see theirs but never change it.
 */
export function WorkArrangementForm({ userId, history, today }: { userId: string; history: WorkArrangement[]; today: string }) {
  const [pending, startTransition] = useTransition();
  const current = workModeOn(history, today);
  const upcoming = history.filter((a) => a.effectiveFrom > today).sort((a, b) => a.effectiveFrom.localeCompare(b.effectiveFrom));
  const [mode, setMode] = useState<WorkMode>(current);
  const [effectiveFrom, setEffectiveFrom] = useState(today);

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
