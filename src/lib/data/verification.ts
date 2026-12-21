import "server-only";

import { supabaseAttachmentStorage } from "@/lib/attachment-storage";
import { createClient } from "@/lib/supabase/server";
import { isExpired } from "@/lib/verification-attachments";

export type VerificationAttachment = {
  id: string;
  taskId: string;
  kind: "IMAGE" | "LINK";
  name: string;
  url: string | null; // LINK: the https URL; IMAGE: short-lived thumbnail URL (null once expired)
  description: string | null;
  sizeBytes: number | null;
  uploadedByName: string | null;
  createdAt: string;
  expiresAt: string | null;
  expired: boolean;
  submissionId: string | null;
};

const THUMB_SECONDS = 600;

/** Verification images and links on the given tasks, newest first (RLS: task access). */
export async function listVerificationAttachments(taskIds: string[]): Promise<VerificationAttachment[]> {
  if (!taskIds.length) return [];
  const supabase = await createClient();
  const { data, error } = await supabase
    .from("task_attachments")
    .select("id, task_id, kind, file_name, file_url, storage_path, description, file_size, created_at, expires_at, expired_at, submission_id, uploader:profiles!task_attachments_uploaded_by_fkey(full_name, email)")
    .in("task_id", taskIds.slice(0, 200))
    .in("kind", ["IMAGE", "LINK"])
    .order("created_at", { ascending: false })
    .limit(300);
  if (error) {
    console.error("Verification attachments failed to load", error);
    return [];
  }
  const now = Date.now();
  const live = data.filter((r) => r.kind === "IMAGE" && r.storage_path && !isExpired({ expiresAt: r.expires_at, expiredAt: r.expired_at }, now));
  const thumbs = await supabaseAttachmentStorage(supabase).signedUrls(live.map((r) => r.storage_path!), THUMB_SECONDS);
  return data.map((r) => {
    const expired = r.kind === "IMAGE" && isExpired({ expiresAt: r.expires_at, expiredAt: r.expired_at }, now);
    const uploader = r.uploader as { full_name: string | null; email: string | null } | null;
    return {
      id: r.id,
      taskId: r.task_id,
      kind: r.kind as "IMAGE" | "LINK",
      name: r.file_name,
      url: r.kind === "LINK" ? r.file_url : expired ? null : (thumbs.get(r.storage_path ?? "") ?? null),
      description: r.description,
      sizeBytes: r.file_size,
      uploadedByName: uploader?.full_name || uploader?.email || null,
      createdAt: r.created_at,
      expiresAt: r.expires_at,
      expired,
      submissionId: r.submission_id,
    };
  });
}
