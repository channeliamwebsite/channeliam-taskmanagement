// Pure rules for temporary verification attachments (073). Shared by the
// browser uploader, server actions and tests; the database re-checks all of it.

export const VERIFICATION_BUCKET = "verification-attachments";
export const MAX_IMAGE_BYTES = 10 * 1024 * 1024;
export const MAX_ITEMS = 20;
export const IMAGE_TYPES = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" } as const;
export type ImageMime = keyof typeof IMAGE_TYPES;
export const DEFAULT_RETENTION_HOURS = 12;
/** Marks a task comment as reviewer feedback for a send-back (shown in the revision history). */
export const FEEDBACK_PREFIX = "Changes requested: ";

export type SubmissionItem =
  | { kind: "IMAGE"; path: string; name: string; description?: string | null }
  | { kind: "LINK"; url: string; name?: string | null; description?: string | null };

export function isImageMime(type: string): type is ImageMime {
  return Object.hasOwn(IMAGE_TYPES, type);
}

/** Reason the file cannot be uploaded, or null when it is acceptable. */
export function imageProblem(file: { type: string; size: number }): string | null {
  if (!isImageMime(file.type)) return "Only JPG, PNG or WebP images can be attached.";
  if (file.size <= 0) return "The file is empty.";
  if (file.size > MAX_IMAGE_BYTES) return "Images must be 10 MB or smaller.";
  return null;
}

/** Normalised https URL, or null when the text is not a valid https link. */
export function cleanHttpsUrl(text: string): string | null {
  const value = text.trim();
  if (!value || value.length > 2000) return null;
  try {
    const url = new URL(value);
    if (url.protocol !== "https:" || !url.hostname.includes(".")) return null;
    return url.toString();
  } catch {
    return null;
  }
}

const UUID = "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}";
const PATH = new RegExp(`^(${UUID})/${UUID}\\.(jpg|png|webp)$`, "i");

/** Storage path for a new image of a task: "<task>/<random uuid>.<ext>". */
export function imagePath(taskId: string, mime: ImageMime, id: string = crypto.randomUUID()) {
  return `${taskId}/${id}.${IMAGE_TYPES[mime]}`;
}

export function pathBelongsToTask(path: string, taskId: string) {
  const m = PATH.exec(path);
  return Boolean(m && m[1].toLowerCase() === taskId.toLowerCase());
}

/** Validates a submission before it is sent to the database. */
export function validateSubmission(taskId: string, items: unknown): { ok: true; items: SubmissionItem[] } | { ok: false; error: string } {
  if (!Array.isArray(items) || items.length === 0) return { ok: true, items: [] };
  if (items.length > MAX_ITEMS) return { ok: false, error: `Attach at most ${MAX_ITEMS} items.` };
  const out: SubmissionItem[] = [];
  for (const raw of items as Record<string, unknown>[]) {
    const description = typeof raw?.description === "string" ? raw.description.trim().slice(0, 500) || null : null;
    if (raw?.kind === "IMAGE" && typeof raw.path === "string" && pathBelongsToTask(raw.path, taskId)) {
      const name = typeof raw.name === "string" && raw.name.trim() ? raw.name.trim().slice(0, 200) : "image";
      out.push({ kind: "IMAGE", path: raw.path, name, description });
    } else if (raw?.kind === "LINK" && typeof raw.url === "string") {
      const url = cleanHttpsUrl(raw.url);
      if (!url) return { ok: false, error: "Links must be valid https:// URLs." };
      const name = typeof raw.name === "string" ? raw.name.trim().slice(0, 200) || null : null;
      out.push({ kind: "LINK", url, name, description });
    } else {
      return { ok: false, error: "One of the attachments is invalid. Remove it and try again." };
    }
  }
  return { ok: true, items: out };
}

/** Retention from VERIFICATION_ATTACHMENT_RETENTION_HOURS (1-168), default 12. */
export function retentionHours(env: string | undefined = process.env.VERIFICATION_ATTACHMENT_RETENTION_HOURS) {
  const n = Number(env);
  return Number.isInteger(n) && n >= 1 && n <= 168 ? n : DEFAULT_RETENTION_HOURS;
}

export function isExpired(a: { expiresAt: string | null; expiredAt: string | null }, now = Date.now()) {
  return Boolean(a.expiredAt) || (a.expiresAt !== null && new Date(a.expiresAt).getTime() <= now);
}

export function formatBytes(bytes: number | null) {
  if (!bytes) return "";
  return bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}
