import { UserAvatar } from "@/components/app/user-avatar";
import { Badge } from "@/components/ui/badge";
import type { ReportSubmission } from "@/lib/data/report-submissions";
import { formatDate, formatDateTime } from "@/lib/domain";
import { SUBMISSION_STATUS_LABELS, type SubmissionStatus } from "@/lib/report-history";

const TONE: Record<SubmissionStatus, "success" | "warning" | "danger"> = {
  COMPLETE: "success",
  EVENING_ONLY: "success",
  MORNING_ONLY: "warning",
  NOT_SUBMITTED: "danger",
};

/** The report date and the moment of submission are separate columns; times are set by the server. */
export function SubmissionRegister({ rows }: { rows: ReportSubmission[] }) {
  const time = (label: string, at: string | null) => (
    <span className="tabular-nums">
      <span className="text-xs text-muted-foreground md:hidden">{label}: </span>
      {at ? formatDateTime(at) : <span className="text-muted-foreground">—</span>}
    </span>
  );
  const grid = "md:grid-cols-[minmax(11rem,1.4fr)_7rem_minmax(9rem,1fr)_minmax(9rem,1fr)_minmax(8rem,1fr)_8rem]";
  return (
    <div className="overflow-hidden rounded-xl border bg-card text-sm">
      <div className={`hidden gap-3 border-b bg-muted/40 px-4 py-2 text-xs font-medium text-muted-foreground md:grid ${grid}`}>
        <span>Employee</span>
        <span>Report date</span>
        <span>Morning submitted</span>
        <span>Evening submitted</span>
        <span>Reporting manager</span>
        <span>Status</span>
      </div>
      <ul className="divide-y">
        {rows.map((r) => (
          <li key={`${r.userId}-${r.reportDate}`} className={`grid gap-1 px-4 py-3 md:items-center md:gap-3 ${grid}`}>
            <span className="flex min-w-0 items-center gap-2.5">
              <UserAvatar name={r.name} seed={r.userId} size="sm" />
              <span className="min-w-0">
                <span className="block truncate font-medium">{r.name}</span>
                {r.team ? <span className="block truncate text-xs text-muted-foreground">{r.team}</span> : null}
              </span>
            </span>
            <span>
              <span className="text-xs text-muted-foreground md:hidden">Report date: </span>
              {formatDate(r.reportDate)}
            </span>
            {time("Morning submitted", r.morningSubmittedAt)}
            {time("Evening submitted", r.eveningSubmittedAt)}
            <span className="truncate">
              <span className="text-xs text-muted-foreground md:hidden">Reporting manager: </span>
              {r.managerName ?? <span className="text-muted-foreground">Not set</span>}
            </span>
            <span>
              <Badge variant={TONE[r.status]}>{SUBMISSION_STATUS_LABELS[r.status]}</Badge>
            </span>
          </li>
        ))}
      </ul>
    </div>
  );
}
