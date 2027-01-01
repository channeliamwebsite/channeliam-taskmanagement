"use client";

import { Check, Copy, Download, ExternalLink, ImageOff, Loader2, Maximize2, Play } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { getAttachmentUrl } from "@/lib/actions/verification";
import type { StageAttachments, TimelineEntry, VerificationAttachment } from "@/lib/data/verification";
import { formatBytes } from "@/lib/verification-attachments";
import { formatDateTime } from "@/lib/domain";
import { type Writing, writingForClipboard } from "@/lib/workflow-workspace";

const when = (iso: string) => formatDateTime(iso);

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
        {a.url && a.kind === "VIDEO" ? (
          <span className="relative block">
            <video src={a.url} muted preload="metadata" className="aspect-video w-full bg-black object-cover" />
            <Play className="absolute inset-0 m-auto size-8 text-white drop-shadow" aria-hidden="true" />
          </span>
        ) : a.url ? (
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
        {a.uploadedByName ?? "—"} · {when(a.createdAt)}
        <br />
        {formatBytes(a.sizeBytes)}{a.expiresAt ? ` · Available until ${when(a.expiresAt)}` : " · Kept"}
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
          {preview && a.kind === "VIDEO" ? <video src={preview} controls autoPlay className="max-h-[75vh] w-full rounded bg-black" /> : null}
          {/* eslint-disable-next-line @next/next/no-img-element -- short-lived signed URL */}
          {preview && a.kind !== "VIDEO" ? <img src={preview} alt={a.description ?? a.name} className="max-h-[75vh] w-full rounded object-contain" /> : null}
        </DialogContent>
      </Dialog>
    </div>
  );
}

/** Image cards and links of one batch. */
export function AttachmentGrid({ items, empty }: { items: VerificationAttachment[]; empty?: string }) {
  if (!items.length) return empty ? <p className="text-sm text-muted-foreground">{empty}</p> : null;
  const images = items.filter((a) => a.kind !== "LINK");
  const links = items.filter((a) => a.kind === "LINK");
  return (
    <div className="grid gap-3">
      {images.length ? (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4">
          {images.map((a) => (
            <ImageCard key={a.id} a={a} />
          ))}
        </div>
      ) : null}
      {links.length ? (
        <ul className="grid gap-1.5">
          {links.map((a) => (
            <li key={a.id} className="rounded-lg border border-border/70 px-3 py-2 text-sm">
              <a href={a.url ?? undefined} target="_blank" rel="noopener noreferrer" className="inline-flex items-center gap-1.5 font-medium text-primary hover:underline">
                <ExternalLink className="size-3.5" aria-hidden="true" /> {a.name}
              </a>
              {a.description ? <span className="block text-xs text-muted-foreground">{a.description}</span> : null}
              <span className="block text-xs text-muted-foreground">{a.uploadedByName ?? "—"} · {when(a.createdAt)}</span>
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  );
}

const ENTRY_STYLE: Record<TimelineEntry["type"], { label: string; dot: string }> = {
  SUBMITTED: { label: "Submitted", dot: "bg-primary" },
  SHARED: { label: "Files shared", dot: "bg-muted-foreground" },
  REVISED: { label: "Edited after submitting", dot: "bg-primary" },
  CHANGES: { label: "Sent back", dot: "bg-amber-500" },
  APPROVED: { label: "Completed", dot: "bg-emerald-500" },
};

/** Employee submissions: per stage, newest first: submissions with files, send-backs with feedback, approval. */
export function SubmissionTimeline({ stages, showTitles = true }: { stages: StageAttachments[]; showTitles?: boolean }) {
  if (!stages.some((s) => s.entries.length)) return <p className="text-sm text-muted-foreground">Nothing has been submitted yet.</p>;
  return (
    <div className="grid gap-6">
      {stages
        .filter((s) => s.entries.length)
        .map((s) => (
          <div key={s.id} className="grid gap-3">
            {showTitles ? (
              <p className="text-sm font-medium">
                {s.title} <span className="font-normal text-muted-foreground">· {s.ownerName ?? "Unassigned"}</span>
              </p>
            ) : null}
            <ol className="grid gap-4 border-l border-border pl-4">
              {s.entries.map((e, i) => (
                <li key={`${e.type}-${e.at}-${i}`} className="relative grid gap-2">
                  <span className={`absolute top-1.5 -left-[21px] size-2.5 rounded-full ring-2 ring-background ${ENTRY_STYLE[e.type].dot}`} aria-hidden="true" />
                  <p className="text-xs text-muted-foreground">
                    <span className="font-medium text-foreground">{e.type === "SUBMITTED" ? `Submission ${e.round}` : ENTRY_STYLE[e.type].label}</span>
                    {e.type === "CHANGES" && e.by ? ` by ${e.by}` : ""} · {when(e.at)}
                  </p>
                  {e.type === "CHANGES" && e.feedback ? (
                    <blockquote className="rounded-lg border-l-2 border-amber-500 bg-amber-500/5 px-3 py-2 text-sm whitespace-pre-wrap">{e.feedback}</blockquote>
                  ) : null}
                  {(e.type === "SUBMITTED" || e.type === "REVISED") && e.writing ? <WritingView writing={e.writing} /> : null}
                  {e.type === "SUBMITTED" || e.type === "SHARED" || e.type === "REVISED" ? <AttachmentGrid items={e.attachments} empty={e.type === "SUBMITTED" && !e.writing ? "No files attached to this submission." : undefined} /> : null}
                </li>
              ))}
            </ol>
          </div>
        ))}
    </div>
  );
}

/** Copies text to the clipboard with feedback. */
export function CopyButton({ text, label = "Copy" }: { text: string; label?: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <Button
      type="button" size="sm" variant="outline" className="h-7"
      onClick={() =>
        navigator.clipboard.writeText(text).then(
          () => { setCopied(true); setTimeout(() => setCopied(false), 1500); },
          () => toast.error("Could not copy. Select the text and copy it manually."),
        )
      }
    >
      {copied ? <Check aria-hidden="true" /> : <Copy aria-hidden="true" />} {copied ? "Copied" : label}
    </Button>
  );
}

/** A writing submission: headline, caption and description, each copyable. */
export function WritingView({ writing, prominent }: { writing: Writing; prominent?: boolean }) {
  const part = (label: string, text: string) =>
    text ? (
      <div className="grid gap-1">
        <div className="flex items-center justify-between gap-2">
          <span className="text-xs font-medium tracking-wide text-muted-foreground uppercase">{label}</span>
          <CopyButton text={text} label={`Copy ${label.toLowerCase()}`} />
        </div>
        <p className={`text-sm whitespace-pre-wrap break-words ${label === "Headline" && prominent ? "text-base font-semibold" : ""}`}>{text}</p>
      </div>
    ) : null;
  return (
    <div className={`grid gap-3 rounded-lg border p-3 ${prominent ? "border-emerald-500/40 bg-emerald-500/5" : "border-border/70"}`}>
      {part("Headline", writing.headline)}
      {part("Caption", writing.caption)}
      {part("Description", writing.body)}
      {prominent ? <div><CopyButton text={writingForClipboard(writing)} label="Copy caption for posting" /></div> : null}
    </div>
  );
}
