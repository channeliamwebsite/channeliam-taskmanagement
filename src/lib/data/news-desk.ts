import "server-only";

import { cache } from "react";

import type { Session } from "@/lib/auth/dal";
import { contentTypeOf, isNewsDeskEmployee, stageLabelOf, workspaceHrefOf, type NewsDeskInfo } from "@/lib/news-desk";
import { createClient } from "@/lib/supabase/server";

/** Whether the signed-in employee belongs to the News Desk (profile department, 062). */
export const isNewsDesk = cache(async (session: Session): Promise<boolean> => {
  if (session.profile.role !== "INDIVIDUAL") return false;
  const supabase = await createClient();
  const { data: me, error } = await supabase.from("profiles").select("department_id").eq("id", session.user.id).maybeSingle();
  if (error || !me?.department_id) {
    if (error) console.error("[data] news desk:", error.code, error.message);
    return false; // standard layout
  }
  const { data: dept } = await supabase.from("departments").select("code").eq("id", me.department_id).maybeSingle();
  return isNewsDeskEmployee(session.profile.role, dept?.code);
});

export type { NewsDeskInfo };

/**
 * Headline (the workflow item's title), content type and stage label for each
 * workflow stage in `tasks`, keyed by task id. Ordinary tasks get no entry.
 * Reads only what the viewer may already read (074 shared item policies).
 */
export async function newsDeskInfo(tasks: { id: string; parentTaskId: string | null; stageKind: string | null }[]): Promise<Map<string, NewsDeskInfo>> {
  const stages = tasks.filter((t) => t.stageKind && t.parentTaskId);
  const out = new Map<string, NewsDeskInfo>();
  if (!stages.length) return out;
  const parentIds = [...new Set(stages.map((t) => t.parentTaskId!))];
  const supabase = await createClient();
  const [parents, siblings] = await Promise.all([
    supabase.from("tasks").select("id, title").in("id", parentIds),
    supabase.from("tasks").select("parent_task_id, stage_kind, title").in("parent_task_id", parentIds).not("stage_kind", "is", null),
  ]);
  if (parents.error || siblings.error) {
    console.error("[data] news desk info:", parents.error?.message ?? siblings.error?.message);
  }
  const titleOf = new Map((parents.data ?? []).map((p) => [p.id, p.title]));
  const byParent = new Map<string, { stageKind: string | null; title: string }[]>();
  for (const s of siblings.data ?? []) {
    const list = byParent.get(s.parent_task_id!) ?? [];
    list.push({ stageKind: s.stage_kind, title: s.title });
    byParent.set(s.parent_task_id!, list);
  }
  for (const t of stages) {
    out.set(t.id, {
      headline: titleOf.get(t.parentTaskId!) ?? null,
      contentType: contentTypeOf(byParent.get(t.parentTaskId!) ?? []),
      stageLabel: stageLabelOf(t.stageKind),
      workspaceHref: workspaceHrefOf(t.parentTaskId, t.stageKind),
    });
  }
  return out;
}
