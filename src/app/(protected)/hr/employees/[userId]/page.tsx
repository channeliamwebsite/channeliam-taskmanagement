import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";

import { PageHeader, Section } from "@/components/app/page-header";
import { EmployeeIdForm, HrProfileForm, IdentityForm } from "@/components/hr/profile-forms";
import { ProfileView } from "@/components/hr/profile-view";
import { DayTable, LeaveHistoryTable, TotalsGrid } from "@/components/hr/report-views";
import { ROLE_LABELS, ROUTE_ROLES, isEmployeeRole } from "@/lib/auth/roles";
import { addMonths, formatMonth } from "@/lib/attendance";
import { BUSINESS_TIMEZONE, todayISO } from "@/lib/domain";
import { buildMonthReport, parseReportMonth } from "@/lib/data/hr-month";
import { getHrProfile, type HrProfileDetail } from "@/lib/data/hr-people";
import { getClCredits, listLeaveForUser } from "@/lib/data/hr";
import { ClCreditsTable } from "@/components/hr/cl-credits";
import { WorkArrangementForm } from "@/components/hr/work-arrangement-form";
import { listHybridRemoteDays, listWorkArrangements } from "@/lib/data/geofence";
import { getWorkPolicy } from "@/lib/data/attendance";
import { AccountPanel, EmploymentForm } from "@/components/team/member-controls";
import { getEmployeeAdmin } from "@/lib/data/employee-admin";

import { getPageContext } from "../../../_components/context";

export const metadata: Metadata = { title: "Employee profile" };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Employee ID, HR details and identity: for employees and for Super Admins, whose details are kept too. */
function hrForms(profile: HrProfileDetail) {
  return (
    <>
      <Section title="Employee ID">
        <EmployeeIdForm userId={profile.employee.userId} employeeCode={profile.employee.employeeCode} />
      </Section>
      <Section title="HR details">
        <HrProfileForm
          userId={profile.employee.userId}
          initial={{
            gender: profile.gender,
            dateOfBirth: profile.dateOfBirth,
            personalEmail: profile.personalEmail,
            phone: profile.phone,
            address: profile.address,
            joiningDate: profile.employee.joiningDate,
            employmentStatus: profile.employee.employmentStatus ?? "ACTIVE",
            employmentType: profile.employee.employmentType ?? "FULL_TIME",
          }}
        />
      </Section>
      <Section title="Identity">
        <IdentityForm userId={profile.employee.userId} panLast4={profile.panLast4} aadhaarLast4={profile.aadhaarLast4} />
      </Section>
    </>
  );
}

export default async function EmployeeDetailPage({ params, searchParams }: PageProps<"/hr/employees/[userId]">) {
  const { session } = await getPageContext(ROUTE_ROLES["/hr"]);
  const { userId } = await params;
  if (!UUID.test(userId)) notFound();
  const sp = await searchParams;
  const month = parseReportMonth(sp.month);
  const year = Number(month.slice(0, 4));

  const [profile, report, leave, credits, admin, arrangements, remoteDays, policy] = await Promise.all([
    getHrProfile(userId),
    buildMonthReport(month, { userId }),
    listLeaveForUser(userId, `${year}-01-01`, `${year}-12-31`),
    getClCredits(userId),
    getEmployeeAdmin(userId),
    listWorkArrangements(userId),
    listHybridRemoteDays(userId),
    getWorkPolicy(),
  ]);
  if (!admin) notFound();
  const isSelf = userId === session.user.id;
  // Administrative accounts (081): no attendance, leave or work arrangement.
  // A Super Admin's employee details are kept here; a Developer has none.
  if (!isEmployeeRole(admin.member.role)) {
    const details = admin.member.role === "SUPER_ADMIN" ? profile : null;
    return (
      <>
        <PageHeader
          title={admin.member.name}
          description={`${ROLE_LABELS[admin.member.role]} · no attendance, leave or tasks`}
          actions={<Link href="/settings" className="text-sm underline-offset-4 hover:underline">← Settings</Link>}
        />
        <div className="grid max-w-3xl gap-4">
          {details ? (
            <Section title="Profile">
              <ProfileView profile={details} />
            </Section>
          ) : null}
          <Section title="Role and details">
            <EmploymentForm member={admin.member} isSelf={isSelf} managers={admin.managers} departments={admin.departments} />
          </Section>
          {details ? hrForms(details) : null}
          <Section title="Account">
            <AccountPanel
              workspaceId={admin.memberWorkspaceId}
              member={admin.member}
              isSelf={isSelf}
              workspaces={admin.member.role === "DEVELOPER" ? [] : admin.workspaces}
            />
          </Section>
        </div>
      </>
    );
  }
  if (!profile) notFound();
  const mine = report.reports[0];
  const link = (m: string) => `/hr/employees/${userId}?month=${m}`;

  return (
    <>
      <PageHeader
        title={profile.employee.name}
        description={`${profile.employee.employeeCode ?? ""} · ${profile.employee.designation ?? "No designation"}`}
        actions={
          <Link href="/hr/employees" className="text-sm underline-offset-4 hover:underline">
            ← All employees
          </Link>
        }
      />
      <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]">
        <Section title="Profile">
          <ProfileView profile={profile} />
        </Section>
        <div className="grid content-start gap-4">
          <Section title="Employment">
            <EmploymentForm member={admin.member} isSelf={isSelf} managers={admin.managers} departments={admin.departments} />
          </Section>
          <Section title="Work arrangement" description="Where this employee may check in once geofencing is switched on.">
            <WorkArrangementForm
              userId={userId}
              history={arrangements}
              today={todayISO(new Date(), BUSINESS_TIMEZONE)}
              remoteDays={remoteDays}
              weeklyOffDays={policy.weeklyOffDays}
            />
          </Section>
          {hrForms(profile)}
          <Section title="Account">
            <AccountPanel workspaceId={admin.memberWorkspaceId} member={admin.member} isSelf={isSelf} workspaces={admin.workspaces} />
          </Section>
        </div>
      </div>

      <Section title={`Attendance · ${formatMonth(month)}`} className="mt-4">
        <nav className="mb-3 flex gap-2 text-sm" aria-label="Month">
          <Link href={link(addMonths(month, -1))} className="rounded-md px-2 py-1 hover:bg-muted">← Previous</Link>
          <Link href={link(addMonths(month, 1))} className="rounded-md px-2 py-1 hover:bg-muted">Next →</Link>
        </nav>
        {mine ? (
          <div className="grid gap-4">
            <TotalsGrid totals={mine.totals} />
            <DayTable days={mine.days} timeZone={BUSINESS_TIMEZONE} />
          </div>
        ) : (
          <p className="text-sm text-muted-foreground">No attendance for this month.</p>
        )}
      </Section>

      <Section title="CL credits" className="mt-4">
        <ClCreditsTable credits={credits} />
      </Section>

      <Section title={`Leave · ${year}`} className="mt-4">
        <LeaveHistoryTable applications={leave} />
      </Section>
    </>
  );
}
