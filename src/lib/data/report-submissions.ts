import "server-only";

import { createClient } from "@/lib/supabase/server";
import { loadError } from "@/lib/data/errors";
import type { SubmissionStatus } from "@/lib/report-history";

export type ReportSubmission = {
  reportDate: string;
  userId: string;
  name: string;
  team: string | null;
  managerName: string | null;
  morningSubmittedAt: string | null;
  eveningSubmittedAt: string | null;
  status: SubmissionStatus;
};

/**
 * Who submitted their daily report, for which date and exactly when (078).
 * The database decides whom the caller sees (direct reports; everyone for an
 * Operational Manager or Super Admin) and never returns report content.
 */
export async function listReportSubmissions(from: string, to = from): Promise<ReportSubmission[]> {
  const supabase = await createClient();
  const { data, error } = await supabase.rpc("daily_report_submissions", { p_from: from, p_to: to });
  if (error) throw loadError("Failed to load report submissions", error);
  return (data ?? []).map((r) => ({
    reportDate: r.report_date,
    userId: r.user_id,
    name: r.employee_name || "Unknown",
    team: r.team,
    managerName: r.manager_name,
    morningSubmittedAt: r.morning_submitted_at,
    eveningSubmittedAt: r.evening_submitted_at,
    status: r.status as SubmissionStatus,
  }));
}
