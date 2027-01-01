import "server-only";

import { occurrenceDateRange, type DailyTaskFilter } from "@/lib/daily-tasks";
import type { Priority, RecurrenceType, RecurringScheduleStatus, TaskType } from "@/lib/domain";
import { createClient } from "@/lib/supabase/server";

import { loadError } from "./errors";
import { listTasks, type TaskSummary } from "./tasks";

export type RecurringSchedule = {
  id: string;
  workspaceId: string;
  projectId: string;
  title: string;
  description: string | null;
  priority: Priority | null;
  taskType: TaskType;
  recurrenceType: RecurrenceType;
  daysOfWeek: number[] | null;
  dayOfMonth: number | null;
  startDate: string;
  endDate: string | null;
  scheduledTime: string;
  assigneeIds: string[];
  primaryAssigneeId: string | null;
  status: RecurringScheduleStatus;
  createdBy: string;
  createdAt: string;
  updatedAt: string;
};

const SELECT = `
  id, workspace_id, project_id, title, description, priority, task_type, recurrence_type,
  days_of_week, day_of_month, start_date, end_date, scheduled_time, assignee_ids, primary_assignee_id,
  status, created_by, created_at, updated_at
`;

type Row = {
  id: string;
  workspace_id: string;
  project_id: string;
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
  assignee_ids: string[];
  primary_assignee_id: string | null;
  status: RecurringScheduleStatus;
  created_by: string;
  created_at: string;
  updated_at: string;
};

function toSchedule(r: Row): RecurringSchedule {
  return {
    id: r.id,
    workspaceId: r.workspace_id,
    projectId: r.project_id,
    title: r.title,
    description: r.description,
    priority: r.priority,
    taskType: r.task_type,
    recurrenceType: r.recurrence_type,
    daysOfWeek: r.days_of_week,
    dayOfMonth: r.day_of_month,
    startDate: r.start_date,
    endDate: r.end_date,
    scheduledTime: r.scheduled_time,
    assigneeIds: r.assignee_ids,
    primaryAssigneeId: r.primary_assignee_id,
    status: r.status,
    createdBy: r.created_by,
    createdAt: r.created_at,
    updatedAt: r.updated_at,
  };
}

/**
 * Recurring schedules visible to the caller (RLS-scoped: company-wide read
 * for Super Admin, department-wide for Operational Manager, membership-
 * scoped otherwise -- same shape as every other workspaceId/workspaceIds
 * reader in this codebase, e.g. listTasks).
 */
export async function listRecurringSchedules(workspaceId: string, workspaceIds?: string[]): Promise<RecurringSchedule[]> {
  const supabase = await createClient();
  let query = supabase.from("recurring_schedules").select(SELECT);
  query = workspaceIds ? query.in("workspace_id", workspaceIds) : query.eq("workspace_id", workspaceId);
  const { data, error } = await query.order("created_at", { ascending: false });
  if (error) throw loadError("Failed to load recurring schedules", error);
  return (data ?? []).map(toSchedule);
}

export async function getRecurringSchedule(id: string): Promise<RecurringSchedule | null> {
  const supabase = await createClient();
  const { data, error } = await supabase.from("recurring_schedules").select(SELECT).eq("id", id).maybeSingle();
  if (error) throw loadError("Failed to load the recurring schedule", error);
  return data ? toSchedule(data) : null;
}

/** Occurrences (ordinary tasks rows) already generated from one schedule, most recent first. */
export async function listGeneratedOccurrences(scheduleId: string) {
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("tasks")
    .select("id, title, status, occurrence_date, scheduled_time, due_at, due_date")
    .eq("recurring_schedule_id", scheduleId)
    .order("occurrence_date", { ascending: false });
  if (error) throw loadError("Failed to load generated occurrences", error);
  return data ?? [];
}

/**
 * One employee's own generated occurrences for a date filter ("today" /
 * "previous" / "upcoming" -- src/lib/daily-tasks.ts). Reuses listTasks's
 * existing bounded-fetch machinery (pagination, RLS) with no new query path:
 * "upcoming" is never included in "today", by construction of the date
 * range alone, so an upcoming occurrence can never appear as part of
 * today's submission requirement.
 */
export async function listEmployeeOccurrences(
  workspaceId: string,
  userId: string,
  filter: DailyTaskFilter,
  today: string,
): Promise<TaskSummary[]> {
  const { from, to } = occurrenceDateRange(filter, today);
  return listTasks({ workspaceId, assigneeId: userId, occurrencesOnly: true, occurrenceFrom: from, occurrenceTo: to });
}

/** Every occurrence scheduled for today across the given workspace(s) -- the Admin/Operational Manager daily submission overview. */
export async function listTodaysOccurrences(workspaceId: string, workspaceIds: string[] | undefined, today: string): Promise<TaskSummary[]> {
  return listTasks({ workspaceId, workspaceIds, occurrencesOnly: true, occurrenceFrom: today, occurrenceTo: today });
}
