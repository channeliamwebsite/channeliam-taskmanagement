/**
 * TEMPORARY -- delete after the daily_tracking_v2 check (also runs on Vercel).
 *
 * Calls public.daily_tracking and public.daily_tracking_v2 for the same
 * workspace with the signed-in user's own session (same server client, same
 * RLS as the app), then compares row counts, missing/extra (user, task) rows,
 * every field, and execution time (median of 3 runs each). Returns the full
 * report as plain text; the server log gets the PASS/FAIL summary only (no
 * task data).
 *
 *   Sign in as a Super Admin, then open:
 *   /dev/daily-tracking-compare                 (active workspace)
 *   /dev/daily-tracking-compare?workspace=<id>  (any workspace)
 *
 * Super Admin only: everyone else (signed in) gets 404; signed-out users are
 * sent to sign in. Read-only: RPC reads only, no writes.
 */
import { requireSession } from "@/lib/auth/dal";
import { getActiveWorkspace } from "@/lib/data/workspace";
import { fetchAllPages } from "@/lib/paginate";
import { createClient } from "@/lib/supabase/server";

type Row = Record<string, unknown> & { user_id: string; task_id: string };

export async function GET(request: Request) {
  const session = await requireSession();
  if (session.profile.role !== "SUPER_ADMIN") return new Response("Not found", { status: 404 });

  const url = new URL(request.url);
  const workspaceId = url.searchParams.get("workspace") ?? (await getActiveWorkspace())?.id;
  if (!workspaceId) return new Response("No workspace: pass ?workspace=<id>", { status: 400 });
  const runs = 3;

  const supabase = await createClient();
  // daily_tracking_v2 is not in the generated types yet; it is called with the
  // same argument and read with the same ordering/pagination as the app's call.
  const load = (fn: "daily_tracking" | "daily_tracking_v2") =>
    fetchAllPages(async (from, to) => {
      const { data, error } = await supabase
        .rpc(fn as "daily_tracking", { p_workspace_id: workspaceId })
        .order("user_id")
        .order("task_id")
        .range(from, to);
      if (error) throw new Error(`${fn}: ${error.code ?? ""} ${error.message}`);
      return data as unknown as Row[];
    });

  const timed = async (fn: "daily_tracking" | "daily_tracking_v2") => {
    const times: number[] = [];
    let rows: Row[] = [];
    for (let i = 0; i < runs; i++) {
      const t0 = performance.now();
      rows = await load(fn);
      times.push(performance.now() - t0);
    }
    times.sort((a, b) => a - b);
    return { rows, ms: times[Math.floor(times.length / 2)]!, all: times.map((t) => Math.round(t)) };
  };

  const lines: string[] = [];
  let v1: Awaited<ReturnType<typeof timed>>;
  let v2: Awaited<ReturnType<typeof timed>>;
  try {
    // Sequential, v1 first; the median of 3 runs keeps a cold first call from deciding the timing.
    v1 = await timed("daily_tracking");
    v2 = await timed("daily_tracking_v2");
  } catch (e) {
    const msg = `FAIL: ${e instanceof Error ? e.message : String(e)}`;
    console.log(`[daily-tracking-compare] ${msg}`);
    return new Response(msg + "\n", { status: 500, headers: { "content-type": "text/plain; charset=utf-8" } });
  }

  const key = (r: Row) => `${r.user_id}|${r.task_id}`;
  const a = new Map(v1.rows.map((r) => [key(r), r]));
  const b = new Map(v2.rows.map((r) => [key(r), r]));
  const missing = [...a.keys()].filter((k) => !b.has(k));
  const extra = [...b.keys()].filter((k) => !a.has(k));
  const dupes = v1.rows.length - a.size + (v2.rows.length - b.size);

  const columnsA = new Set(v1.rows.flatMap((r) => Object.keys(r)));
  const columnsB = new Set(v2.rows.flatMap((r) => Object.keys(r)));
  const onlyA = [...columnsA].filter((c) => !columnsB.has(c));
  const onlyB = [...columnsB].filter((c) => !columnsA.has(c));
  const shared = [...columnsA].filter((c) => columnsB.has(c));

  const fieldDiffs: string[] = [];
  const diffCount: Record<string, number> = {};
  for (const [k, ra] of a) {
    const rb = b.get(k);
    if (!rb) continue;
    for (const c of shared) {
      if (JSON.stringify(ra[c] ?? null) !== JSON.stringify(rb[c] ?? null)) {
        diffCount[c] = (diffCount[c] ?? 0) + 1;
        if (fieldDiffs.length < 50) fieldDiffs.push(`  ${k}  ${c}: v1=${JSON.stringify(ra[c] ?? null)}  v2=${JSON.stringify(rb[c] ?? null)}`);
      }
    }
  }
  const totalDiffs = Object.values(diffCount).reduce((s, n) => s + n, 0);

  const check = (ok: boolean, label: string) => lines.push(`${ok ? "PASS" : "FAIL"}  ${label}`);
  lines.push(`daily_tracking vs daily_tracking_v2 -- workspace ${workspaceId}`);
  check(v1.rows.length === v2.rows.length, `total records: v1=${v1.rows.length} v2=${v2.rows.length}`);
  check(missing.length === 0, `missing in v2 (user|task): ${missing.length}`);
  missing.slice(0, 20).forEach((k) => lines.push(`  - ${k}`));
  check(extra.length === 0, `extra in v2 (user|task): ${extra.length}`);
  extra.slice(0, 20).forEach((k) => lines.push(`  + ${k}`));
  check(dupes === 0, `duplicate (user|task) rows: ${dupes}`);
  check(onlyA.length === 0 && onlyB.length === 0, `same columns${onlyA.length ? `; only v1: ${onlyA.join(", ")}` : ""}${onlyB.length ? `; only v2: ${onlyB.join(", ")}` : ""}`);
  check(totalDiffs === 0, `field differences: ${totalDiffs}${totalDiffs ? " (" + Object.entries(diffCount).map(([c, n]) => `${c}=${n}`).join(", ") + ")" : ""}`);
  lines.push(...fieldDiffs);
  if (totalDiffs > fieldDiffs.length) lines.push(`  ... ${totalDiffs - fieldDiffs.length} more`);
  check(!("tracking" in diffCount), `tracking statuses identical${diffCount.tracking ? ` (${diffCount.tracking} differ)` : ""}`);
  lines.push(
    `TIME  v1 ${Math.round(v1.ms)} ms, v2 ${Math.round(v2.ms)} ms (median of ${runs}; v1 runs ${v1.all.join("/")}, v2 runs ${v2.all.join("/")})` +
      (v2.ms > 0 ? ` -> v2 is ${(v1.ms / v2.ms).toFixed(2)}x v1 speed` : ""),
  );
  const pass = lines.every((l) => !l.startsWith("FAIL"));
  lines.push(pass ? "RESULT: PASS -- daily_tracking_v2 matches daily_tracking" : "RESULT: FAIL -- see differences above");

  const report = lines.join("\n");
  // Server log: PASS/FAIL/TIME/RESULT lines only, never the per-row examples.
  console.log(`[daily-tracking-compare] workspace ${workspaceId}\n${lines.filter((l) => /^(PASS|FAIL|TIME|RESULT)/.test(l)).join("\n")}`);
  return new Response(report + "\n", { headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" } });
}
