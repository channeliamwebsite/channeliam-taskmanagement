// Route configuration shared by the proxy (edge of every request) and server
// code. Keep this file free of server-only imports.

export const LOGIN_ROUTE = "/login";
export const DEFAULT_AUTHENTICATED_ROUTE = "/my-day";
/** Where an accepted invitation lands (requires the session it creates). */
export const SET_PASSWORD_ROUTE = "/auth/set-password";

/** Request a password reset email (signed out). */
export const FORGOT_PASSWORD_ROUTE = "/auth/forgot-password";

/** Routes reachable without a session. Everything else requires sign-in. */
export const PUBLIC_ROUTES = [LOGIN_ROUTE, FORGOT_PASSWORD_ROUTE] as const;

/** Application areas. Listed explicitly so they are easy to audit. */
export const PROTECTED_ROUTES = [
  "/dashboard",
  "/tasks",
  "/projects",
  "/team",
  "/team-today",
  "/reports",
  "/settings",
] as const;

/** Reachable both signed in and signed out (no redirect either way). */
// /auth/callback finishes links whose session is in the URL fragment (browser only).
// /api/cron authenticates with CRON_SECRET itself (no user session).
// /api/push/deliver authenticates with PUSH_WEBHOOK_SECRET itself (called by the database).
export const NEUTRAL_ROUTES = ["/auth/signout", "/auth/confirm", "/auth/callback", "/api/cron", "/api/push/deliver"] as const;

/**
 * Supabase falls back to the Site URL ("/") when it cannot use the requested
 * redirect, and same-browser (?code=) or failed links carry their details in
 * the query string. Those must reach /auth/confirm untouched; otherwise the
 * sign-in redirect drops the query and the person sees the plain login form.
 * Returns the /auth/confirm URL (path + query) or null.
 */
export function authLinkRedirect(pathname: string, search: string): string | null {
  if (pathname !== "/" && pathname !== LOGIN_ROUTE) return null;
  const params = new URLSearchParams(search);
  if (!["code", "token_hash", "error_code"].some((k) => params.has(k))) return null;
  return `/auth/confirm?${params.toString()}`;
}

function matches(pathname: string, route: string) {
  return pathname === route || pathname.startsWith(`${route}/`);
}

export function isPublicRoute(pathname: string) {
  return PUBLIC_ROUTES.some((route) => matches(pathname, route));
}

export function isNeutralRoute(pathname: string) {
  return NEUTRAL_ROUTES.some((route) => matches(pathname, route));
}

/**
 * Deny by default: any route that is not public or neutral requires a
 * session, including the explicit PROTECTED_ROUTES and anything added later.
 */
export function requiresAuth(pathname: string) {
  return !isPublicRoute(pathname) && !isNeutralRoute(pathname);
}

/**
 * Sanitises a post-login redirect target so it can only point inside this app
 * (prevents open redirects such as `?next=//evil.example`).
 */
export function safeRedirectPath(next: string | null | undefined): string {
  if (!next || !next.startsWith("/") || next.startsWith("//") || next.includes("\\")) {
    return DEFAULT_AUTHENTICATED_ROUTE;
  }
  if (isPublicRoute(next) || isNeutralRoute(next)) {
    return DEFAULT_AUTHENTICATED_ROUTE;
  }
  return next;
}
