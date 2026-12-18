import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { validateArrangementInput, validateOfficeInput, validateWfhDayInput, workModeOn, type WorkArrangement } from "./geofence.ts";

describe("validateOfficeInput", () => {
  it("accepts an office and defaults the radius to 100 m", () => {
    const r = validateOfficeInput({ name: "  Head   office ", latitude: "12.9715987", longitude: "77.5945627" });
    assert.deepEqual(r, { ok: true, value: { name: "Head office", latitude: 12.971599, longitude: 77.594563, radiusM: 100 } });
  });
  it("rejects bad coordinates, 0,0 and radii outside 25-1000 m", () => {
    assert.equal(validateOfficeInput({ name: "HQ", latitude: 95, longitude: 77 }).ok, false);
    assert.equal(validateOfficeInput({ name: "HQ", latitude: 12, longitude: -181 }).ok, false);
    assert.equal(validateOfficeInput({ name: "HQ", latitude: "abc", longitude: 77 }).ok, false);
    assert.equal(validateOfficeInput({ name: "HQ", latitude: 0, longitude: 0 }).ok, false);
    assert.equal(validateOfficeInput({ name: "HQ", latitude: 12, longitude: 77, radiusM: 10 }).ok, false);
    assert.equal(validateOfficeInput({ name: "HQ", latitude: 12, longitude: 77, radiusM: 150.5 }).ok, false);
    assert.equal(validateOfficeInput({ name: "H", latitude: 12, longitude: 77 }).ok, false);
  });
});

describe("validateWfhDayInput", () => {
  it("trims and accepts a valid day", () => {
    assert.deepEqual(validateWfhDayInput({ name: " Rain  day ", date: "2027-07-05", description: " " }), {
      ok: true, value: { name: "Rain day", date: "2027-07-05", description: null },
    });
  });
  it("rejects a bad date or name", () => {
    assert.equal(validateWfhDayInput({ name: "Rain day", date: "2027-02-30" }).ok, false);
    assert.equal(validateWfhDayInput({ name: "R", date: "2027-07-05" }).ok, false);
  });
});

describe("validateArrangementInput / workModeOn", () => {
  it("accepts the three modes only", () => {
    assert.equal(validateArrangementInput({ mode: "HYBRID", effectiveFrom: "2027-01-01" }).ok, true);
    assert.equal(validateArrangementInput({ mode: "HOME", effectiveFrom: "2027-01-01" }).ok, false);
    assert.equal(validateArrangementInput({ mode: "OFFICE", effectiveFrom: "1999-12-31" }).ok, false);
  });
  it("uses the latest arrangement on or before the date, OFFICE when none", () => {
    const a = (mode: WorkArrangement["mode"], effectiveFrom: string): WorkArrangement => ({ id: effectiveFrom, userId: "u", mode, effectiveFrom, updatedAt: "" });
    const history = [a("OFFICE", "2026-01-01"), a("REMOTE", "2027-03-01"), a("HYBRID", "2027-01-01")];
    assert.equal(workModeOn(history, "2025-12-31"), "OFFICE");
    assert.equal(workModeOn(history, "2027-02-15"), "HYBRID");
    assert.equal(workModeOn(history, "2027-03-01"), "REMOTE");
    assert.equal(workModeOn([], "2027-03-01"), "OFFICE");
  });
});

import { checkInMessage, geoErrorCode, parseCheckInLocation, parseCheckInResult, validateRemoteWeekdays } from "./geofence.ts";

describe("check-in with location helpers", () => {
  it("validates hybrid remote weekdays", () => {
    assert.deepEqual(validateRemoteWeekdays([5, 1, 1]), { ok: true, value: [1, 5] });
    assert.deepEqual(validateRemoteWeekdays([]), { ok: true, value: [] });
    assert.equal(validateRemoteWeekdays([7]).ok, false);
    assert.equal(validateRemoteWeekdays([1.5]).ok, false);
    assert.equal(validateRemoteWeekdays("1,2").ok, false);
  });
  it("maps browser geolocation errors", () => {
    assert.equal(geoErrorCode(1), "PERMISSION_DENIED");
    assert.equal(geoErrorCode(2), "POSITION_UNAVAILABLE");
    assert.equal(geoErrorCode(3), "TIMEOUT");
    assert.equal(geoErrorCode(undefined), "UNSUPPORTED");
  });
  it("accepts only a reading or an error code, never an inside/outside flag", () => {
    assert.equal(parseCheckInLocation(null), null);
    assert.deepEqual(parseCheckInLocation({ latitude: 12.97, longitude: 77.59, accuracyM: 12, inside: true }), { latitude: 12.97, longitude: 77.59, accuracyM: 12 });
    assert.deepEqual(parseCheckInLocation({ error: "TIMEOUT" }), { error: "TIMEOUT" });
    assert.deepEqual(parseCheckInLocation({ error: "INSIDE" }), { error: "UNSUPPORTED" });
    assert.deepEqual(parseCheckInLocation({ inside: true }), { error: "UNSUPPORTED" });
    assert.deepEqual(parseCheckInLocation({ latitude: Number.NaN, longitude: 1, accuracyM: 1 }), { error: "UNSUPPORTED" });
  });
  it("parses the database result and words it", () => {
    const passed = parseCheckInResult({ ok: true, location_status: "PASSED", reason: "INSIDE_RADIUS", distance_m: "44.59", radius_m: 100, enforced: false });
    assert.equal(passed.ok && checkInMessage(passed), "Checked in at the office (45 m away).");
    const out = parseCheckInResult({ ok: true, location_status: "FAILED", reason: "OUTSIDE_RADIUS", distance_m: 1112.5, radius_m: 100, enforced: false });
    assert.equal(out.ok && checkInMessage(out), "Checked in. Location check: outside the office radius (1113 m from the office). Not enforced yet.");
    const wfh = parseCheckInResult({ ok: true, location_status: "BYPASSED_WFH", reason: "COMPANY_WFH", enforced: false });
    assert.equal(wfh.ok && checkInMessage(wfh), "Checked in: company-wide work-from-home day, no location needed.");
    assert.deepEqual(parseCheckInResult({ ok: false, code: "ALREADY_CHECKED_IN", message: "You are already checked in. Check out first." }),
      { ok: false, code: "ALREADY_CHECKED_IN", message: "You are already checked in. Check out first." });
    assert.equal(parseCheckInResult(null).ok, false);
  });
});

import { ENFORCEMENT_WARNING, refusalAdvice, validateEnforcementReason } from "./geofence.ts";

describe("geofence enforcement (072)", () => {
  it("requires a 5-500 character reason to turn on, none to turn off", () => {
    assert.equal(validateEnforcementReason(true, "").ok, false);
    assert.equal(validateEnforcementReason(true, "  abc  ").ok, false);
    assert.equal(validateEnforcementReason(true, "x".repeat(501)).ok, false);
    assert.equal(validateEnforcementReason("yes", "Start now").ok, false);
    assert.deepEqual(validateEnforcementReason(true, "  Office check-in starts "), { ok: true, value: { enabled: true, reason: "Office check-in starts" } });
    assert.deepEqual(validateEnforcementReason(false, undefined), { ok: true, value: { enabled: false, reason: null } });
    assert.deepEqual(validateEnforcementReason(false, " Emergency "), { ok: true, value: { enabled: false, reason: "Emergency" } });
  });

  it("keeps the agreed warning text", () => {
    assert.equal(
      ENFORCEMENT_WARNING,
      "Employees assigned to OFFICE and HYBRID office days must check in within the configured office radius. Remote and approved WFH attendance remain available.",
    );
  });

  it("parses a refusal with its figures and no success", () => {
    const r = parseCheckInResult({
      ok: false, code: "LOCATION_REFUSED", location_status: "FAILED", reason: "OUTSIDE_RADIUS",
      distance_m: 1112.4, radius_m: 100, accuracy_m: 15, accuracy_max_m: 50, enforced: true, message: "You are about 1112 m from the office.",
    });
    assert.equal(r.ok, false);
    assert.ok(!r.ok && r.refusal);
    if (!r.ok && r.refusal) {
      assert.equal(r.refusal.reason, "OUTSIDE_RADIUS");
      assert.equal(r.refusal.distanceM, 1112.4);
      assert.equal(r.refusal.accuracyMaxM, 50);
    }
    const other = parseCheckInResult({ ok: false, code: "ALREADY_CHECKED_IN", message: "You are already checked in. Check out first." });
    assert.ok(!other.ok && other.refusal === undefined);
  });

  it("explains every refusal reason", () => {
    const base = { status: null, distanceM: null, radiusM: null, accuracyM: null, accuracyMaxM: 50, message: "m" };
    assert.match(refusalAdvice({ ...base, reason: "OUTSIDE_RADIUS", distanceM: 240.6, radiusM: 100 }).detail, /about 241 m .* within 100 m/);
    assert.match(refusalAdvice({ ...base, reason: "ACCURACY_TOO_LOW", accuracyM: 120 }).detail, /about 120 m; 50 m or better/);
    assert.equal(refusalAdvice({ ...base, reason: "PERMISSION_DENIED" }).title, "Location access is blocked");
    assert.ok(refusalAdvice({ ...base, reason: "PERMISSION_DENIED" }).steps.some((s) => /Allow/.test(s)));
    assert.equal(refusalAdvice({ ...base, reason: "POSITION_UNAVAILABLE" }).title, "Your location is unavailable");
    assert.equal(refusalAdvice({ ...base, reason: "TIMEOUT" }).title, "Your location is unavailable");
    assert.equal(refusalAdvice({ ...base, reason: "NO_OFFICE_CONFIGURED" }).title, "Office location unavailable");
    assert.equal(refusalAdvice({ ...base, reason: "SOMETHING_ELSE" }).title, "Your location could not be verified");
    for (const reason of ["OUTSIDE_RADIUS", "ACCURACY_TOO_LOW", "PERMISSION_DENIED", "NO_LOCATION", "UNSUPPORTED", "NO_OFFICE_CONFIGURED", "X"]) {
      const a = refusalAdvice({ ...base, reason });
      assert.ok(!/checked in\b/i.test(a.title) && a.steps.length > 0, reason);
    }
  });
});
