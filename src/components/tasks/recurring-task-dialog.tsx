"use client";

import { Loader2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { useState, useTransition, type FormEvent } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect } from "@/components/ui/native-select";
import { Textarea } from "@/components/ui/textarea";
import { createRecurringSchedule } from "@/lib/actions/recurring-schedules";
import { PRIORITIES, PRIORITY_LABELS, RECURRENCE_TYPES, RECURRENCE_TYPE_LABELS, todayISO, type Priority, type RecurrenceType } from "@/lib/domain";
import { cn } from "@/lib/utils";

import { AssigneePicker, type MemberOption } from "./assignee-picker";

const DAYS: { value: number; label: string }[] = [
  { value: 1, label: "Mon" },
  { value: 2, label: "Tue" },
  { value: 3, label: "Wed" },
  { value: 4, label: "Thu" },
  { value: 5, label: "Fri" },
  { value: 6, label: "Sat" },
  { value: 7, label: "Sun" },
];

const NEEDS_DAYS: readonly RecurrenceType[] = ["WEEKLY", "CUSTOM_WEEKDAYS"];

export function RecurringTaskDialog({
  open,
  onOpenChange,
  workspaceId,
  members,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  workspaceId: string;
  members: MemberOption[];
}) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [priority, setPriority] = useState<Priority>("MEDIUM");
  const [recurrenceType, setRecurrenceType] = useState<RecurrenceType>("DAILY");
  const [days, setDays] = useState<number[]>([]);
  const [startDate, setStartDate] = useState(todayISO());
  const [endDate, setEndDate] = useState("");
  const [scheduledTime, setScheduledTime] = useState("09:00");
  const [assignees, setAssignees] = useState<string[]>([]);
  const [primaryId, setPrimaryId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);

  function reset() {
    setTitle("");
    setDescription("");
    setPriority("MEDIUM");
    setRecurrenceType("DAILY");
    setDays([]);
    setStartDate(todayISO());
    setEndDate("");
    setScheduledTime("09:00");
    setAssignees([]);
    setPrimaryId(null);
    setError(null);
  }

  function toggleDay(d: number) {
    setDays((prev) => (prev.includes(d) ? prev.filter((x) => x !== d) : [...prev, d].sort()));
  }

  function onSubmit(event: FormEvent) {
    event.preventDefault();
    setError(null);
    if (!title.trim()) return setError("Title is required.");
    if (assignees.length === 0) return setError("Assign at least one person.");
    if (NEEDS_DAYS.includes(recurrenceType) && days.length === 0) return setError("Choose at least one day of the week.");

    startTransition(async () => {
      const result = await createRecurringSchedule({
        workspaceId,
        title,
        description: description || null,
        priority,
        recurrenceType,
        daysOfWeek: NEEDS_DAYS.includes(recurrenceType) ? days : null,
        startDate,
        endDate: endDate || null,
        scheduledTime,
        assigneeIds: assignees,
        primaryAssigneeId: primaryId,
      });
      if (!result.ok) return setError(result.error);
      toast.success("Recurring schedule created");
      onOpenChange(false);
      reset();
      router.refresh();
    });
  }

  return (
    <Dialog
      open={open}
      onOpenChange={(o) => {
        onOpenChange(o);
        if (!o) reset();
      }}
    >
      <DialogContent className="max-h-[92svh] overflow-y-auto sm:max-w-xl">
        <DialogHeader>
          <DialogTitle>New recurring task</DialogTitle>
          <DialogDescription>
            Generates an independent task for each scheduled day (migration 054). Completing one occurrence never affects another.
          </DialogDescription>
        </DialogHeader>

        <form onSubmit={onSubmit} className="grid gap-3.5" noValidate>
          {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}

          <div className="grid gap-1.5">
            <Label htmlFor="rt-title">
              Title <span className="text-destructive">*</span>
            </Label>
            <Input id="rt-title" value={title} onChange={(e) => setTitle(e.target.value)} maxLength={500} required autoFocus className="h-9" />
          </div>

          <div className="grid gap-1.5">
            <Label htmlFor="rt-description">Description</Label>
            <Textarea id="rt-description" value={description} onChange={(e) => setDescription(e.target.value)} rows={3} maxLength={20000} />
          </div>

          <div className="grid gap-1.5">
            <span className="text-sm font-medium">
              Assignees <span className="text-destructive">*</span>
            </span>
            <AssigneePicker
              members={members}
              selected={assignees}
              primaryId={primaryId}
              disabled={pending}
              onChange={(ids, primary) => {
                setAssignees(ids);
                setPrimaryId(primary);
              }}
            />
          </div>

          <div className="grid gap-1.5">
            <Label htmlFor="rt-recurrence">Recurrence</Label>
            <NativeSelect id="rt-recurrence" value={recurrenceType} onChange={(e) => setRecurrenceType(e.target.value as RecurrenceType)}>
              {RECURRENCE_TYPES.map((t) => (
                <option key={t} value={t}>
                  {RECURRENCE_TYPE_LABELS[t]}
                </option>
              ))}
            </NativeSelect>
          </div>

          {NEEDS_DAYS.includes(recurrenceType) ? (
            <div className="grid gap-1.5">
              <span className="text-sm font-medium">
                Days of the week <span className="text-destructive">*</span>
              </span>
              <div className="flex flex-wrap gap-1.5">
                {DAYS.map((d) => (
                  <button
                    key={d.value}
                    type="button"
                    onClick={() => toggleDay(d.value)}
                    aria-pressed={days.includes(d.value)}
                    className={cn(
                      "h-8 rounded-full border px-3 text-xs font-medium transition-colors",
                      days.includes(d.value)
                        ? "border-primary/30 bg-brand-soft text-brand-soft-foreground"
                        : "border-border text-muted-foreground hover:bg-accent",
                    )}
                  >
                    {d.label}
                  </button>
                ))}
              </div>
            </div>
          ) : null}

          <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
            <div className="grid gap-1.5">
              <Label htmlFor="rt-start">
                Start date <span className="text-destructive">*</span>
              </Label>
              <Input id="rt-start" type="date" value={startDate} onChange={(e) => setStartDate(e.target.value)} className="h-9" required />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="rt-end">
                End date{recurrenceType === "ONE_TIME" ? <span className="text-xs text-muted-foreground"> (ignored)</span> : null}
              </Label>
              <Input
                id="rt-end"
                type="date"
                value={endDate}
                onChange={(e) => setEndDate(e.target.value)}
                className="h-9"
                disabled={recurrenceType === "ONE_TIME"}
              />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="rt-time">
                Scheduled time <span className="text-destructive">*</span>
              </Label>
              <Input id="rt-time" type="time" value={scheduledTime} onChange={(e) => setScheduledTime(e.target.value)} className="h-9" required />
            </div>
          </div>

          <div className="grid gap-1.5">
            <Label htmlFor="rt-priority">Priority</Label>
            <NativeSelect id="rt-priority" value={priority} onChange={(e) => setPriority(e.target.value as Priority)}>
              {PRIORITIES.map((p) => (
                <option key={p} value={p}>
                  {PRIORITY_LABELS[p]}
                </option>
              ))}
            </NativeSelect>
          </div>

          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={pending}>
              Cancel
            </Button>
            <Button type="submit" disabled={pending}>
              {pending ? <Loader2 className="animate-spin" /> : null}
              Create schedule
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
