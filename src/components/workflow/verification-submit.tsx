"use client";

import { ImagePlus, Link2, Loader2, Paperclip, Pencil, RotateCw, Send, X } from "lucide-react";
import { useRef, useState, useTransition, type ReactNode } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { createClient } from "@/lib/supabase/client";
import { addReferenceMaterials, discardUploads, reviseSubmission, submitForVerification, submitWriting } from "@/lib/actions/verification";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { WRITING_LIMITS, type Writing } from "@/lib/workflow-workspace";
import { MAX_ITEMS, VERIFICATION_BUCKET, cleanHttpsUrl, formatBytes, imagePath, isVideoMime, mediaProblem, type MediaMime, type SubmissionItem } from "@/lib/verification-attachments";

type ImageRow = { key: string; file: File; preview: string; path: string; progress: number; state: "uploading" | "done" | "error"; error?: string; description: string };
type LinkRow = { key: string; url: string; name: string; description: string };
type Result = { ok: true } | { ok: false; error: string };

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

/**
 * Images + https links picker shared by every attachment dialog. Images upload
 * as soon as they are added (progress, retry, remove); `items()` returns what
 * to send to the server; `reset(true)` removes uploaded-but-unsent images.
 */
function useAttachmentPicker(taskId: string, allowVideo = false) {
  const [images, setImages] = useState<ImageRow[]>([]);
  const [links, setLinks] = useState<LinkRow[]>([]);
  const [linkUrl, setLinkUrl] = useState("");
  const [linkName, setLinkName] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [dragging, setDragging] = useState(false);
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
    const list = [...files].slice(0, Math.max(0, MAX_ITEMS - images.length - links.length));
    if (files.length > list.length) setError(`You can attach up to ${MAX_ITEMS} items.`);
    for (const file of list) {
      const problem = mediaProblem(file, allowVideo);
      if (problem) {
        setError(`${file.name}: ${problem}`);
        continue;
      }
      const row: ImageRow = { key: crypto.randomUUID(), file, preview: URL.createObjectURL(file), path: imagePath(taskId, file.type as MediaMime), progress: 0, state: "uploading", description: "" };
      setImages((rows) => [...rows, row]);
      send(row);
    }
  };
  const removeImage = (row: ImageRow) => {
    URL.revokeObjectURL(row.preview);
    setImages((rows) => rows.filter((r) => r.key !== row.key));
    if (row.state !== "error") void discardUploads(taskId, [row.path]);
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
      if (paths.length) void discardUploads(taskId, paths);
    }
    images.forEach((r) => URL.revokeObjectURL(r.preview));
    setImages([]);
    setLinks([]);
    setError(null);
  };
  const items = (): SubmissionItem[] => [
    ...images.map((r) => ({ kind: isVideoMime(r.file.type) ? ("VIDEO" as const) : ("IMAGE" as const), path: r.path, name: r.file.name, description: r.description || null })),
    ...links.map((l) => ({ kind: "LINK" as const, url: l.url, name: l.name || null, description: l.description || null })),
  ];

  const ui = (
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
        <span className="font-medium">{allowVideo ? "Drop images or videos here, or click to choose" : "Drop images here or click to choose"}</span>
        <span className="text-xs text-muted-foreground">JPG, PNG or WebP up to 10 MB{allowVideo ? " · MP4, WebM or MOV up to 50 MB" : ""}</span>
        <input
          ref={input}
          type="file"
          accept={allowVideo ? "image/jpeg,image/png,image/webp,.jpg,.jpeg,.png,.webp,video/mp4,video/webm,video/quicktime,.mp4,.webm,.mov" : "image/jpeg,image/png,image/webp,.jpg,.jpeg,.png,.webp"}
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
              {isVideoMime(r.file.type) ? (
                <video src={r.preview} muted className="size-14 rounded bg-black object-cover" />
              ) : (
                // eslint-disable-next-line @next/next/no-img-element -- local blob preview
                <img src={r.preview} alt="" className="size-14 rounded object-cover" />
              )}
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
                  <Button
                    type="button"
                    size="icon-sm"
                    variant="ghost"
                    aria-label={`Retry ${r.file.name}`}
                    onClick={() => {
                      // New path: a request that failed after storing would otherwise conflict.
                      const next = { ...r, path: imagePath(taskId, r.file.type as MediaMime) };
                      patch(r.key, { path: next.path });
                      send(next);
                    }}
                  >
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
        <span className="text-sm font-medium">Links</span>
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
  );

  return {
    ui,
    items,
    reset,
    setError,
    empty: images.length + links.length === 0,
    uploading: images.some((r) => r.state === "uploading"),
    failed: images.some((r) => r.state === "error"),
  };
}

function AttachmentDialog(props: {
  taskId: string;
  trigger: { label: string; icon: React.ReactNode; variant?: "outline" | "default" };
  title: string;
  description: string;
  submitLabel: string;
  requireItems?: boolean;
  defaultOpen?: boolean;
  onOpen?: () => void;
  allowVideo?: boolean;
  /** Extra fields above the picker (e.g. writing); `ready` false blocks submit. */
  children?: ReactNode;
  ready?: boolean;
  run: (items: SubmissionItem[]) => Promise<Result>;
  success: string;
}) {
  const [open, setOpen] = useState(Boolean(props.defaultOpen));
  const [pending, start] = useTransition();
  const picker = useAttachmentPicker(props.taskId, props.allowVideo);
  const close = () => {
    picker.reset(true);
    setOpen(false);
  };
  const submit = () =>
    start(async () => {
      picker.setError(null);
      const r = await props.run(picker.items());
      if (!r.ok) return picker.setError(r.error);
      toast.success(props.success);
      picker.reset(false);
      setOpen(false);
    });
  const blocked = pending || picker.uploading || picker.failed || (props.requireItems && picker.empty) || props.ready === false;
  return (
    <>
      <Button size="sm" variant={props.trigger.variant ?? "outline"} className="h-8" onClick={() => { props.onOpen?.(); setOpen(true); }}>
        {props.trigger.icon} {props.trigger.label}
      </Button>
      <Dialog open={open} onOpenChange={(o) => (pending ? undefined : o ? setOpen(true) : close())}>
        <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-xl">
          <DialogHeader>
            <DialogTitle>{props.title}</DialogTitle>
            <DialogDescription>{props.description}</DialogDescription>
          </DialogHeader>
          {props.children}
          {picker.ui}
          <DialogFooter>
            <Button type="button" variant="outline" disabled={pending} onClick={close}>Cancel</Button>
            <Button type="button" disabled={blocked} onClick={submit}>
              {pending || picker.uploading ? <Loader2 className="animate-spin" /> : null}
              {picker.uploading ? "Uploading…" : picker.failed ? "Retry or remove failed uploads" : props.submitLabel}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}

/** Stage owner: submit work (first time or after it was sent back). Submitting completes the step; nobody has to approve it. */
export function SubmitForVerificationButton({ stageId, revision, creative }: { stageId: string; revision?: boolean; creative?: boolean }) {
  return (
    <AttachmentDialog
      taskId={stageId}
      trigger={{ label: revision ? "Resubmit" : creative ? "Submit design" : "Submit", icon: <Send aria-hidden="true" />, variant: "default" }}
      title={revision ? "Resubmit your work" : creative ? "Submit the design" : "Submit your work"}
      description="Add images, links and notes, then submit. The next person gets it straight away, and you can still edit it afterwards."
      submitLabel={revision ? "Resubmit" : "Submit"}
      allowVideo={creative}
      run={(items) => submitForVerification(stageId, items)}
      success="Submitted"
    />
  );
}

function WritingFields({ id, value, onChange }: { id: string; value: Writing; onChange: (next: Writing) => void }) {
  const field = (key: keyof Writing, label: string, rows: number) => (
    <div className="grid gap-1.5">
      <Label htmlFor={`w-${key}-${id}`}>{label} <span className="text-xs font-normal text-muted-foreground">{value[key].length}/{WRITING_LIMITS[key]}</span></Label>
      <Textarea id={`w-${key}-${id}`} rows={rows} maxLength={WRITING_LIMITS[key]} value={value[key]} onChange={(e) => onChange({ ...value, [key]: e.target.value })} />
    </div>
  );
  return (
    <div className="grid gap-3">
      {field("headline", "Headline", 2)}
      {field("caption", "Caption", 5)}
      {field("body", "Description and other copy", 5)}
      <span className="text-sm font-medium">Images <span className="font-normal text-muted-foreground">(optional)</span></span>
    </div>
  );
}
const hasText = (w: Writing) => Boolean(w.headline.trim() || w.caption.trim() || w.body.trim());

/** Writing owner: text and images together in one submission. */
export function SubmitWritingButton({ stageId, revision, initial }: { stageId: string; revision?: boolean; initial?: Writing | null }) {
  const [writing, setWriting] = useState<Writing>(initial ?? { headline: "", caption: "", body: "" });
  return (
    <AttachmentDialog
      taskId={stageId}
      trigger={{ label: revision ? "Resubmit" : "Submit text and images", icon: <Send aria-hidden="true" />, variant: "default" }}
      title={revision ? "Revise and resubmit" : "Submit text and images"}
      description="The next person gets it straight away, and you can still edit it afterwards."
      submitLabel={revision ? "Resubmit" : "Submit"}
      ready={hasText(writing)}
      run={(items) => submitWriting(stageId, writing, items)}
      success="Submitted"
    >
      <WritingFields id={stageId} value={writing} onChange={setWriting} />
    </AttachmentDialog>
  );
}

export type OwnFile = { id: string; name: string; kind: "IMAGE" | "VIDEO" | "LINK"; url: string | null };

/** Owner corrects a submitted step in place: change the text, add or remove images. The step stays submitted. */
export function EditSubmissionButton({ stageId, writing: current, files }: { stageId: string; writing: Writing | null; files: OwnFile[] }) {
  const [writing, setWriting] = useState<Writing | null>(current);
  const [removed, setRemoved] = useState<string[]>([]);
  const changedText = writing && current && (writing.headline !== current.headline || writing.caption !== current.caption || writing.body !== current.body);
  return (
    <AttachmentDialog
      taskId={stageId}
      trigger={{ label: writing ? "Edit text and images" : "Edit files", icon: <Pencil aria-hidden="true" /> }}
      title="Edit your submission"
      description="Changes are shared straight away. The step stays submitted and earlier text stays in the history."
      submitLabel="Save changes"
      allowVideo={!writing}
      ready={!writing || !changedText || hasText(writing)}
      onOpen={() => {
        setWriting(current);
        setRemoved([]);
      }}
      run={(items) => reviseSubmission(stageId, changedText ? writing : null, items, removed)}
      success="Changes saved"
    >
      {writing ? <WritingFields id={`edit-${stageId}`} value={writing} onChange={setWriting} /> : null}
      {files.length ? (
        <ul className="grid gap-2" aria-label="Submitted files">
          {files.map((f) => {
            const off = removed.includes(f.id);
            return (
              <li key={f.id} className="flex items-center gap-3 rounded-lg border border-border/70 p-2 text-sm">
                {f.kind === "IMAGE" && f.url ? (
                  // eslint-disable-next-line @next/next/no-img-element -- short-lived signed URL
                  <img src={f.url} alt="" className={`size-12 rounded object-cover ${off ? "opacity-40" : ""}`} />
                ) : (
                  <Paperclip className="size-4 text-muted-foreground" aria-hidden="true" />
                )}
                <span className={`min-w-0 flex-1 truncate ${off ? "text-muted-foreground line-through" : ""}`}>{f.name}</span>
                <Button type="button" size="sm" variant="ghost" onClick={() => setRemoved((r) => (off ? r.filter((x) => x !== f.id) : [...r, f.id]))}>
                  {off ? "Keep" : "Remove"}
                </Button>
              </li>
            );
          })}
        </ul>
      ) : null}
    </AttachmentDialog>
  );
}

/** Admin / Operational Manager: add reference images and links to a workflow item. */
export function AddReferenceButton({ itemId, retentionHours, defaultOpen }: { itemId: string; retentionHours: number; defaultOpen?: boolean }) {
  return (
    <AttachmentDialog
      taskId={itemId}
      trigger={{ label: "Add reference", icon: <Paperclip aria-hidden="true" /> }}
      title="Add reference materials"
      description={`Images and links every stage owner on this item can see. Images stay available for ${retentionHours} hours.`}
      submitLabel="Add to references"
      requireItems
      defaultOpen={defaultOpen}
      run={(items) => addReferenceMaterials(itemId, items)}
      success="Reference materials added"
    />
  );
}
