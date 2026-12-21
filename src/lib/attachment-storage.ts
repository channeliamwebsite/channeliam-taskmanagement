import "server-only";

import type { SupabaseClient } from "@supabase/supabase-js";

import type { Database } from "@/types/database";

import { VERIFICATION_BUCKET } from "./verification-attachments";

/**
 * Storage adapter for verification images. The UI and actions only use this
 * interface, so another provider (e.g. Cloudinary) can be added later without
 * touching them. The Supabase implementation runs with the caller's client,
 * so storage RLS (task access) applies to every signed URL and removal.
 */
export type AttachmentStorage = {
  signedUrls(paths: string[], seconds: number): Promise<Map<string, string>>;
  signedUrl(path: string, seconds: number, downloadName?: string): Promise<string | null>;
  remove(paths: string[]): Promise<{ removed: number; error: string | null }>;
};

export function supabaseAttachmentStorage(client: SupabaseClient<Database>): AttachmentStorage {
  const bucket = () => client.storage.from(VERIFICATION_BUCKET);
  return {
    async signedUrls(paths, seconds) {
      const out = new Map<string, string>();
      if (!paths.length) return out;
      const { data } = await bucket().createSignedUrls(paths, seconds);
      for (const row of data ?? []) if (row.path && row.signedUrl && !row.error) out.set(row.path, row.signedUrl);
      return out;
    },
    async signedUrl(path, seconds, downloadName) {
      const { data } = await bucket().createSignedUrl(path, seconds, downloadName ? { download: downloadName } : undefined);
      return data?.signedUrl ?? null;
    },
    async remove(paths) {
      if (!paths.length) return { removed: 0, error: null };
      const { data, error } = await bucket().remove(paths);
      return { removed: data?.length ?? 0, error: error?.message ?? null };
    },
  };
}
