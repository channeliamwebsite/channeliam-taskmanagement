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

export type GeofencePolicy = { enforcementEnabled: boolean; gpsAccuracyMaxM: number; retentionDays: number };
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
