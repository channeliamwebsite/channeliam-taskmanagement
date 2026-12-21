"use client";

import { Download, ExternalLink, ImageOff, Loader2, Maximize2 } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { getAttachmentUrl } from "@/lib/actions/verification";
import type { VerificationAttachment } from "@/lib/data/verification";
import { formatBytes } from "@/lib/verification-attachments";

const when = (iso: string) => new Date(iso).toLocaleString("en-IN", { day: "numeric", month: "short", hour: "numeric", minute: "2-digit" });

function ImageCard({ a }: { a: VerificationAttachment }) {
  const [preview, setPreview] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const fetchUrl = (download: boolean) =>
    start(async () => {
      const r = await getAttachmentUrl(a.id, download);
      if (!r.ok) return void toast.error(r.error);
      if (download) window.location.assign(r.data.url);
      else setPreview(r.data.url);
    });

  if (a.expired)
    return (
      <div className="flex flex-col items-center justify-center gap-1 rounded-lg border border-dashed border-border p-3 text-center text-xs text-muted-foreground">
        <ImageOff className="size-5" aria-hidden="true" />
        <span className="font-medium text-foreground">{a.name}</span>
        This attachment has expired and is no longer available.
      </div>
    );
  return (
    <div className="grid gap-1.5 rounded-lg border border-border/70 p-2">
      <button type="button" className="group relative overflow-hidden rounded" onClick={() => fetchUrl(false)} aria-label={`Preview ${a.name}`}>
        {a.url ? (
          // eslint-disable-next-line @next/next/no-img-element -- short-lived signed URL from a private bucket
          <img src={a.url} alt={a.description ?? a.name} className="aspect-video w-full bg-muted object-cover" loading="lazy" />
        ) : (
          <span className="flex aspect-video w-full items-center justify-center bg-muted text-xs text-muted-foreground">Preview unavailable</span>
        )}
        <Maximize2 className="absolute top-1.5 right-1.5 size-4 text-white opacity-0 drop-shadow group-hover:opacity-100" aria-hidden="true" />
      </button>
      <span className="truncate text-sm font-medium" title={a.name}>{a.name}</span>
      {a.description ? <span className="text-xs">{a.description}</span> : null}
      <span className="text-xs text-muted-foreground">
        {formatBytes(a.sizeBytes)}{a.expiresAt ? ` · Available until ${when(a.expiresAt)}` : ""}
      </span>
      <Button size="sm" variant="outline" className="h-7" disabled={pending} onClick={() => fetchUrl(true)}>
        {pending ? <Loader2 className="animate-spin" /> : <Download aria-hidden="true" />} Download
      </Button>
      <Dialog open={preview !== null} onOpenChange={(o) => !o && setPreview(null)}>
        <DialogContent className="sm:max-w-4xl">
          <DialogHeader>
            <DialogTitle className="truncate">{a.name}</DialogTitle>
            <DialogDescription>{a.uploadedByName ?? "Someone"} · {when(a.createdAt)}{a.expiresAt ? ` · available until ${when(a.expiresAt)}` : ""}</DialogDescription>
          </DialogHeader>
          {/* eslint-disable-next-line @next/next/no-img-element -- short-lived signed URL */}
          {preview ? <img src={preview} alt={a.description ?? a.name} className="max-h-[75vh] w-full rounded object-contain" /> : null}
        </DialogContent>
      </Dialog>
    </div>
  );
}

/** Submitted images and links grouped by submission, newest first. */
export function VerificationAttachments({ attachments, stageTitles }: { attachments: VerificationAttachment[]; stageTitles: Record<string, string> }) {
  if (!attachments.length) return <p className="text-sm text-muted-foreground">No files or links have been submitted for verification yet.</p>;
  const groups = new Map<string, VerificationAttachment[]>();
  for (const a of attachments) {
    const key = `${a.taskId}:${a.submissionId ?? a.id}`;
    groups.set(key, [...(groups.get(key) ?? []), a]);
  }
  return (
    <div className="grid gap-5">
      {[...groups.values()].map((items) => {
        const first = items[0];
        const images = items.filter((a) => a.kind === "IMAGE");
        const links = items.filter((a) => a.kind === "LINK");
        return (
          <div key={`${first.taskId}:${first.submissionId ?? first.id}`} className="grid gap-2">
            <p className="text-xs text-muted-foreground">
              <span className="font-medium text-foreground">{stageTitles[first.taskId] ?? "Stage"}</span> · submitted by {first.uploadedByName ?? "—"} · {when(first.createdAt)}
            </p>
            {images.length ? (
              <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
                {images.map((a) => (
                  <ImageCard key={a.id} a={a} />
                ))}
              </div>
            ) : null}
            {links.length ? (
              <ul className="grid gap-1">
                {links.map((a) => (
                  <li key={a.id} className="text-sm">
                    <a href={a.url ?? undefined} target="_blank" rel="noopener noreferrer" className="inline-flex items-center gap-1 text-primary hover:underline">
                      <ExternalLink className="size-3.5" aria-hidden="true" /> {a.name}
                    </a>
                    {a.description ? <span className="text-muted-foreground"> — {a.description}</span> : null}
                  </li>
                ))}
              </ul>
            ) : null}
          </div>
        );
      })}
    </div>
  );
}
