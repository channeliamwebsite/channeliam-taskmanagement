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
