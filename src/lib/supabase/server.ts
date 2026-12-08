import "server-only";

import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";
import { connection } from "next/server";

import type { Database } from "@/types/database";

import { getSupabaseAnonKey, getSupabaseUrl } from "./env";

/**
 * Supabase client for Server Components, Server Functions and Route Handlers.
 * Acts as the signed-in user (anon key + session cookie), so RLS applies.
 * Create a new client per request; never share one across requests.
 */
export async function createClient() {
  const cookieStore = await cookies();
  // Auth/session data is per-request: never let it run during (runtime)
  // prerendering, where Supabase's use of Date.now() is rejected.
  await connection();

  return createServerClient<Database>(getSupabaseUrl(), getSupabaseAnonKey(), {
    ...(process.env.PERF_TRACE === "1" ? { global: { fetch: tracedFetch } } : {}),
    cookies: {
      getAll() {
        return cookieStore.getAll();
      },
      setAll(cookiesToSet) {
        try {
          cookiesToSet.forEach(({ name, value, options }) =>
            cookieStore.set(name, value, options),
          );
        } catch {
          // Called from a Server Component, where cookies are read-only.
          // Safe to ignore: the proxy refreshes the session on every request.
        }
      },
    },
  });
}

/**
 * PERF_TRACE=1 only (never set in production): logs each Supabase request's
 * path (no query values, no headers) and duration, for page-speed baselines.
 */
const tracedFetch: typeof fetch = async (input, init) => {
  const started = performance.now();
  const response = await fetch(input, init);
  const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
  console.log(`[perf] @${Math.round(started)} ${init?.method ?? "GET"} ${url.pathname} ${Math.round(performance.now() - started)}ms`);
  return response;
};
