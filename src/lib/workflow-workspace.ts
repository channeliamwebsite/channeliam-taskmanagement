// Pure rules for the shared workflow workspace (074): writing submissions
// stored as stage comments, and which submission is the approved deliverable.

/** Marks a task comment on a WRITING stage as a writing submission (JSON body follows). */
export const WRITING_PREFIX = "Writing submission: ";
export const WRITING_LIMITS = { headline: 300, caption: 2200, body: 6000 } as const;

export type Writing = { headline: string; caption: string; body: string };

/** Trims and validates writing; at least one field is required. */
export function cleanWriting(input: unknown): { ok: true; writing: Writing } | { ok: false; error: string } {
  const raw = (input ?? {}) as Record<string, unknown>;
  const out = {} as Writing;
  for (const key of ["headline", "caption", "body"] as const) {
    const value = typeof raw[key] === "string" ? (raw[key] as string).replace(/\r\n/g, "\n").trim() : "";
    if (value.length > WRITING_LIMITS[key]) return { ok: false, error: `The ${key === "body" ? "description" : key} is limited to ${WRITING_LIMITS[key]} characters.` };
    out[key] = value;
  }
  if (!out.headline && !out.caption && !out.body) return { ok: false, error: "Write a headline, caption or description before submitting." };
  return { ok: true, writing: out };
}

export function encodeWriting(w: Writing) {
  return WRITING_PREFIX + JSON.stringify(w);
}

/** The writing in a comment, or null when the comment is not a (valid) writing submission. */
export function decodeWriting(comment: string): Writing | null {
  if (!comment.startsWith(WRITING_PREFIX)) return null;
  try {
    const parsed = cleanWriting(JSON.parse(comment.slice(WRITING_PREFIX.length)));
    return parsed.ok ? parsed.writing : null;
  } catch {
    return null;
  }
}

/** Text placed on the clipboard for posting: caption first, then the rest. */
export function writingForClipboard(w: Writing) {
  return w.caption || [w.headline, w.body].filter(Boolean).join("\n\n");
}

type Entry = { type: string; at: string };

/**
 * The approved submission of a stage: the newest submission made before the
 * newest approval, provided no send-back or new submission followed that
 * approval (a reopened stage has no approved deliverable until approved again).
 */
export function approvedSubmission<T extends Entry>(entriesNewestFirst: T[]): T | null {
  const approvedAt = entriesNewestFirst.findIndex((e) => e.type === "APPROVED");
  if (approvedAt < 0) return null;
  if (entriesNewestFirst.slice(0, approvedAt).some((e) => e.type === "SUBMITTED" || e.type === "CHANGES")) return null;
  return entriesNewestFirst.slice(approvedAt + 1).find((e) => e.type === "SUBMITTED") ?? null;
}

/**
 * The current version of a handed-off step: its approved submission with later
 * corrections by the owner applied (newest text wins, added files join).
 */
export function withRevisions<A, S extends { attachments: A[]; writing: Writing | null }>(
  approved: S | null,
  revisionsNewestFirst: { attachments: A[]; writing: Writing | null }[],
): S | null {
  if (!approved || !revisionsNewestFirst.length) return approved;
  return {
    ...approved,
    writing: revisionsNewestFirst.find((r) => r.writing)?.writing ?? approved.writing,
    attachments: [...approved.attachments, ...[...revisionsNewestFirst].reverse().flatMap((r) => r.attachments)],
  };
}

export type PhaseState = "done" | "active" | "waiting";
/** Writing → Creative → Posting → Completed indicator from stage/publication states. */
export function workspacePhases(input: {
  writing: string[]; creative: string[]; publications: { publishedAt: string | null; verifiedAt: string | null }[]; completed: boolean;
}): { key: "WRITING" | "CREATIVE" | "POSTING" | "COMPLETED"; label: string; state: PhaseState }[] {
  const done = (s: string[]) => s.length > 0 && s.every((x) => x === "COMPLETED" || x === "CANCELLED");
  const wDone = input.writing.length === 0 || done(input.writing);
  const cDone = input.creative.length === 0 || done(input.creative);
  const pDone = input.completed || (input.publications.length > 0 && input.publications.every((p) => p.publishedAt));
  const state = (isDone: boolean, before: boolean): PhaseState => (isDone ? "done" : before ? "active" : "waiting");
  return [
    { key: "WRITING", label: "Writing", state: state(wDone, true) },
    { key: "CREATIVE", label: "Creative", state: state(cDone && wDone, wDone || input.creative.some((x) => x !== "TODO")) },
    { key: "POSTING", label: "Publishing", state: state(pDone, wDone && cDone) },
    { key: "COMPLETED", label: "Completed", state: input.completed ? "done" : "waiting" },
  ];
}
