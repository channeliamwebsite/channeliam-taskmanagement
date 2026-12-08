import "server-only";

import { revalidatePath } from "next/cache";

/**
 * Called by every Server Action after it changes data (in place of
 * `refresh()` from next/cache, which only re-renders the current route).
 *
 * The browser keeps recently visited pages for a short time
 * (`experimental.staleTimes.dynamic` in next.config.ts) so switching between
 * tabs is instant. Revalidating the root layout re-renders the current page
 * immediately AND drops every page the browser is holding, so no other tab
 * can show data from before the change. The app uses no "use cache", so this
 * invalidates nothing on the server.
 */
export function refresh(): void {
  revalidatePath("/", "layout");
}
