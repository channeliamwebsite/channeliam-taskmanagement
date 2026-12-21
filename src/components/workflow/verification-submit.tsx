"use client";

import { ImagePlus, Link2, Loader2, RotateCw, Send, X } from "lucide-react";
import { useRef, useState, useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { createClient } from "@/lib/supabase/client";
import { discardUploads, submitForVerification } from "@/lib/actions/verification";
import { MAX_ITEMS, VERIFICATION_BUCKET, cleanHttpsUrl, formatBytes, imagePath, imageProblem, type ImageMime, type SubmissionItem } from "@/lib/verification-attachments";

type ImageRow = { key: string; file: File; preview: string; path: string; progress: number; state: "uploading" | "done" | "error"; error?: string; description: string };
type LinkRow = { key: string; url: string; name: string; description: string };

/** Uploads straight to the private bucket with the user's session (storage RLS), reporting progress. */
function uploadImage(path: string, file: File, onProgress: (pct: number) => void): Promise<void> {
  return createClient()
    .auth.getSession()
    .then(({ data }) => {
      const token = data.session?.access_token;
      if (!token) throw new Error("Your session has expired. Sign in again.");
      return new Promise<void>((resolve, reject) => {
        const xhr = new XMLHttpRequest();
        xhr.open("POST", `${process.env.NEXT_PUBLIC_SUPABASE_URL}/storage/v1/object/${VERIFICATION_BUCKET}/${path}`);
        xhr.setRequestHeader("Authorization", `Bearer ${token}`);
        xhr.setRequestHeader("apikey", process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ?? "");
        xhr.setRequestHeader("Content-Type", file.type);
        xhr.setRequestHeader("x-upsert", "false");
        xhr.upload.onprogress = (e) => e.lengthComputable && onProgress(Math.round((e.loaded / e.total) * 100));
        xhr.onload = () => (xhr.status >= 200 && xhr.status < 300 ? resolve() : reject(new Error(xhr.status === 413 ? "Images must be 10 MB or smaller." : "Upload failed.")));
        xhr.onerror = () => reject(new Error("Network error. Retry the upload."));
        xhr.send(file);
      });
    });
}

/** Stage owner: send work for verification with optional images and https links. */
export function SubmitForVerificationButton({ stageId, retentionHours }: { stageId: string; retentionHours: number }) {
  const [open, setOpen] = useState(false);
  const [images, setImages] = useState<ImageRow[]>([]);
  const [links, setLinks] = useState<LinkRow[]>([]);
  const [linkUrl, setLinkUrl] = useState("");
  const [linkName, setLinkName] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [dragging, setDragging] = useState(false);
  const [pending, start] = useTransition();
  const input = useRef<HTMLInputElement>(null);

  const patch = (key: string, p: Partial<ImageRow>) => setImages((rows) => rows.map((r) => (r.key === key ? { ...r, ...p } : r)));

  const send = (row: ImageRow) => {
    patch(row.key, { state: "uploading", progress: 0, error: undefined });
    uploadImage(row.path, row.file, (progress) => patch(row.key, { progress }))
      .then(() => patch(row.key, { state: "done", progress: 100 }))
      .catch((e: Error) => patch(row.key, { state: "error", error: e.message }));
  };

  const addFiles = (files: FileList | File[]) => {
    setError(null);
    const room = MAX_ITEMS - images.length - links.length;
    const list = [...files].slice(0, Math.max(0, room));
    if (files.length > list.length) setError(`You can attach up to ${MAX_ITEMS} items.`);
    for (const file of list) {
      const problem = imageProblem(file);
      if (problem) {
        setError(`${file.name}: ${problem}`);
        continue;
      }
      const row: ImageRow = { key: crypto.randomUUID(), file, preview: URL.createObjectURL(file), path: imagePath(stageId, file.type as ImageMime), progress: 0, state: "uploading", description: "" };
      setImages((rows) => [...rows, row]);
      send(row);
    }
  };

  const removeImage = (row: ImageRow) => {
    URL.revokeObjectURL(row.preview);
    setImages((rows) => rows.filter((r) => r.key !== row.key));
    if (row.state !== "error") void discardUploads(stageId, [row.path]);
  };

  const addLink = () => {
    const url = cleanHttpsUrl(linkUrl);
    if (!url) return setError("Enter a valid https:// link.");
    if (images.length + links.length >= MAX_ITEMS) return setError(`You can attach up to ${MAX_ITEMS} items.`);
    setLinks((rows) => [...rows, { key: crypto.randomUUID(), url, name: linkName.trim(), description: "" }]);
    setLinkUrl("");
    setLinkName("");
    setError(null);
  };

  const reset = (discard: boolean) => {
    if (discard) {
      const paths = images.filter((r) => r.state !== "error").map((r) => r.path);
      if (paths.length) void discardUploads(stageId, paths);
    }
    images.forEach((r) => URL.revokeObjectURL(r.preview));
    setImages([]);
    setLinks([]);
    setError(null);
  };

  const uploading = images.some((r) => r.state === "uploading");
  const failed = images.some((r) => r.state === "error");

  const submit = () =>
    start(async () => {
      setError(null);
      const items: SubmissionItem[] = [
        ...images.map((r) => ({ kind: "IMAGE" as const, path: r.path, name: r.file.name, description: r.description || null })),
        ...links.map((l) => ({ kind: "LINK" as const, url: l.url, name: l.name || null, description: l.description || null })),
      ];
      const r = await submitForVerification(stageId, items);
      if (!r.ok) return setError(r.error);
      toast.success("Submitted for verification");
      reset(false);
      setOpen(false);
    });

  return (
    <>
      <Button size="sm" variant="outline" className="h-8" onClick={() => setOpen(true)}>
        <Send aria-hidden="true" /> Submit for review
      </Button>
      <Dialog
        open={open}
        onOpenChange={(o) => {
          if (pending) return;
          if (!o) reset(true);
          setOpen(o);
        }}
      >
        <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-xl">
          <DialogHeader>
            <DialogTitle>Send for verification</DialogTitle>
            <DialogDescription>Attach final images and reference links (optional). Images stay available for {retentionHours} hours, then are deleted automatically; the verification history is kept.</DialogDescription>
          </DialogHeader>
          <div className="grid gap-4">
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}

            <div
              role="button"
              tabIndex={0}
              onClick={() => input.current?.click()}
              onKeyDown={(e) => (e.key === "Enter" || e.key === " ") && input.current?.click()}
              onDragOver={(e) => {
                e.preventDefault();
                setDragging(true);
              }}
              onDragLeave={() => setDragging(false)}
              onDrop={(e) => {
                e.preventDefault();
                setDragging(false);
                addFiles(e.dataTransfer.files);
              }}
              className={`flex cursor-pointer flex-col items-center gap-1 rounded-lg border border-dashed px-4 py-6 text-center text-sm transition-colors ${dragging ? "border-primary bg-primary/5" : "border-border hover:bg-accent/40"}`}
            >
              <ImagePlus className="size-5 text-muted-foreground" aria-hidden="true" />
              <span className="font-medium">Drop images here or click to choose</span>
              <span className="text-xs text-muted-foreground">JPG, PNG or WebP · up to 10 MB each</span>
              <input
                ref={input}
                type="file"
                accept="image/jpeg,image/png,image/webp"
                multiple
                hidden
                onChange={(e) => {
                  if (e.target.files) addFiles(e.target.files);
                  e.target.value = "";
                }}
              />
            </div>

            {images.length ? (
              <ul className="grid gap-2">
                {images.map((r) => (
                  <li key={r.key} className="grid grid-cols-[56px_1fr_auto] items-center gap-3 rounded-lg border border-border/70 p-2">
                    {/* eslint-disable-next-line @next/next/no-img-element -- local blob preview */}
                    <img src={r.preview} alt="" className="size-14 rounded object-cover" />
                    <div className="grid min-w-0 gap-1">
                      <span className="truncate text-sm font-medium">{r.file.name} <span className="text-xs font-normal text-muted-foreground">{formatBytes(r.file.size)}</span></span>
                      {r.state === "uploading" ? (
                        <div className="h-1.5 overflow-hidden rounded bg-muted" aria-label={`Uploading ${r.progress}%`}>
                          <div className="h-full bg-primary transition-all" style={{ width: `${r.progress}%` }} />
                        </div>
                      ) : r.state === "error" ? (
                        <span className="text-xs text-destructive">{r.error}</span>
                      ) : (
                        <Input value={r.description} maxLength={500} placeholder="Description (optional)" onChange={(e) => patch(r.key, { description: e.target.value })} className="h-7 text-xs" />
                      )}
                    </div>
                    <span className="flex gap-1">
                      {r.state === "error" ? (
                        <Button type="button" size="icon-sm" variant="ghost" aria-label={`Retry ${r.file.name}`} onClick={() => {
                          // New path: a request that failed after storing would otherwise conflict.
                          const next = { ...r, path: imagePath(stageId, r.file.type as ImageMime) };
                          patch(r.key, { path: next.path });
                          send(next);
                        }}>
                          <RotateCw aria-hidden="true" />
                        </Button>
                      ) : null}
                      <Button type="button" size="icon-sm" variant="ghost" aria-label={`Remove ${r.file.name}`} onClick={() => removeImage(r)} disabled={r.state === "uploading"}>
                        <X aria-hidden="true" />
                      </Button>
                    </span>
                  </li>
                ))}
              </ul>
            ) : null}

            <div className="grid gap-2">
              <span className="text-sm font-medium">Reference links</span>
              <div className="grid gap-2 sm:grid-cols-[1fr_1fr_auto]">
                <Input value={linkUrl} onChange={(e) => setLinkUrl(e.target.value)} placeholder="https://" className="h-9" aria-label="Link URL" onKeyDown={(e) => e.key === "Enter" && (e.preventDefault(), addLink())} />
                <Input value={linkName} onChange={(e) => setLinkName(e.target.value)} placeholder="Title (optional)" maxLength={200} className="h-9" aria-label="Link title" />
                <Button type="button" variant="outline" className="h-9" onClick={addLink}>
                  <Link2 aria-hidden="true" /> Add
                </Button>
              </div>
              {links.map((l) => (
                <div key={l.key} className="grid grid-cols-[1fr_auto] items-center gap-2 rounded-lg border border-border/70 p-2">
                  <div className="grid min-w-0 gap-1">
                    <a href={l.url} target="_blank" rel="noopener noreferrer" className="truncate text-sm text-primary hover:underline">{l.name || l.url}</a>
                    <Input value={l.description} maxLength={500} placeholder="Description (optional)" onChange={(e) => setLinks((rows) => rows.map((x) => (x.key === l.key ? { ...x, description: e.target.value } : x)))} className="h-7 text-xs" />
                  </div>
                  <Button type="button" size="icon-sm" variant="ghost" aria-label="Remove link" onClick={() => setLinks((rows) => rows.filter((x) => x.key !== l.key))}>
                    <X aria-hidden="true" />
                  </Button>
                </div>
              ))}
            </div>
          </div>
          <DialogFooter>
            <Button type="button" variant="outline" disabled={pending} onClick={() => (reset(true), setOpen(false))}>Cancel</Button>
            <Button type="button" disabled={pending || uploading || failed} onClick={submit}>
              {pending || uploading ? <Loader2 className="animate-spin" /> : <Send aria-hidden="true" />}
              {uploading ? "Uploading…" : failed ? "Retry or remove failed uploads" : "Submit for review"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
