import type { Metadata } from "next";
import Link from "next/link";

import { PageHeader, Section } from "@/components/app/page-header";
import { GeofenceEnforcementCard } from "@/components/hr/geofence-enforcement-card";
import { OfficeLocationSettings } from "@/components/hr/office-location-settings";
import { BUSINESS_TIMEZONE } from "@/lib/domain";
import { ROUTE_ROLES } from "@/lib/auth/roles";
import { getGeofencePolicy, listEnforcementChanges, listOfficeLocations } from "@/lib/data/geofence";

import { getPageContext } from "../../_components/context";

export const metadata: Metadata = { title: "Attendance settings" };

export default async function AttendanceSettingsPage() {
  // Super admins only (also enforced by RLS and the SECURITY DEFINER RPCs, 069).
  await getPageContext(ROUTE_ROLES["/hr"]);
  // Read-only: opening this page never changes enforcement (072).
  const [policy, offices, changes] = await Promise.all([getGeofencePolicy(), listOfficeLocations(), listEnforcementChanges()]);
  const active = offices.find((o) => o.isActive) ?? null;

  const facts: [string, string][] = [
    ["GPS accuracy needed", `${policy.gpsAccuracyMaxM} m or better`],
    ["Location data kept for", `${policy.retentionDays} days`],
  ];

  return (
    <>
      <PageHeader title="Attendance settings" description="Office location for geofenced check-in. Company-wide settings." />
      <div className="grid gap-4 lg:grid-cols-[minmax(0,2fr)_minmax(0,1fr)]">
        <Section
          title="Geofence enforcement"
          description="When on, OFFICE employees and HYBRID employees on office days must check in within the office radius."
          className="lg:col-span-2"
        >
          <GeofenceEnforcementCard policy={policy} office={active} changes={changes} timeZone={BUSINESS_TIMEZONE} />
        </Section>
        <Section title="Office location" description="Office employees check in within this radius when enforcement is on. Saving the office does not change enforcement.">
          {/* Remount when the active office changes, so the form shows it. */}
          <OfficeLocationSettings key={active?.id ?? "none"} offices={offices} />
        </Section>
        <div className="grid content-start gap-4">
          <Section title="Geofence policy">
            <dl className="grid gap-3 text-sm">
              {facts.map(([label, value]) => (
                <div key={label}>
                  <dt className="text-xs text-muted-foreground">{label}</dt>
                  <dd className="font-medium">{value}</dd>
                </div>
              ))}
            </dl>
            <p className="mt-3 text-xs text-muted-foreground">Location is read once, at check-in only. It is never tracked continuously.</p>
          </Section>
          <Section title="Related">
            <ul className="grid gap-2 text-sm">
              <li>
                <Link href="/hr/holidays" className="underline-offset-4 hover:underline">
                  Company work-from-home days
                </Link>{" "}
                <span className="text-muted-foreground">· everyone may check in from anywhere</span>
              </li>
              <li>
                <Link href="/hr/employees" className="underline-offset-4 hover:underline">
                  Employee work arrangements
                </Link>{" "}
                <span className="text-muted-foreground">· Office, Remote or Hybrid, on each profile</span>
              </li>
            </ul>
          </Section>
        </div>
      </div>
    </>
  );
}
