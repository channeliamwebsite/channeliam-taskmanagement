// News Desk view of workflow work (UI only). Pure (unit-tested).
//
// News Desk work is internal editorial work, so the employee-side tables show
// the news headline (the workflow item's title), the content type and the
// employee's own stage instead of client / project.

/** Content types recognised in stage titles, in display order ("Poster + Article"). */
const TYPES: { label: string; pattern: RegExp }[] = [
  { label: "Poster", pattern: /\b(poster|graphic|creative card|news card)\b/i },
  { label: "Carousel", pattern: /\bcarousel\b/i },
  { label: "Infographic", pattern: /\binfographic\b/i },
  { label: "Reel", pattern: /\b(reel|reels|short|shorts)\b/i },
  { label: "Video", pattern: /\bvideo\b/i },
  { label: "Article", pattern: /\b(article|write[- ]?up|story|content writing|news writing|copy)\b/i },
];

export type StageInfo = { stageKind: string | null; title: string };

/**
 * "Poster + Article", "Reel", ... from an item's stage titles. A writing stage
 * with no recognised word counts as an Article; anything else unrecognised adds
 * nothing. Posting stages are ignored. Null when nothing is recognised.
 */
export function contentTypeOf(stages: StageInfo[]): string | null {
  const found = new Set<string>();
  for (const s of stages) {
    if (s.stageKind === "PUBLISHING") continue;
    const hits = TYPES.filter((t) => t.pattern.test(s.title)).map((t) => t.label);
    if (hits.length) hits.forEach((h) => found.add(h));
    else if (s.stageKind === "WRITING") found.add("Article");
  }
  const labels = TYPES.map((t) => t.label).filter((l) => found.has(l));
  return labels.length ? labels.join(" + ") : null;
}

/** The employee's stage in plain words: Writing, Creative or Posting. */
export function stageLabelOf(stageKind: string | null): string | null {
  switch (stageKind) {
    case "WRITING": return "Writing";
    case "CREATIVE": return "Creative";
    case "PUBLISHING": return "Posting";
    case "REVIEW": return "Review";
    case "OTHER": return "Other";
    default: return null;
  }
}

/** Department code that marks the News Desk (departments.code, 062). */
export const NEWS_DESK_CODE = "NEWS";

export function isNewsDeskEmployee(role: string, departmentCode: string | null | undefined): boolean {
  return role === "INDIVIDUAL" && departmentCode === NEWS_DESK_CODE;
}

export type NewsDeskInfo = {
  headline: string | null;
  contentType: string | null;
  stageLabel: string | null;
  /** The shared workflow workspace of the stage's item (/workflow/<item>): brief, writing, references, files. */
  workspaceHref: string | null;
};

/** The shared workspace for a workflow stage, or null for an ordinary task. */
export function workspaceHrefOf(parentTaskId: string | null, stageKind: string | null): string | null {
  return parentTaskId && stageKind ? `/workflow/${parentTaskId}` : null;
}

/** Adds headline / content type / stage / workspace link to the rows that have them; other rows unchanged. */
export function withNewsDesk<T extends { id: string }>(rows: T[], info: Map<string, NewsDeskInfo>): (T & Partial<NewsDeskInfo>)[] {
  return rows.map((r) => {
    const i = info.get(r.id);
    return i ? { ...r, ...i } : r;
  });
}
