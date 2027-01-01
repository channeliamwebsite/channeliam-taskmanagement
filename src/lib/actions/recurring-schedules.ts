"use server";

import { refresh } from "@/lib/refresh-all";

import {
  isPriority,
  isRecurrenceType,
  isRecurringScheduleStatus,
  isTaskType,
  type Priority,
  type RecurrenceType,
  type RecurringScheduleStatus,
  type TaskType,
} from "@/lib/domain";

import {
  cleanText,
  dbError,
  fail,
  getActor,
  isUuid,
  ok,
  parseDate,
  parseTime,
  resolveDefaultProjectId,
  validateAssignees,
  type ActionResult,
} from "./shared";

export type RecurringScheduleInput = {
  workspaceId: string;
  /** Optional: defaults to the workspace's General project, same rule createTask uses. */
  projectId?: string | null;
  title: string;
  description?: string | null;
  priority?: Priority | null;
  taskType?: TaskType;
  recurrenceType: RecurrenceType;
  /** ISO day-of-week, 1=Monday..7=Sunday. Required for WEEKLY/CUSTOM_WEEKDAYS only. */
  daysOfWeek?: number[] | null;
  /** 1-31. Required for MONTHLY only; a month without that date uses its last day. */
  dayOfMonth?: number | null;
  startDate: string;
  endDate?: string | null;
  /** "HH:MM" or "HH:MM:SS", 24-hour, in the workspace's own timezone. */
  scheduledTime: string;
  assigneeIds: string[];
  primaryAssigneeId?: string | null;
};

type ValidatedFields = {
  title: string;
  description: string | null;
  priority: Priority | null;
  task_type: TaskType;
  recurrence_type: RecurrenceType;
  days_of_week: number[] | null;
  day_of_month: number | null;
  start_date: string;
  end_date: string | null;
  scheduled_time: string;
};

const DAYS_REQUIRED: readonly RecurrenceType[] = ["WEEKLY", "CUSTOM_WEEKDAYS"];

function validateDaysOfWeek(recurrenceType: RecurrenceType, value: unknown): ActionResult<number[] | null> {
  const needsDays = DAYS_REQUIRED.includes(recurrenceType);
  if (value === null || value === undefined) {
    return needsDays ? fail("Choose at least one day of the week.") : ok(null);
  }
  if (!needsDays) return fail("Days of the week only apply to Weekly or Custom weekdays.");
  if (!Array.isArray(value) || value.length === 0) return fail("Choose at least one day of the week.");
  const days = [...new Set(value.map(Number))];
  if (days.some((d) => !Number.isInteger(d) || d < 1 || d > 7)) return fail("Days must be between 1 (Monday) and 7 (Sunday).");
  return ok(days);
}

function validateFields(input: RecurringScheduleInput): ActionResult<ValidatedFields> {
  const title = cleanText(input.title, 500);
  if (!title) return fail("Title is required.");

  const priority = input.priority ?? null;
  const taskType = input.taskType ?? "TASK";
  if ((priority !== null && !isPriority(priority)) || !isTaskType(taskType)) return fail("Invalid priority or task type.");
  if (!isRecurrenceType(input.recurrenceType)) return fail("Invalid recurrence type.");

  const days = validateDaysOfWeek(input.recurrenceType, input.daysOfWeek);
  if (!days.ok) return days;
  const dayOfMonth = input.recurrenceType === "MONTHLY" ? Number(input.dayOfMonth) : null;
  if (dayOfMonth !== null && (!Number.isInteger(dayOfMonth) || dayOfMonth < 1 || dayOfMonth > 31)) {
    return fail("Choose a date between 1 and 31.");
  }

  const startDate = parseDate(input.startDate);
  const endDate = parseDate(input.endDate);
  if (!startDate) return fail("A start date is required.");
  if (endDate === undefined) return fail("Dates must be valid.");
  if (endDate && endDate < startDate) return fail("End date cannot be before the start date.");

  const scheduledTime = parseTime(input.scheduledTime);
  if (!scheduledTime) return fail("Scheduled time must be a valid 24-hour time (HH:MM).");

  return ok({
    title,
    description: cleanText(input.description, 20000),
    priority,
    task_type: taskType,
    recurrence_type: input.recurrenceType,
    days_of_week: days.data,
    day_of_month: dayOfMonth,
    start_date: startDate,
    end_date: endDate,
    scheduled_time: scheduledTime,
  });
}

/**
 * Creates a recurring schedule, then immediately generates its first
 * occurrence when today is a scheduled day (059, 077) instead of waiting for
 * the next cron run. The scheduled job registered in migration 054 (07:00 and
 * 09:00 IST since 077) keeps turning ACTIVE schedules into independent tasks rows going forward.
 * RLS enforces the same "may this caller create a task/project in this
 * workspace" rule createTask already uses -- see 054.
 */
export async function createRecurringSchedule(input: RecurringScheduleInput): Promise<ActionResult<{ id: string }>> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  const { supabase, userId } = actor;

  const fields = validateFields(input);
  if (!fields.ok) return fields;

  const assignees = validateAssignees(input.assigneeIds, input.primaryAssigneeId);
  if (!assignees.ok) return assignees;
  if (assignees.data.ids.length === 0) return fail("Assign at least one person.");

  if (!isUuid(input.workspaceId)) return fail("Choose a workspace.");
  let projectId = input.projectId || null;
  if (projectId !== null && !isUuid(projectId)) return fail("Invalid project.");
  if (projectId === null) {
    const general = await resolveDefaultProjectId(supabase, input.workspaceId);
    if (!general.ok) return general;
    projectId = general.data.id;
  }

  const { data, error } = await supabase
    .from("recurring_schedules")
    .insert({
      workspace_id: input.workspaceId,
      project_id: projectId,
      title: fields.data.title,
      description: fields.data.description,
      priority: fields.data.priority,
      task_type: fields.data.task_type,
      recurrence_type: fields.data.recurrence_type,
      days_of_week: fields.data.days_of_week,
      day_of_month: fields.data.day_of_month,
      start_date: fields.data.start_date,
      end_date: fields.data.end_date,
      scheduled_time: fields.data.scheduled_time,
      assignee_ids: assignees.data.ids,
      primary_assignee_id: assignees.data.primary,
      created_by: userId,
    })
    .select("id")
    .single();
  if (error || !data) return fail(dbError(error, "Could not create the recurring schedule."));

  // Best-effort: the schedule exists either way, and the next
  // cron run (077) picks it up if this fails for any reason.
  const { error: firstOccurrenceError } = await supabase.rpc("generate_first_occurrence", { p_schedule_id: data.id });
  if (firstOccurrenceError) console.error("generate_first_occurrence failed", firstOccurrenceError);

  refresh();
  return ok({ id: data.id });
}

/** Pause, resume (set back to ACTIVE) or stop a schedule. Never deletes it or any occurrence already generated. */
export async function setRecurringScheduleStatus(id: string, status: RecurringScheduleStatus): Promise<ActionResult> {
  const actor = await getActor();
  if (!actor.ok) return actor;
  if (!isUuid(id) || !isRecurringScheduleStatus(status)) return fail("Invalid request.");

  const { data, error } = await actor.supabase.from("recurring_schedules").update({ status }).eq("id", id).select("id");
  if (error) return fail(dbError(error, "Could not update the schedule."));
  if (!data.length) return fail("You don't have permission to do that, or the item no longer exists.");

  // Resumed on a scheduled day: today's task now, not at the next cron run,
  // which may already be tomorrow's. Idempotent; best-effort as on creation.
  if (status === "ACTIVE") {
    const { error: generateError } = await actor.supabase.rpc("generate_first_occurrence", { p_schedule_id: id });
    if (generateError) console.error("generate_first_occurrence failed", generateError);
  }

  refresh();
  return ok();
}
