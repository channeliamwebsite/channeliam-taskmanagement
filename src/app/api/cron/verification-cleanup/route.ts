import { timingSafeEqual } from "node:crypto";

import { supabaseAttachmentStorage } from "@/lib/attachment-storage";
import { createAdminClient } from "@/lib/supabase/admin";
import { retentionHours } from "@/lib/verification-attachments";

function authorised(header: string | null) {
  const secret = process.env.CRON_SECRET;
  if (!secret || !header) return false;
  const a = Buffer.from(header);
  const b = Buffer.from(`Bearer ${secret}`);
  return a.length === b.length && timingSafeEqual(a, b);
}

/**
 * Hourly (vercel.json cron): deletes expired verification images and orphaned
 * uploads from storage, then marks the rows expired. Rows are kept, so the
 * verification history stays. Safe to re-run: a row is marked only after its
 * object is removed, and removing a missing object is a no-op. Never touches
 * another bucket or an object referenced by an unexpired row (073 helper).
 */
export async function GET(request: Request) {
  if (!authorised(request.headers.get("authorization"))) return new Response("Unauthorized", { status: 401 });

  const admin = createAdminClient();
  const storage = supabaseAttachmentStorage(admin);
  const summary = { expiredRows: 0, orphanObjects: 0, removedObjects: 0, batches: 0, errors: [] as string[] };

  for (let batch = 0; batch < 10; batch++) {
    const { data, error } = await admin.rpc("verification_cleanup_candidates", { p_orphan_hours: retentionHours(), p_limit: 500 });
    if (error) {
      summary.errors.push(error.message);
      break;
    }
    if (!data.length) break;
    summary.batches++;
    const removal = await storage.remove(data.map((r) => r.storage_path));
    if (removal.error) {
      summary.errors.push(removal.error);
      break;
    }
    summary.removedObjects += removal.removed;
    const ids = data.flatMap((r) => (r.attachment_id ? [r.attachment_id] : []));
    summary.orphanObjects += data.length - ids.length;
    if (ids.length) {
      const { data: marked, error: markError } = await admin.rpc("mark_verification_attachments_expired", { p_ids: ids });
      if (markError) {
        summary.errors.push(markError.message);
        break;
      }
      summary.expiredRows += marked ?? 0;
    }
  }

  console.info("verification-cleanup", JSON.stringify(summary));
  return Response.json(summary, { status: summary.errors.length ? 500 : 200 });
}
