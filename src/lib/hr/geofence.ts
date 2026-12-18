// Geofencing (069/070): shared types, labels and input validation. Every rule
// is enforced again in the database RPCs; this only gives a plain answer early.

import { isIsoDate } from "./leave.ts";

export type WorkMode = "OFFICE" | "REMOTE" | "HYBRID";
export const WORK_MODES: WorkMode[] = ["OFFICE", "REMOTE", "HYBRID"];
export const WORK_MODE_LABELS: Record<WorkMode, string> = { OFFICE: "Office", REMOTE: "Remote", HYBRID: "Hybrid" };
export const WORK_MODE_HELP: Record<WorkMode, string> = {
  OFFICE: "Checks in within the office radius, except on approved or company-wide work-from-home days.",
  REMOTE: "Checks in from anywhere; no location needed.",
  HYBRID: "Within the office radius on office days; anywhere on approved work-from-home days.",
};

export function isWorkMode(value: unknown): value is WorkMode {
  return typeof value === "string" && (WORK_MODES as string[]).includes(value);
}

export type GeofencePolicy = {
  enforcementEnabled: boolean;
  gpsAccuracyMaxM: number;
  retentionDays: number;
  /** Last enforcement change (072); null before the first one. */
  enforcementChangedAt: string | null;
  enforcementChangedBy: string | null;
  enforcementReason: string | null;
};
/** One row of the enforcement history (072). */
export type EnforcementChange = {
  id: number;
  enabled: boolean;
  reason: string | null;
  changedAt: string;
  changedBy: string | null;
  officeName: string | null;
  radiusM: number | null;
  accuracyMaxM: number | null;
};
export type OfficeLocation = { id: string; name: string; latitude: number; longitude: number; radiusM: number; isActive: boolean; updatedAt: string };
export type WorkArrangement = { id: string; userId: string; mode: WorkMode; effectiveFrom: string; updatedAt: string };
export type CompanyWfhDay = { id: string; name: string; date: string; description: string | null; isActive: boolean };

export const DEFAULT_RADIUS_M = 100;
export const MIN_RADIUS_M = 25;
export const MAX_RADIUS_M = 1000;

type Result<T> = { ok: true; value: T } | { ok: false; error: string };

export type OfficeInput = { name: string; latitude: number; longitude: number; radiusM: number };

function toNumber(value: unknown): number {
  if (typeof value === "number") return value;
  if (typeof value === "string" && value.trim() !== "") return Number(value.trim());
  return Number.NaN;
}

/** Office name, coordinates (decimal degrees) and radius in metres. */
export function validateOfficeInput(raw: { name?: unknown; latitude?: unknown; longitude?: unknown; radiusM?: unknown }): Result<OfficeInput> {
  const name = typeof raw.name === "string" ? raw.name.trim().replace(/\s+/g, " ") : "";
  if (name.length < 2 || name.length > 120) return { ok: false, error: "Office name must be 2 to 120 characters." };
  const latitude = toNumber(raw.latitude);
  const longitude = toNumber(raw.longitude);
  if (!Number.isFinite(latitude) || latitude < -90 || latitude > 90) return { ok: false, error: "Latitude must be a number between -90 and 90." };
  if (!Number.isFinite(longitude) || longitude < -180 || longitude > 180) return { ok: false, error: "Longitude must be a number between -180 and 180." };
  if (latitude === 0 && longitude === 0) return { ok: false, error: "Enter the office's real coordinates (0, 0 is not a valid office)." };
  const radiusM = raw.radiusM === undefined || raw.radiusM === "" ? DEFAULT_RADIUS_M : toNumber(raw.radiusM);
  if (!Number.isInteger(radiusM) || radiusM < MIN_RADIUS_M || radiusM > MAX_RADIUS_M) {
    return { ok: false, error: `The radius must be a whole number of metres between ${MIN_RADIUS_M} and ${MAX_RADIUS_M}.` };
  }
  return { ok: true, value: { name, latitude: Math.round(latitude * 1e6) / 1e6, longitude: Math.round(longitude * 1e6) / 1e6, radiusM } };
}

export type WfhDayInput = { name: string; date: string; description: string | null };

export function validateWfhDayInput(raw: { name?: unknown; date?: unknown; description?: unknown }): Result<WfhDayInput> {
  const name = typeof raw.name === "string" ? raw.name.trim().replace(/\s+/g, " ") : "";
  if (name.length < 2 || name.length > 120) return { ok: false, error: "Name must be 2 to 120 characters." };
  if (!isIsoDate(raw.date)) return { ok: false, error: "Choose a valid date." };
  const description = typeof raw.description === "string" ? raw.description.trim() : "";
  if (description.length > 500) return { ok: false, error: "Description must be at most 500 characters." };
  return { ok: true, value: { name, date: raw.date, description: description || null } };
}

export type ArrangementInput = { mode: WorkMode; effectiveFrom: string };

export function validateArrangementInput(raw: { mode?: unknown; effectiveFrom?: unknown }): Result<ArrangementInput> {
  if (!isWorkMode(raw.mode)) return { ok: false, error: "Choose Office, Remote or Hybrid." };
  if (!isIsoDate(raw.effectiveFrom) || raw.effectiveFrom < "2000-01-01" || raw.effectiveFrom > "2100-12-31") {
    return { ok: false, error: "Choose a valid effective date." };
  }
  return { ok: true, value: { mode: raw.mode, effectiveFrom: raw.effectiveFrom } };
}

/** The arrangement in force on a date: the latest one effective on or before it; OFFICE when none (as private.work_mode_on). */
export function workModeOn(history: readonly WorkArrangement[], date: string): WorkMode {
  let best: WorkArrangement | null = null;
  for (const a of history) if (a.effectiveFrom <= date && (!best || a.effectiveFrom > best.effectiveFrom)) best = a;
  return best?.mode ?? "OFFICE";
}

// ---------------------------------------------------------------------------
// Check-in with location (071). The database decides; these only shape input
// and wording. Enforcement is off in phase 3, so no outcome refuses yet.
// ---------------------------------------------------------------------------

export const WEEKDAY_LABELS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"] as const;

/** Remote weekdays for a HYBRID schedule: unique whole numbers 0 (Sunday) to 6, sorted. */
export function validateRemoteWeekdays(raw: unknown): Result<number[]> {
  if (!Array.isArray(raw)) return { ok: false, error: "Choose weekdays from Sunday to Saturday." };
  if (!raw.every((d) => Number.isInteger(d) && d >= 0 && d <= 6)) return { ok: false, error: "Choose weekdays from Sunday to Saturday." };
  return { ok: true, value: [...new Set(raw as number[])].sort((a, b) => a - b) };
}

export type GeoErrorCode = "PERMISSION_DENIED" | "POSITION_UNAVAILABLE" | "TIMEOUT" | "UNSUPPORTED";
export type CheckInLocation = { latitude: number; longitude: number; accuracyM: number } | { error: GeoErrorCode };

/** GeolocationPositionError.code (1, 2, 3) to the code the database records. */
export function geoErrorCode(code: number | undefined): GeoErrorCode {
  return code === 1 ? "PERMISSION_DENIED" : code === 3 ? "TIMEOUT" : code === 2 ? "POSITION_UNAVAILABLE" : "UNSUPPORTED";
}

/** Checks the shape of a location before it is sent (the database validates again). */
export function parseCheckInLocation(raw: unknown): CheckInLocation | null {
  if (raw === null || raw === undefined) return null;
  if (typeof raw !== "object") return { error: "UNSUPPORTED" };
  const r = raw as Record<string, unknown>;
  if (typeof r.error === "string") {
    return { error: (["PERMISSION_DENIED", "POSITION_UNAVAILABLE", "TIMEOUT", "UNSUPPORTED"] as const).find((c) => c === r.error) ?? "UNSUPPORTED" };
  }
  const { latitude, longitude, accuracyM } = r;
  if (typeof latitude !== "number" || typeof longitude !== "number" || typeof accuracyM !== "number") return { error: "UNSUPPORTED" };
  if (![latitude, longitude, accuracyM].every(Number.isFinite)) return { error: "UNSUPPORTED" };
  return { latitude, longitude, accuracyM };
}

export type LocationStatus = "PASSED" | "FAILED" | "PERMISSION_DENIED" | "ACCURACY_REJECTED" | "BYPASSED_WFH" | "BYPASSED_REMOTE";
export type CheckInRequirement =
  | { canCheckIn: false; reason: "SUPER_ADMIN" }
  | { canCheckIn: true; workMode: WorkMode; locationRequired: boolean; bypass: string | null; enforced: boolean; accuracyMaxM: number; officeConfigured: boolean };
/** A check-in refused for its location (072, enforcement on). No session was created. */
export type CheckInRefusal = {
  status: LocationStatus | null;
  reason: string | null;
  distanceM: number | null;
  radiusM: number | null;
  accuracyM: number | null;
  accuracyMaxM: number | null;
  message: string;
};
export type CheckInResult =
  | { ok: true; status: LocationStatus | null; reason: string | null; distanceM: number | null; radiusM: number | null; enforced: boolean }
  | { ok: false; code: string; message: string; refusal?: CheckInRefusal };

/** The database's jsonb answer to a typed result. */
export function parseCheckInResult(raw: unknown): CheckInResult {
  const r = (raw && typeof raw === "object" ? raw : {}) as Record<string, unknown>;
  const num = (v: unknown) => (typeof v === "number" ? v : typeof v === "string" && v !== "" && Number.isFinite(Number(v)) ? Number(v) : null);
  if (r.ok !== true) {
    const code = typeof r.code === "string" ? r.code : "UNKNOWN";
    const message = typeof r.message === "string" ? r.message : "Could not check in. Please try again.";
    if (code !== "LOCATION_REFUSED") return { ok: false, code, message };
    return {
      ok: false,
      code,
      message,
      refusal: {
        status: typeof r.location_status === "string" ? (r.location_status as LocationStatus) : null,
        reason: typeof r.reason === "string" ? r.reason : null,
        distanceM: num(r.distance_m),
        radiusM: num(r.radius_m),
        accuracyM: num(r.accuracy_m),
        accuracyMaxM: num(r.accuracy_max_m),
        message,
      },
    };
  }
  return {
    ok: true,
    status: typeof r.location_status === "string" ? (r.location_status as LocationStatus) : null,
    reason: typeof r.reason === "string" ? r.reason : null,
    distanceM: num(r.distance_m),
    radiusM: num(r.radius_m),
    enforced: r.enforced === true,
  };
}

const REASON_TEXT: Record<string, string> = {
  INSIDE_RADIUS: "at the office",
  OUTSIDE_RADIUS: "outside the office radius",
  NO_OFFICE_CONFIGURED: "no office location is set up yet",
  NO_LOCATION: "no location was shared",
  INVALID_LOCATION: "the location could not be read",
  PERMISSION_DENIED: "location permission was denied",
  POSITION_UNAVAILABLE: "the position was unavailable",
  TIMEOUT: "getting the position timed out",
  UNSUPPORTED: "this browser cannot share its location",
  ACCURACY_TOO_LOW: "the GPS reading was not accurate enough",
  REMOTE_ARRANGEMENT: "remote work arrangement",
  HYBRID_REMOTE_DAY: "a scheduled remote day",
  APPROVED_WFH: "approved work from home",
  COMPANY_WFH: "company-wide work-from-home day",
};

/** One line for the toast after a successful check-in. */
export function checkInMessage(r: Extract<CheckInResult, { ok: true }>): string {
  const why = r.reason ? (REASON_TEXT[r.reason] ?? r.reason) : null;
  if (!r.status || !why) return "Checked in.";
  if (r.status === "PASSED") return `Checked in ${why}${r.distanceM !== null ? ` (${Math.round(r.distanceM)} m away)` : ""}.`;
  if (r.status === "BYPASSED_REMOTE" || r.status === "BYPASSED_WFH") return `Checked in: ${why}, no location needed.`;
  const distance = r.reason === "OUTSIDE_RADIUS" && r.distanceM !== null ? ` (${Math.round(r.distanceM)} m from the office)` : "";
  return r.enforced
    ? `Checked in, but ${why}${distance}.`
    : `Checked in. Location check: ${why}${distance}. Not enforced yet.`;
}

/** Shown before a Super Admin turns enforcement on (wording agreed for phase 4). */
export const ENFORCEMENT_WARNING =
  "Employees assigned to OFFICE and HYBRID office days must check in within the configured office radius. Remote and approved WFH attendance remain available.";
export const ENFORCEMENT_REASON_MIN = 5;
export const ENFORCEMENT_REASON_MAX = 500;

/** A reason is required to turn enforcement on (5-500 characters) and optional to turn it off. */
export function validateEnforcementReason(enabled: unknown, raw: unknown): Result<{ enabled: boolean; reason: string | null }> {
  if (typeof enabled !== "boolean") return { ok: false, error: "Choose on or off." };
  const reason = typeof raw === "string" ? raw.trim() : "";
  if (reason.length > ENFORCEMENT_REASON_MAX) return { ok: false, error: `Keep the reason to ${ENFORCEMENT_REASON_MAX} characters or fewer.` };
  if (enabled && reason.length < ENFORCEMENT_REASON_MIN) {
    return { ok: false, error: `Give a reason (at least ${ENFORCEMENT_REASON_MIN} characters) for turning geofence enforcement on.` };
  }
  return { ok: true, value: { enabled, reason: reason || null } };
}

export type RefusalAdvice = { title: string; detail: string; steps: string[] };

const PERMISSION_STEPS = [
  "Phone (Chrome): tap the icon left of the address, then Permissions → Location → Allow.",
  "iPhone (Safari): Settings → Privacy & Security → Location Services → Safari Websites → While Using the App, and turn on Precise Location.",
  "Computer: click the icon left of the address, set Location to Allow, then reload the page.",
];

/** What the employee sees after a refused check-in: what happened and what to do. */
export function refusalAdvice(r: CheckInRefusal): RefusalAdvice {
  const m = (v: number | null) => (v === null ? null : Math.round(v));
  switch (r.reason) {
    case "OUTSIDE_RADIUS":
      return {
        title: "You are outside the office area",
        detail:
          m(r.distanceM) !== null && m(r.radiusM) !== null
            ? `Your location is about ${m(r.distanceM)} m from the office. Check-in works within ${m(r.radiusM)} m.`
            : "Your location is outside the office check-in area.",
        steps: ["Check in once you are at the office.", "If you are at the office, move near a window or outside for a better GPS fix, then try again."],
      };
    case "ACCURACY_TOO_LOW":
      return {
        title: "Your location is not precise enough",
        detail:
          m(r.accuracyM) !== null
            ? `Your device located you to about ${m(r.accuracyM)} m; ${m(r.accuracyMaxM) ?? 50} m or better is needed.`
            : `A location accurate to ${m(r.accuracyMaxM) ?? 50} m or better is needed.`,
        steps: [
          "Turn on precise location (and Wi-Fi) on your phone.",
          "Move near a window or outside for a few seconds, then try again.",
          "Laptops and desktops often cannot locate precisely; use your phone if this keeps happening.",
        ],
      };
    case "PERMISSION_DENIED":
      return { title: "Location access is blocked", detail: "This site needs your location once, when you check in.", steps: PERMISSION_STEPS };
    case "POSITION_UNAVAILABLE":
    case "TIMEOUT":
    case "NO_LOCATION":
      return {
        title: "Your location is unavailable",
        detail: "Your device did not provide a location.",
        steps: ["Turn on location services on your device.", "Move near a window or outside, then try again.", ...PERMISSION_STEPS.slice(0, 1)],
      };
    case "UNSUPPORTED":
      return {
        title: "This browser cannot share its location",
        detail: "Location is needed to check in at the office.",
        steps: ["Open this page in Chrome or Safari on your phone.", "Allow location when asked."],
      };
    case "NO_OFFICE_CONFIGURED":
      return { title: "Office location unavailable", detail: "No office location is set up for check-in.", steps: ["Contact your Super Admin or HR."] };
    default:
      return {
        title: "Your location could not be verified",
        detail: r.message || "The check-in could not confirm your location.",
        steps: ["Try again in a moment.", "If it keeps failing, contact your Super Admin or HR."],
      };
  }
}
