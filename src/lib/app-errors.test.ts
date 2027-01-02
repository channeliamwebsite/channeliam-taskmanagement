import assert from "node:assert/strict";
import { describe, it } from "node:test";

import { appErrorEntry, redact } from "./app-errors.ts";

const ctx = { routePath: "/tasks/[taskId]", routeType: "render" };

describe("app error log", () => {
  it("removes personal data from messages", () => {
    const r = redact(`Key (email)=(a.b@example.com) for "Some Person" 12345678 at /x?token=abc 7b0f3c1e-0000-4000-8000-000000000001`);
    for (const leak of ["example.com", "Some Person", "12345678", "token=abc", "7b0f3c1e"]) assert.equal(r.includes(leak), false, leak);
  });
  it("keeps the route pattern, the database code and the digest", () => {
    const error = Object.assign(new Error("Failed to load tasks", { cause: { code: "42501" } }), { digest: "123" });
    assert.deepEqual(appErrorEntry(error, ctx), {
      p_route: "/tasks/[taskId]", p_kind: "render", p_code: "42501", p_message: "Failed to load tasks", p_digest: "123",
    });
  });
  it("ignores redirects and not-found signals", () => {
    assert.equal(appErrorEntry(Object.assign(new Error("x"), { digest: "NEXT_REDIRECT;replace;/login;307;" }), ctx), null);
    assert.equal(appErrorEntry(Object.assign(new Error("x"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }), ctx), null);
  });
  it("copes with anything thrown", () => {
    assert.equal(appErrorEntry("secret", ctx)?.p_message, "Unknown error");
    assert.equal(appErrorEntry(null, ctx)?.p_code, "");
  });
});
