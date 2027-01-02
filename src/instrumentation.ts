import type { Instrumentation } from "next";

import { appErrorEntry } from "@/lib/app-errors";

/**
 * Records server errors for the Developer diagnostics page (081): route
 * pattern, error code and a redacted message only. Logging never throws, and
 * the request keeps its own error handling.
 */
export const onRequestError: Instrumentation.onRequestError = async (error, _request, context) => {
  if (process.env.NEXT_RUNTIME === "edge" || !process.env.SUPABASE_SERVICE_ROLE_KEY) return;
  const entry = appErrorEntry(error, context);
  if (!entry) return;
  try {
    const { createAdminClient } = await import("@/lib/supabase/admin");
    const { error: failed } = await createAdminClient().rpc("log_app_error", entry).abortSignal(AbortSignal.timeout(3000));
    if (failed) console.error("[errors] not recorded:", failed.code ?? "no-code", failed.message);
  } catch {
    console.error("[errors] not recorded");
  }
};
