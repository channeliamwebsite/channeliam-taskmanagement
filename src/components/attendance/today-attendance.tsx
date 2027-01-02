import Link from "next/link";

import { CheckInCard } from "@/components/attendance/check-in-card";
import { isEmployeeRole } from "@/lib/auth/roles";
import type { Session } from "@/lib/auth/dal";
import { loadTodayAttendance } from "@/lib/data/attendance-today";
import type { Workspace } from "@/lib/data/workspace";

const header = (title: string) => (
  <div className="mb-2 flex items-center justify-between gap-2">
    <h2 className="text-sm font-semibold">{title}</h2>
    <Link href="/attendance" className="text-xs text-muted-foreground hover:text-foreground hover:underline">Full attendance →</Link>
  </div>
);

/**
 * Homepage quick access: today's check-in / check-out with the existing
 * attendance card (same actions, geofence and validation as /attendance).
 */
export async function TodayAttendance({ session, workspace }: { session: Session; workspace: Workspace }) {
  // Super Admins do not check in (071); their dashboard already has the company attendance card.
  if (!isEmployeeRole(session.profile.role)) return null;
  const t = await loadTodayAttendance(session.user.id, workspace);
  if (!t || !t.requirement.canCheckIn) return null;
  return (
    <div>
      {header("Today's attendance")}
      <CheckInCard
        workspaceId={t.workspace.id}
        workspaceName={t.workspace.name}
        timeZone={t.timeZone}
        today={t.today}
        serverNow={t.now.toISOString()}
        todaySessions={t.todaySessions}
        openSession={t.open}
        openWorkspaceName={t.openWorkspaceName}
        policy={t.policy}
        requirement={t.requirement}
        compact
      />
    </div>
  );
}
