// What may be stored about a server error (app_error_log, 081). Pure, so the
// redaction is unit-tested: the log must never hold personal data.

export type AppErrorEntry = { p_route: string; p_kind: string; p_code: string; p_message: string; p_digest?: string };

const CONTROL_FLOW = /^(NEXT_|DYNAMIC_SERVER_USAGE|BAILOUT_)/;

function field(error: unknown, name: "digest" | "code" | "cause"): unknown {
  return typeof error === "object" && error !== null && name in error ? (error as Record<string, unknown>)[name] : undefined;
}

/** Removes what could identify a person: emails, ids, quoted values, query strings and long numbers. */
export function redact(text: string): string {
  return text
    .replace(/[^\s@"'<>()]+@[^\s@"'<>()]+\.[^\s@"'<>()]+/g, "[email]")
    .replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi, "[id]")
    .replace(/eyJ[\w-]+(\.[\w-]+)*/g, "[token]")
    .replace(/\?[^\s]*/g, "")
    .replace(/"[^"]*"|'[^']*'|`[^`]*`/g, "[value]")
    .replace(/=\([^)]*\)/g, "=[value]")
    .replace(/\d{5,}/g, "[number]")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 300);
}

/** The log entry for an error, or null for redirects and other framework signals. */
export function appErrorEntry(error: unknown, context: { routePath: string; routeType: string }): AppErrorEntry | null {
  const digest = field(error, "digest");
  if (typeof digest === "string" && CONTROL_FLOW.test(digest)) return null;
  const code = field(error, "code") ?? field(field(error, "cause"), "code");
  return {
    // The route's file pattern (/tasks/[taskId]), never the address that was opened.
    p_route: context.routePath.slice(0, 200) || "?",
    p_kind: context.routeType.slice(0, 40),
    p_code: typeof code === "string" && /^[\w-]{1,40}$/.test(code) ? code : "",
    p_message: redact(error instanceof Error ? error.message : "Unknown error") || "Unknown error",
    ...(typeof digest === "string" ? { p_digest: digest.slice(0, 100) } : {}),
  };
}
