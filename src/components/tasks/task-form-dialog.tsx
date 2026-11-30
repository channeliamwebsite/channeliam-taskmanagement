"use client";

import { ChevronRight, Loader2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { useEffect, useState, useTransition, type FormEvent } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect } from "@/components/ui/native-select";
import { Textarea } from "@/components/ui/textarea";
import { createTask, getParentTaskOptions, updateTask } from "@/lib/actions/tasks";
import { createRecurringSchedule } from "@/lib/actions/recurring-schedules";
import {
  PRIORITIES,
  PRIORITY_LABELS,
  RECURRENCE_TYPES,
  RECURRENCE_TYPE_LABELS,
  TASK_STATUSES,
  TASK_STATUS_LABELS,
  TEAM_OPTIONS,
  formatDateTime,
  formatTargetHours,
  priorityTarget,
  startOfDayInTimeZone,
  todayISO,
  type Priority,
  type RecurrenceType,
  type TaskStatus,
  type TaskType,
} from "@/lib/domain";
import { parseSubtaskTitles } from "@/lib/subtask-titles";
import { cn } from "@/lib/utils";

import { AssigneePicker, type MemberOption } from "./assignee-picker";

export type ProjectOption = {
  id: string;
  name: string;
  clientId?: string | null;
  clientName?: string | null;
  /** The workspace's General project (used when no project is chosen). */
  isDefault?: boolean;
};

export type TaskFormValues = {
  title: string;
  description: string;
  status: TaskStatus;
  priority: Priority;
  startDate: string;
  scheduledDate: string;
  dueDate: string;
  parentTaskId: string;
  /** Not shown in the form; preserved as-is on edit. */
  taskType?: TaskType;
  estimatedHours?: string;
};

type Props = {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  members: MemberOption[];
} & (
  | {
      mode: "create";
      workspaceId?: string;
      projects: ProjectOption[];
      /** Every client of the workspace, including ones without projects yet. */
      clients?: { id: string; name: string }[];
      defaultProjectId?: string;
      defaultScheduledDate?: string;
      parentTask?: { id: string; title: string; projectId: string } | null;
      /** Individuals: the task is always assigned to this user only. */
      selfOnly?: { userId: string } | null;
      /** Admin/Operational Manager only (role permissions): offers the Recurrence field below, creating through the existing recurring-schedule server action instead of createTask. */
      allowRecurring?: boolean;
    }
  | {
      mode: "edit";
      taskId: string;
      initial: TaskFormValues;
      parentCandidates: { id: string; title: string }[];
    }
);

const EMPTY: TaskFormValues = {
  title: "",
  description: "",
  status: "TODO",
  priority: "MEDIUM",
  startDate: "",
  scheduledDate: "",
  dueDate: "",
  parentTaskId: "",
};

const NO_CLIENT = "__none__";
/** Project select value meaning "use the workspace's General project". */
const GENERAL = "";

/** "Does not repeat" plus the recurring_schedules recurrence types, minus ONE_TIME (that's just an ordinary task). */
const REPEAT_OPTIONS = ["NONE", ...RECURRENCE_TYPES.filter((t) => t !== "ONE_TIME")] as const;
type RepeatOption = (typeof REPEAT_OPTIONS)[number];
const REPEAT_LABELS: Record<RepeatOption, string> = { NONE: "Does not repeat", ...RECURRENCE_TYPE_LABELS };
const CUSTOM_DAYS: { value: number; label: string }[] = [
  { value: 1, label: "Mon" },
  { value: 2, label: "Tue" },
  { value: 3, label: "Wed" },
  { value: 4, label: "Thu" },
  { value: 5, label: "Fri" },
  { value: 6, label: "Sat" },
  { value: 7, label: "Sun" },
];

/** ISO day-of-week (1=Monday..7=Sunday) of a YYYY-MM-DD date, matching the database's extract(isodow from ...). */
function isoDayOfWeek(dateIso: string): number {
  const jsDay = new Date(`${dateIso}T00:00:00Z`).getUTCDay(); // 0=Sunday..6=Saturday
  return jsDay === 0 ? 7 : jsDay;
}

export function TaskFormDialog(props: Props) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const initialValues =
    props.mode === "edit"
      ? props.initial
      : { ...EMPTY, startDate: props.defaultScheduledDate ?? todayISO(), scheduledDate: props.defaultScheduledDate ?? "" };
  const [department, setDepartment] = useState("");
  const [values, setValues] = useState<TaskFormValues>(initialValues);

  const isCreate = props.mode === "create";
  const projects = props.mode === "create" ? props.projects : [];
  const selfOnly = props.mode === "create" ? (props.selfOnly ?? null) : null;
  const generalProject = projects.find((p) => p.isDefault);
  const presetProject = props.mode === "create" ? (props.parentTask?.projectId ?? props.defaultProjectId ?? "") : "";
  const initialProject = presetProject && presetProject !== generalProject?.id ? presetProject : GENERAL;
  const [projectId, setProjectId] = useState(initialProject);
  const [clientFilter, setClientFilter] = useState(
    () => projects.find((p) => p.id === initialProject)?.clientId ?? "",
  );
  // Admins (who assign work) always see Client and Project; for an
  // individual's own task they stay behind "More options" with parent/status.
  const showClientProject = !selfOnly && projects.length > 0;
  const [showMore, setShowMore] = useState(initialProject !== GENERAL);
  const [parentOptions, setParentOptions] = useState<{ id: string; title: string }[]>([]);
  const [assignees, setAssignees] = useState<string[]>([]);
  const [primaryId, setPrimaryId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [conflict, setConflict] = useState(false);
  // New task with subtasks: the parent once created (so a retry never repeats
  // it), the subtask titles still to create, and the ones that failed.
  const [created, setCreated] = useState<{ id: string; title: string } | null>(null);
  const [subtaskText, setSubtaskText] = useState("");
  const [failed, setFailed] = useState<{ title: string; error: string }[]>([]);
  const [repeat, setRepeat] = useState<RepeatOption>("NONE");
  const [customDays, setCustomDays] = useState<number[]>([]);
  const [recurrenceEnd, setRecurrenceEnd] = useState("");
  const [scheduledTime, setScheduledTime] = useState("09:00");
  // Recurring schedules are never subtasks and have no parent/project history
  // of their own yet; offering the field there would be misleading.
  const canRepeat = props.mode === "create" && !props.parentTask && !selfOnly && Boolean(props.allowRecurring) && Boolean(props.workspaceId);
  const repeating = canRepeat && repeat !== "NONE";

  const clientMap = new Map<string, string>();
  for (const c of (props.mode === "create" && props.clients) || []) clientMap.set(c.id, c.name);
  for (const p of projects) if (p.clientId && p.clientName && !clientMap.has(p.clientId)) clientMap.set(p.clientId, p.clientName);
  const clients = [...clientMap.entries()].sort((a, b) => a[1].localeCompare(b[1]));
  // A specific client: its own projects only (the General project belongs to no client).
  const clientChosen = clientFilter !== "" && clientFilter !== NO_CLIENT;
  const otherProjects = projects.filter((p) => !p.isDefault);
  const hasUnclientedProjects = otherProjects.some((p) => !p.clientId);
  const visibleProjects = otherProjects.filter(
    (p) => !clientFilter || (clientFilter === NO_CLIENT ? !p.clientId : p.clientId === clientFilter),
  );
  const effectiveProjectId = projectId || generalProject?.id || "";

  // Parent-task choices for the chosen project (admins, create mode, when expanded).
  const loadParents = props.mode === "create" && !props.parentTask && props.open && (showMore || showClientProject);
  useEffect(() => {
    if (!loadParents || !effectiveProjectId) return;
    let cancelled = false;
    getParentTaskOptions(effectiveProjectId).then((r) => {
      if (!cancelled) setParentOptions(r.ok ? r.data : []);
    });
    return () => {
      cancelled = true;
    };
  }, [loadParents, effectiveProjectId]);

  const set = <K extends keyof TaskFormValues>(key: K, value: TaskFormValues[K]) =>
    setValues((v) => ({ ...v, [key]: value }));

  const clientProjectFields = (
    <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
      <div className="grid gap-1.5">
        <Label htmlFor="task-client">Client</Label>
        <NativeSelect
          id="task-client"
          value={clientFilter}
          onChange={(e) => {
            const next = e.target.value;
            setClientFilter(next);
            // A client with exactly one project: preselect it.
            const own = otherProjects.filter((p) => p.clientId === next);
            setProjectId(own.length === 1 ? own[0]!.id : GENERAL);
            set("parentTaskId", "");
          }}
        >
          <option value="">All clients</option>
          {clients.map(([id, name]) => (
            <option key={id} value={id}>
              {name}
            </option>
          ))}
          {hasUnclientedProjects ? <option value={NO_CLIENT}>Internal / no client</option> : null}
        </NativeSelect>
      </div>
      <div className="grid gap-1.5">
        <Label htmlFor="task-project">Project</Label>
        <NativeSelect
          id="task-project"
          value={projectId}
          onChange={(e) => {
            setProjectId(e.target.value);
            set("parentTaskId", "");
          }}
        >
          {clientChosen ? (
            <option value={GENERAL} disabled>
              {visibleProjects.length ? "Select a project" : "No projects for this client"}
            </option>
          ) : (
            <option value={GENERAL}>{generalProject?.name ?? "General"} (default)</option>
          )}
          {visibleProjects.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name}
            </option>
          ))}
        </NativeSelect>
      </div>
    </div>
  );

  function reset() {
    setValues(initialValues);
    setAssignees([]);
    setPrimaryId(null);
    setError(null);
    setConflict(false);
    setCreated(null);
    setSubtaskText("");
    setFailed([]);
    setRepeat("NONE");
    setCustomDays([]);
    setRecurrenceEnd("");
    setScheduledTime("09:00");
  }

  // Subtasks can be added when creating a main task (not when the new task is itself a subtask, and not for a recurring schedule).
  const subtasksAllowed = isCreate && !props.parentTask && !values.parentTaskId && !repeating;

  function onSubmit(event: FormEvent) {
    event.preventDefault();
    setError(null);
    setConflict(false);
    if (!values.title.trim()) return setError("Title is required.");
    if (values.startDate && values.dueDate && values.dueDate < values.startDate) {
      return setError("Due date cannot be before the start date.");
    }
    if (repeating && !values.startDate) return setError("Start date is required for a recurring task.");
    if (repeating && repeat === "CUSTOM_WEEKDAYS" && customDays.length === 0) {
      return setError("Choose at least one day of the week.");
    }

    startTransition(async () => {
      if (repeating) {
        // canRepeat already requires !selfOnly, so this is always an
        // admin/operational-manager flow with an explicit assignee picker.
        if (assignees.length === 0) return setError("Assign at least one person.");
        // Independent task occurrences, not a second standalone task: this
        // creates only a recurring_schedules row (migration 054's generator
        // turns it into one task per scheduled day going forward). No
        // createTask call happens on this branch.
        const result = await createRecurringSchedule({
          workspaceId: props.workspaceId!,
          projectId: effectiveProjectId || null,
          title: values.title,
          description: values.description || null,
          priority: values.priority,
          recurrenceType: repeat as RecurrenceType,
          daysOfWeek: repeat === "CUSTOM_WEEKDAYS" ? customDays : repeat === "WEEKLY" ? [isoDayOfWeek(values.startDate)] : null,
          startDate: values.startDate,
          endDate: recurrenceEnd || null,
          scheduledTime,
          assigneeIds: assignees,
          primaryAssigneeId: primaryId,
        });
        if (!result.ok) return setError(result.error);
        toast.success("Recurring schedule created");
        router.refresh();
        props.onOpenChange(false);
        reset();
        return;
      }
      if (props.mode === "create") {
        if (!selfOnly && assignees.length === 0) return setError("Assign at least one person.");
        if (!created && !props.parentTask && clientChosen && !visibleProjects.some((p) => p.id === projectId)) {
          return setError(
            visibleProjects.length ? "Choose one of this client's projects." : "This client has no projects yet. Create a project for it first.",
          );
        }
        // Subtasks use the same project, workspace, assignees and priority as
        // their parent, and the same createTask action (same validation and
        // permission rules). The parent is created once: after a partial
        // failure, Save retries only the subtasks still listed.
        const base = {
          projectId: props.parentTask?.projectId ?? (projectId || null),
          workspaceId: props.workspaceId ?? null,
          priority: values.priority,
          assigneeIds: selfOnly ? [selfOnly.userId] : assignees,
          primaryAssigneeId: selfOnly ? selfOnly.userId : primaryId,
        };
        let parent = created;
        if (!parent) {
          const result = await createTask({
            ...base,
            parentTaskId: props.parentTask?.id ?? (values.parentTaskId || null),
            title: values.title,
            description: values.description,
            status: values.status,
            startDate: values.startDate || null,
            scheduledDate: values.scheduledDate || null,
            dueDate: values.dueDate || null,
          });
          if (!result.ok) return setError(result.error);
          parent = { id: result.data.id, title: values.title.trim() };
          setCreated(parent);
        }

        const remaining: { title: string; error: string }[] = [];
        let made = 0;
        for (const title of subtasksAllowed ? parseSubtaskTitles(subtaskText) : []) {
          // Same dates as the parent, so subtasks join the same day's plan (My Day,
          // morning snapshot, evening report) instead of "Not yet scheduled".
          const r = await createTask({
            ...base,
            parentTaskId: parent.id,
            title,
            startDate: values.startDate || null,
            scheduledDate: values.scheduledDate || null,
            dueDate: values.dueDate || null,
          });
          if (r.ok) made += 1;
          else remaining.push({ title, error: r.error });
        }
        const openId = parent.id;
        if (remaining.length) {
          // Keep the dialog open with only the failed subtasks; nothing created is lost or repeated.
          setSubtaskText(remaining.map((f) => f.title).join("\n"));
          setFailed(remaining);
          router.refresh();
          return setError(
            `“${parent.title}” was created${made ? ` with ${made} subtask${made === 1 ? "" : "s"}` : ""}, but ${remaining.length} subtask${remaining.length === 1 ? "" : "s"} could not be created. Fix or remove them below and save again, or close.`,
          );
        }
        const what = props.parentTask || values.parentTaskId ? "Subtask created" : "Task created";
        toast.success(made ? `${what} with ${made} subtask${made === 1 ? "" : "s"}` : what, {
          action: { label: "Open", onClick: () => router.push(`/tasks/${openId}`) },
        });
        props.onOpenChange(false);
        reset();
      } else {
        const toInput = (v: TaskFormValues) => ({
          title: v.title,
          description: v.description,
          status: v.status,
          priority: v.priority,
          taskType: v.taskType,
          startDate: v.startDate || null,
          scheduledDate: v.scheduledDate || null,
          dueDate: v.dueDate || null,
          estimatedHours: v.estimatedHours || null,
          parentTaskId: v.parentTaskId || null,
        });
        // The values the form opened with let the server save only what was changed here.
        const result = await updateTask(props.taskId, toInput(values), toInput(props.initial));
        if (!result.ok) {
          setConflict(result.code === "CONFLICT");
          return setError(result.error);
        }
        toast.success("Task updated");
        props.onOpenChange(false);
      }
    });
  }

  const title =
    props.mode === "edit" ? "Edit task" : props.parentTask ? `New subtask of “${props.parentTask.title}”` : "New task";

  const priorityField = (
    <div className="grid gap-1.5">
      <Label htmlFor="task-priority">Priority</Label>
      <NativeSelect id="task-priority" value={values.priority} onChange={(e) => set("priority", e.target.value as Priority)}>
        {PRIORITIES.map((p) => (
          <option key={p} value={p}>
            {PRIORITY_LABELS[p]}
          </option>
        ))}
      </NativeSelect>
    </div>
  );
  const statusField = (
    <div className="grid gap-1.5">
      <Label htmlFor="task-status">Status</Label>
      <NativeSelect id="task-status" value={values.status} onChange={(e) => set("status", e.target.value as TaskStatus)}>
        {TASK_STATUSES.map((s) => (
          <option key={s} value={s}>
            {TASK_STATUS_LABELS[s]}
          </option>
        ))}
      </NativeSelect>
    </div>
  );
  const startField = (
    <div className="grid gap-1.5">
      <Label htmlFor="task-start">Start date{isCreate ? <span className="text-xs text-muted-foreground"> (optional)</span> : null}</Label>
      <Input id="task-start" type="date" value={values.startDate} onChange={(e) => set("startDate", e.target.value)} className="h-9" />
    </div>
  );
  // Priority target anchored on the scheduled start date (start of that day)
  // -- recalculates live as the start date or priority changes. Falls back
  // to "now" when no start date is set yet (existing behaviour, unchanged).
  // Informational; never overwrites the due date.
  const target = isCreate ? priorityTarget(values.startDate ? startOfDayInTimeZone(values.startDate) : new Date(), values.priority) : null;
  const targetDate = target ? todayISO(target) : null;
  const departments = [
    ...new Set([...TEAM_OPTIONS, ...props.members.map((m) => m.team).filter((t): t is string => Boolean(t))]),
  ];
  const pickerMembers = department ? props.members.filter((m) => (m.team ?? "") === department) : props.members;

  const scheduledField = (
    <div className="grid gap-1.5">
      <Label htmlFor="task-scheduled">{isCreate ? "Plan for (defaults to start date)" : "Scheduled for"}</Label>
      <Input id="task-scheduled" type="date" value={values.scheduledDate} onChange={(e) => set("scheduledDate", e.target.value)} className="h-9" />
    </div>
  );
  const dueField = (
    <div className="grid gap-1.5">
      <Label htmlFor="task-due">Due date{isCreate ? <span className="text-xs text-muted-foreground"> (optional)</span> : null}</Label>
      <Input id="task-due" type="date" value={values.dueDate} onChange={(e) => set("dueDate", e.target.value)} className="h-9" />
    </div>
  );
  const descriptionField = (
    <div className="grid gap-1.5">
      <Label htmlFor="task-description">Description</Label>
      <Textarea id="task-description" value={values.description} onChange={(e) => set("description", e.target.value)} rows={3} maxLength={20000} />
    </div>
  );

  return (
    <Dialog
      open={props.open}
      onOpenChange={(open) => {
        props.onOpenChange(open);
        if (!open && props.mode === "create") reset();
      }}
    >
      <DialogContent className="max-h-[92svh] overflow-y-auto sm:max-w-xl">
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          <DialogDescription>
            {isCreate
              ? selfOnly
                ? "Add a task for yourself. Optionally pick a client/project or make it a subtask of one of your tasks."
                : "Title, priority and at least one assignee are required. Without a due date the priority target applies."
              : "Update the task details."}
          </DialogDescription>
        </DialogHeader>

        <form onSubmit={onSubmit} className="grid gap-3.5" noValidate>
          {error ? (
            <div role="alert" className="grid gap-2 rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">
              <p>{error}</p>
              {conflict ? (
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  className="w-fit"
                  onClick={() => {
                    // Close and refresh: reopening Edit loads the latest saved values.
                    props.onOpenChange(false);
                    router.refresh();
                  }}
                >
                  Reload task
                </Button>
              ) : null}
            </div>
          ) : null}

          <div className="grid gap-1.5">
            <Label htmlFor="task-title">
              Title <span className="text-destructive">*</span>
            </Label>
            <Input
              id="task-title"
              value={values.title}
              onChange={(e) => set("title", e.target.value)}
              maxLength={500}
              required
              autoFocus
              className="h-9"
            />
          </div>

          {props.mode === "create" && !props.parentTask && showClientProject ? clientProjectFields : null}

          {props.mode === "create" ? (
            selfOnly ? (
              <p className="text-sm text-muted-foreground">Assigned to you.</p>
            ) : (
              <div className="grid gap-1.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="text-sm font-medium">
                    Assignees <span className="text-destructive">*</span>
                  </span>
                  <NativeSelect
                    aria-label="Filter assignees by department"
                    value={department}
                    onChange={(e) => setDepartment(e.target.value)}
                    className="w-52"
                  >
                    <option value="">All departments</option>
                    {departments.map((d) => (
                      <option key={d} value={d}>
                        {d}
                      </option>
                    ))}
                  </NativeSelect>
                </div>
                <AssigneePicker
                  members={pickerMembers}
                  selected={assignees}
                  primaryId={primaryId}
                  disabled={pending}
                  onChange={(ids, primary) => {
                    setAssignees(ids);
                    setPrimaryId(primary);
                  }}
                />
              </div>
            )
          ) : null}

          {props.mode === "create" ? (
            <>
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                {startField}
                {dueField}
                {priorityField}
              </div>

              {canRepeat ? (
                <div className="grid gap-3 rounded-lg border border-border/70 p-3">
                  <div className="grid gap-1.5">
                    <Label htmlFor="task-repeat">Repeat task</Label>
                    <NativeSelect id="task-repeat" value={repeat} onChange={(e) => setRepeat(e.target.value as RepeatOption)}>
                      {REPEAT_OPTIONS.map((r) => (
                        <option key={r} value={r}>
                          {REPEAT_LABELS[r]}
                        </option>
                      ))}
                    </NativeSelect>
                  </div>
                  {repeating ? (
                    <>
                      {repeat === "CUSTOM_WEEKDAYS" ? (
                        <div className="grid gap-1.5">
                          <span className="text-sm font-medium">
                            Days of the week <span className="text-destructive">*</span>
                          </span>
                          <div className="flex flex-wrap gap-1.5">
                            {CUSTOM_DAYS.map((d) => (
                              <button
                                key={d.value}
                                type="button"
                                onClick={() => setCustomDays((prev) => (prev.includes(d.value) ? prev.filter((x) => x !== d.value) : [...prev, d.value].sort()))}
                                aria-pressed={customDays.includes(d.value)}
                                className={cn(
                                  "h-8 rounded-full border px-3 text-xs font-medium transition-colors",
                                  customDays.includes(d.value)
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
                      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                        <div className="grid gap-1.5">
                          <Label htmlFor="task-repeat-time">
                            Scheduled time <span className="text-destructive">*</span>
                          </Label>
                          <Input id="task-repeat-time" type="time" value={scheduledTime} onChange={(e) => setScheduledTime(e.target.value)} className="h-9" required />
                        </div>
                        <div className="grid gap-1.5">
                          <Label htmlFor="task-repeat-end">Ends <span className="text-xs text-muted-foreground">(optional)</span></Label>
                          <Input id="task-repeat-end" type="date" value={recurrenceEnd} onChange={(e) => setRecurrenceEnd(e.target.value)} className="h-9" min={values.startDate || undefined} />
                        </div>
                      </div>
                      <p className="text-xs text-muted-foreground">
                        Creates an independent task for each scheduled day, starting from the start date above. Completing one occurrence never affects another. Subtasks and a parent task aren&apos;t available for a recurring task.
                      </p>
                    </>
                  ) : null}
                </div>
              ) : null}

              {target ? (
                <p className="-mt-1.5 flex flex-wrap items-center gap-x-2 text-xs text-muted-foreground">
                  <span>
                    {PRIORITY_LABELS[values.priority]} target: within {formatTargetHours(values.priority)} of{" "}
                    {values.startDate ? "the scheduled start date" : "assignment"} — by{" "}
                    <span className="font-medium text-foreground">{formatDateTime(target.toISOString())} IST</span>
                    {values.startDate ? "." : " if assigned now."}
                  </span>
                  {targetDate && values.dueDate !== targetDate ? (
                    <button type="button" className="underline hover:text-foreground" onClick={() => set("dueDate", targetDate)}>
                      Use target date as due date
                    </button>
                  ) : null}
                </p>
              ) : null}
              {descriptionField}

              {subtasksAllowed ? (
                <div className="grid gap-1.5">
                  <Label htmlFor="task-subtasks">Subtasks (optional, one per line)</Label>
                  <Textarea
                    id="task-subtasks"
                    value={subtaskText}
                    onChange={(e) => setSubtaskText(e.target.value)}
                    rows={3}
                    placeholder={"Draft\nReview\nPublish"}
                  />
                  <p className="text-xs text-muted-foreground">
                    Created under this task with the same project, assignees and priority. Edit them later on the task page.
                  </p>
                  {failed.length ? (
                    <ul className="grid gap-0.5 text-xs text-destructive">
                      {failed.map((f) => (
                        <li key={f.title}>
                          “{f.title}”: {f.error}
                        </li>
                      ))}
                    </ul>
                  ) : null}
                </div>
              ) : null}

              {!props.parentTask && !created ? (
                <div className="grid gap-3">
                  <button
                    type="button"
                    onClick={() => setShowMore((v) => !v)}
                    className="inline-flex w-fit items-center gap-1 text-sm text-muted-foreground hover:text-foreground"
                    aria-expanded={showMore}
                  >
                    <ChevronRight className={cn("size-3.5 transition-transform", showMore && "rotate-90")} aria-hidden="true" />
                    More options
                    <span className="text-xs">
                      ({projectId ? projects.find((p) => p.id === projectId)?.name : (generalProject?.name ?? "General")})
                    </span>
                  </button>
                  {showMore ? (
                    <>
                      {showClientProject ? null : clientProjectFields}
                      {parentOptions.length && !repeating ? (
                        <div className="grid gap-1.5">
                          <Label htmlFor="task-parent-create">Parent task (optional)</Label>
                          <NativeSelect id="task-parent-create" value={values.parentTaskId} onChange={(e) => set("parentTaskId", e.target.value)}>
                            <option value="">None (main task)</option>
                            {parentOptions.map((p) => (
                              <option key={p.id} value={p.id}>
                                {p.title}
                              </option>
                            ))}
                          </NativeSelect>
                        </div>
                      ) : null}
                      {repeating ? null : (
                        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                          {statusField}
                          {scheduledField}
                        </div>
                      )}
                    </>
                  ) : null}
                </div>
              ) : null}
            </>
          ) : (
            <>
              <div className="grid gap-1.5">
                <Label htmlFor="task-parent">Parent task</Label>
                <NativeSelect id="task-parent" value={values.parentTaskId} onChange={(e) => set("parentTaskId", e.target.value)}>
                  <option value="">None (main task)</option>
                  {props.parentCandidates.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.title}
                    </option>
                  ))}
                </NativeSelect>
              </div>
              {descriptionField}
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                {priorityField}
                {statusField}
              </div>
              <div className="grid grid-cols-1 gap-3 sm:grid-cols-3">
                {startField}
                {scheduledField}
                {dueField}
              </div>
            </>
          )}

          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => props.onOpenChange(false)} disabled={pending}>
              Cancel
            </Button>
            <Button type="submit" disabled={pending}>
              {pending ? <Loader2 className="animate-spin" aria-hidden="true" /> : null}
              {isCreate ? (repeating ? "Create recurring schedule" : created ? "Create remaining subtasks" : "Create task") : "Save changes"}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
