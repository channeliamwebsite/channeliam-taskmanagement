"use client";

import { Flag, Plus } from "lucide-react";
import Link from "next/link";
import { useState } from "react";

import { PriorityBadge, StatusBadge } from "@/components/app/badges";
import type { MemberOption } from "@/components/tasks/assignee-picker";
import { LazyTaskFormDialog as TaskFormDialog } from "@/components/tasks/lazy-task-form-dialog";
import type { ProjectOption } from "@/components/tasks/task-form-dialog";
import { Button, buttonVariants } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import type { CalendarEntry, CalendarView as View } from "@/lib/calendar";
import { formatClockTime, formatDate } from "@/lib/domain";
import { cn } from "@/lib/utils";

const WEEKDAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
const KIND_LABEL: Record<CalendarEntry["kind"], string> = { scheduled: "Scheduled", due: "Due", both: "Scheduled and due" };
const weekdayName = (day: string) => WEEKDAYS[(new Date(`${day}T00:00:00Z`).getUTCDay() + 6) % 7]!;
const longDay = (day: string) =>
  new Date(`${day}T00:00:00Z`).toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric", timeZone: "UTC" });
const isClosed = (e: CalendarEntry) => e.status === "COMPLETED" || e.status === "CANCELLED";

/** One colour per meaning: overdue red, due amber, scheduled blue, finished grey. */
function tone(e: CalendarEntry) {
  if (isClosed(e)) return { box: "bg-muted text-muted-foreground", bar: "border-l-muted-foreground/40", dot: "bg-muted-foreground/50" };
  if (e.overdue) return { box: "bg-danger-soft text-danger-foreground", bar: "border-l-red-500", dot: "bg-red-500" };
  if (e.kind === "due") return { box: "bg-warning-soft text-warning-foreground", bar: "border-l-amber-500", dot: "bg-amber-500" };
  return { box: "bg-info-soft text-info-foreground", bar: "border-l-blue-500", dot: "bg-blue-500" };
}

/** Compact one-line entry inside a month or week cell. */
function Chip({ entry, onOpen, roomy }: { entry: CalendarEntry; onOpen: (e: CalendarEntry) => void; roomy?: boolean }) {
  const t = tone(entry);
  return (
    <button
      type="button"
      onClick={() => onOpen(entry)}
      title={`${entry.title} · ${KIND_LABEL[entry.kind]}`}
      className={cn("flex w-full min-w-0 items-center gap-1 rounded-md border-l-[3px] px-1.5 py-1 text-left text-xs leading-4 transition-opacity hover:opacity-80", t.box, t.bar)}
    >
      {entry.kind !== "scheduled" ? <Flag className="size-3 shrink-0" aria-label="Due" /> : null}
      <span className={cn("min-w-0 flex-1", roomy ? "line-clamp-2 break-words" : "truncate", isClosed(entry) && "line-through")}>{entry.title}</span>
    </button>
  );
}

/** Full-width row used by the day view, phone lists and the day dialog. */
function Row({ entry, onOpen }: { entry: CalendarEntry; onOpen: (e: CalendarEntry) => void }) {
  const t = tone(entry);
  return (
    <li>
      <button type="button" onClick={() => onOpen(entry)} className="flex min-h-12 w-full items-center gap-3 rounded-lg px-2 py-2 text-left hover:bg-accent/60">
        <span className={cn("h-9 w-1 shrink-0 rounded-full", t.dot)} aria-hidden="true" />
        <span className="min-w-0 flex-1">
          <span className={cn("block text-sm font-medium break-words", isClosed(entry) && "text-muted-foreground line-through")}>{entry.title}</span>
          <span className="block truncate text-xs text-muted-foreground">
            {[
              entry.overdue ? "Overdue" : KIND_LABEL[entry.kind],
              entry.scheduledTime && entry.kind !== "due" ? formatClockTime(entry.scheduledTime) : null,
              entry.where || null,
              entry.assignees || null,
            ].filter(Boolean).join(" · ")}
          </span>
        </span>
        <StatusBadge status={entry.status} className="shrink-0" />
      </button>
    </li>
  );
}

function DayList({ entries, onOpen, empty = "Nothing on this day." }: { entries: CalendarEntry[]; onOpen: (e: CalendarEntry) => void; empty?: string }) {
  if (!entries.length) return <p className="px-2 py-3 text-sm text-muted-foreground">{empty}</p>;
  return (
    <ul className="grid grid-cols-1 gap-0.5">
      {entries.map((e) => (
        <Row key={`${e.id}-${e.kind}`} entry={e} onOpen={onOpen} />
      ))}
    </ul>
  );
}

export function CalendarView({ view, days, month, today, anchor, entries, canCreate, projects, clients, members, workspaceId, selfOnly }: {
  view: View;
  days: string[];
  /** YYYY-MM being shown; days outside it are muted. */
  month: string;
  today: string;
  anchor: string;
  entries: Record<string, CalendarEntry[]>;
  canCreate: boolean;
  projects: ProjectOption[];
  clients?: { id: string; name: string }[];
  members: MemberOption[];
  workspaceId: string;
  selfOnly: { userId: string } | null;
}) {
  const [createFor, setCreateFor] = useState<string | null>(null);
  const [detail, setDetail] = useState<CalendarEntry | null>(null);
  const [openDay, setOpenDay] = useState<string | null>(null);
  // Phone month view: the day whose tasks are listed under the grid.
  const [picked, setPicked] = useState(days.includes(today) && today.startsWith(month) ? today : anchor);
  const on = (day: string) => entries[day] ?? [];
  const open = (e: CalendarEntry) => {
    setOpenDay(null);
    setDetail(e);
  };
  const create = (day: string) => {
    setOpenDay(null);
    setCreateFor(day);
  };

  const dayNumber = (day: string, className?: string) => (
    <span className={cn("inline-flex size-7 items-center justify-center rounded-full text-sm tabular-nums", day === today && "bg-primary font-semibold text-primary-foreground", className)}>
      {Number(day.slice(8))}
      {day === today ? <span className="sr-only"> (today)</span> : null}
    </span>
  );
  const addButton = (day: string, always = false) =>
    canCreate ? (
      <button
        type="button"
        onClick={() => create(day)}
        aria-label={`Add a task on ${formatDate(day)}`}
        className={cn("inline-flex size-7 items-center justify-center rounded-md text-muted-foreground hover:bg-accent hover:text-foreground focus-visible:opacity-100", !always && "opacity-0 group-hover:opacity-100")}
      >
        <Plus className="size-4" aria-hidden="true" />
      </button>
    ) : null;

  const cell = (day: string) => {
    const list = on(day);
    const limit = view === "month" ? 3 : 12;
    // Never "+1 more": the line it takes can show that task instead.
    const shown = list.length > limit + 1 ? list.slice(0, limit) : list;
    return (
      <div
        key={day}
        className={cn(
          "group flex min-w-0 flex-col gap-1 border-t border-l p-1.5 [&:nth-child(7n+1)]:border-l-0",
          view === "month" ? "min-h-32" : "min-h-96",
          view === "month" && !day.startsWith(month) && "bg-muted/30 text-muted-foreground",
          day === today && "bg-primary/5",
        )}
      >
        <div className="flex items-center justify-between">
          <button type="button" onClick={() => setOpenDay(day)} aria-label={`${longDay(day)}, ${list.length} task${list.length === 1 ? "" : "s"}`} className="rounded-full hover:bg-accent">
            {dayNumber(day)}
          </button>
          {addButton(day)}
        </div>
        {shown.map((e) => (
          <Chip key={`${e.id}-${e.kind}`} entry={e} onOpen={open} roomy={view === "week"} />
        ))}
        {list.length > shown.length ? (
          <button type="button" onClick={() => setOpenDay(day)} className="rounded-md px-1.5 py-0.5 text-left text-xs font-medium text-primary hover:underline">
            +{list.length - shown.length} more
          </button>
        ) : null}
      </div>
    );
  };

  const listCard = (day: string, heading: string, empty?: string) => (
    <section key={day} className={cn("rounded-xl border bg-card p-2", day === today && "border-primary/50")}>
      <div className="flex items-center justify-between px-2 pt-1">
        <h3 className="text-sm font-semibold">
          {heading}
          {day === today ? <span className="ml-2 rounded-full bg-primary px-2 py-0.5 text-xs font-medium text-primary-foreground">Today</span> : null}
        </h3>
        {addButton(day, true)}
      </div>
      <DayList entries={on(day)} onOpen={open} empty={empty} />
    </section>
  );

  return (
    <>
      {view === "day" ? (
        listCard(days[0]!, `${on(days[0]!).length} task${on(days[0]!).length === 1 ? "" : "s"}`, "Nothing on this day.")
      ) : (
        <>
          {/* Tablet and desktop: a real grid whose columns never exceed the page. */}
          <div className="hidden overflow-hidden rounded-xl border bg-card md:block">
            <div className="grid grid-cols-7 bg-muted/40">
              {WEEKDAYS.map((d) => (
                <div key={d} className="px-2.5 py-2 text-xs font-medium text-muted-foreground">{d}</div>
              ))}
            </div>
            <div className="grid grid-cols-[repeat(7,minmax(0,1fr))]">{days.map(cell)}</div>
          </div>

          {/* Phone: a compact month to pick a day from, or the week as a list. */}
          <div className="grid grid-cols-1 gap-3 md:hidden">
            {view === "month" ? (
              <>
                <div className="rounded-xl border bg-card p-2">
                  <div className="grid grid-cols-7 text-center text-xs font-medium text-muted-foreground">
                    {WEEKDAYS.map((d) => <span key={d} className="py-1">{d.slice(0, 1)}<span className="sr-only">{d.slice(1)}</span></span>)}
                  </div>
                  <div className="grid grid-cols-7">
                    {days.map((day) => (
                      <button
                        key={day}
                        type="button"
                        aria-pressed={picked === day}
                        aria-label={`${longDay(day)}, ${on(day).length} task${on(day).length === 1 ? "" : "s"}`}
                        onClick={() => setPicked(day)}
                        className={cn("flex min-h-12 flex-col items-center gap-0.5 rounded-lg pt-1", picked === day && "bg-accent", !day.startsWith(month) && "text-muted-foreground/60")}
                      >
                        {dayNumber(day)}
                        <span className="flex h-1.5 gap-0.5" aria-hidden="true">
                          {on(day).slice(0, 3).map((e) => <span key={`${e.id}-${e.kind}`} className={cn("size-1.5 rounded-full", tone(e).dot)} />)}
                        </span>
                      </button>
                    ))}
                  </div>
                </div>
                {listCard(picked, longDay(picked).replace(/, \d{4}$/, ""))}
              </>
            ) : (
              days.map((d) => listCard(d, `${weekdayName(d)} ${formatDate(d)}`, "Nothing planned."))
            )}
          </div>
        </>
      )}

      <p className="mt-3 flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-muted-foreground">
        {([["bg-blue-500", "Scheduled"], ["bg-amber-500", "Due"], ["bg-red-500", "Overdue"], ["bg-muted-foreground/50", "Finished"]] as const).map(([dot, label]) => (
          <span key={label} className="flex items-center gap-1.5"><span className={cn("size-2 rounded-full", dot)} aria-hidden="true" /> {label}</span>
        ))}
      </p>

      <Dialog open={openDay !== null} onOpenChange={(o) => !o && setOpenDay(null)}>
        <DialogContent className="max-h-[85vh] grid-cols-1 overflow-y-auto sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>{openDay ? longDay(openDay) : ""}</DialogTitle>
            <DialogDescription>{openDay ? `${on(openDay).length} task${on(openDay).length === 1 ? "" : "s"}` : ""}</DialogDescription>
          </DialogHeader>
          {openDay ? <DayList entries={on(openDay)} onOpen={open} /> : null}
          {openDay && canCreate ? (
            <DialogFooter>
              <Button type="button" onClick={() => create(openDay)}><Plus aria-hidden="true" /> Add task</Button>
            </DialogFooter>
          ) : null}
        </DialogContent>
      </Dialog>

      <Dialog open={detail !== null} onOpenChange={(o) => !o && setDetail(null)}>
        <DialogContent className="grid-cols-1 sm:max-w-md">
          {detail ? (
            <>
              <DialogHeader>
                <DialogTitle className="pr-6 break-words">{detail.title}</DialogTitle>
                <DialogDescription>{detail.where || "Internal"}</DialogDescription>
              </DialogHeader>
              <div className="flex flex-wrap gap-2">
                <StatusBadge status={detail.status} />
                <PriorityBadge priority={detail.priority} />
              </div>
              <dl className="grid grid-cols-[7rem_1fr] gap-y-2 text-sm">
                <dt className="text-muted-foreground">Scheduled</dt>
                <dd>{detail.scheduledDate ? `${formatDate(detail.scheduledDate)}${detail.scheduledTime ? `, ${formatClockTime(detail.scheduledTime)}` : ""}` : "Not scheduled"}</dd>
                <dt className="text-muted-foreground">Due</dt>
                <dd className={cn(detail.overdue && "font-medium text-danger-foreground")}>{detail.dueDate ? `${formatDate(detail.dueDate)}${detail.overdue ? " (overdue)" : ""}` : "No due date"}</dd>
                <dt className="text-muted-foreground">Assigned to</dt>
                <dd className="break-words">{detail.assignees || "Nobody"}</dd>
              </dl>
              <DialogFooter>
                <Link href={`/tasks/${detail.id}`} className={buttonVariants({})}>Open task</Link>
              </DialogFooter>
            </>
          ) : null}
        </DialogContent>
      </Dialog>

      {createFor ? (
        <TaskFormDialog
          mode="create"
          open
          onOpenChange={(o) => !o && setCreateFor(null)}
          projects={projects}
          clients={clients}
          members={members}
          workspaceId={workspaceId}
          selfOnly={selfOnly}
          defaultScheduledDate={createFor}
          allowRecurring={!selfOnly}
        />
      ) : null}
    </>
  );
}
