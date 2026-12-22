"use client";

import { CheckCircle2, Globe, Loader2, Play, RotateCcw, Truck } from "lucide-react";
import { useState, useTransition, type ReactNode } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { approveTask, updateTaskStatus } from "@/lib/actions/tasks";
import { handoverWorkItem, markPublished, requestChanges } from "@/lib/actions/workflow";

import type { Writing } from "@/lib/workflow-workspace";

import { SubmitForVerificationButton, SubmitWritingButton } from "./verification-submit";

type Result = { ok: true; data?: unknown } | { ok: false; error: string };

function ActionButton({ label, icon, run, success, variant = "outline" }: { label: string; icon: ReactNode; run: () => Promise<Result>; success: string; variant?: "outline" | "default" }) {
  const [pending, start] = useTransition();
  return (
    <Button
      size="sm"
      variant={variant}
      className="h-8"
      disabled={pending}
      onClick={() =>
        start(async () => {
          const r = await run();
          if (r.ok) toast.success(success);
          else toast.error(r.error);
        })
      }
    >
      {pending ? <Loader2 className="animate-spin" /> : icon}
      {label}
    </Button>
  );
}

/** Stage owner: start, submit for review, or mark completed (existing status action; RLS + 067 guard decide). */
export function StageOwnerActions({ stageId, status, retentionHours, revision, kind, lastWriting }: {
  stageId: string; status: string; retentionHours: number; revision?: boolean; kind?: string | null; lastWriting?: Writing | null;
}) {
  // 067: the owner may complete their own stage. Writing and Creative hand off
  // on submit (submit = complete), so they get no separate complete button.
  const handsOff = kind === "WRITING" || kind === "CREATIVE";
  const complete = <ActionButton label="Mark completed" icon={<CheckCircle2 aria-hidden="true" />} variant="default" success="Stage completed" run={() => updateTaskStatus(stageId, "COMPLETED")} />;
  if (status === "TODO" || status === "BLOCKED") return <ActionButton label="Start" icon={<Play aria-hidden="true" />} success="Started" run={() => updateTaskStatus(stageId, "IN_PROGRESS")} />;
  if (status === "IN_PROGRESS")
    return (
      <span className="flex flex-wrap justify-end gap-1.5">
        {kind === "WRITING" ? (
          <SubmitWritingButton stageId={stageId} revision={revision} initial={lastWriting} />
        ) : (
          <SubmitForVerificationButton stageId={stageId} retentionHours={retentionHours} revision={revision} allowVideo={kind === "CREATIVE"} handOff={handsOff} />
        )}
        {handsOff ? null : complete}
      </span>
    );
  if (status === "IN_REVIEW") return complete;
  return null;
}

/**
 * Admin / Operational Manager: send work back to its owner. No approval step:
 * Writing and Creative hand off on submit. A legacy stage still In review can
 * also be completed here (existing approveTask).
 */
export function StageReviewActions({ stageId, status }: { stageId: string; status: string }) {
  return (
    <span className="flex flex-wrap justify-end gap-1.5">
      {status === "IN_REVIEW" ? <ActionButton label="Mark completed" icon={<CheckCircle2 aria-hidden="true" />} success="Stage completed" run={() => approveTask(stageId)} /> : null}
      <RequestChangesButton stageId={stageId} />
    </span>
  );
}

/** Reviewer: send back with optional feedback the owner sees in the revision history. */
function RequestChangesButton({ stageId }: { stageId: string }) {
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  return (
    <>
      <Button size="sm" variant="outline" className="h-8" onClick={() => setOpen(true)}>
        <RotateCcw aria-hidden="true" /> Send back
      </Button>
      <Dialog open={open} onOpenChange={(o) => !pending && setOpen(o)}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>Send back for revision</DialogTitle>
            <DialogDescription>The stage reopens for its owner. Your feedback appears in the revision history.</DialogDescription>
          </DialogHeader>
          <form
            className="grid gap-4"
            onSubmit={(e) => {
              e.preventDefault();
              setError(null);
              start(async () => {
                const r = await requestChanges(stageId, note.trim() || null);
                if (!r.ok) return setError(r.error);
                toast.success("Sent back for revision");
                setNote("");
                setOpen(false);
              });
            }}
          >
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}
            <div className="grid gap-1.5">
              <Label htmlFor={`fb-${stageId}`}>Feedback (optional)</Label>
              <Textarea id={`fb-${stageId}`} value={note} onChange={(e) => setNote(e.target.value)} rows={4} maxLength={4000} placeholder="What should be changed?" />
            </div>
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setOpen(false)} disabled={pending}>Cancel</Button>
              <Button type="submit" disabled={pending}>{pending ? <Loader2 className="animate-spin" /> : null}Send back</Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </>
  );
}

export function HandoverButton({ itemId }: { itemId: string }) {
  return (
    <ActionButton
      label="Hand over to publishing"
      icon={<Truck aria-hidden="true" />}
      success="Publishing tasks created"
      run={async () => {
        const r = await handoverWorkItem(itemId);
        if (r.ok && r.data.created === 0) return { ok: false, error: "Nothing to hand over: every destination already has a publishing task." };
        return r;
      }}
    />
  );
}

/**
 * Coordinator: completes an item whose required posts are all published but
 * that is still open (items published before 075, when completion waited for a
 * second-person verification). New items complete on their own.
 */
export function CompleteWorkItemButton({ itemId }: { itemId: string }) {
  return <ActionButton label="Mark workflow completed" icon={<CheckCircle2 aria-hidden="true" />} variant="default" success="Workflow completed" run={() => updateTaskStatus(itemId, "COMPLETED")} />;
}

export function MarkPublishedButton({ publicationId, destination }: { publicationId: string; destination: string }) {
  const [open, setOpen] = useState(false);
  const [url, setUrl] = useState("");
  const [at, setAt] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  return (
    <>
      <Button size="sm" className="h-8" onClick={() => setOpen(true)}>
        <Globe aria-hidden="true" /> Mark published
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>Published on {destination}</DialogTitle>
            <DialogDescription>Records the post link and when it went live (now, unless you enter an earlier time), and completes your posting task. When every required platform is published, the workflow is completed.</DialogDescription>
          </DialogHeader>
          <form
            className="grid gap-4"
            onSubmit={(e) => {
              e.preventDefault();
              setError(null);
              start(async () => {
                const r = await markPublished(publicationId, url.trim() || null, at ? new Date(at).toISOString() : null);
                if (!r.ok) return setError(r.error);
                toast.success("Publishing recorded");
                setOpen(false);
              });
            }}
          >
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}
            <div className="grid gap-1.5">
              <Label htmlFor={`url-${publicationId}`}>Link to the live post</Label>
              <Input id={`url-${publicationId}`} value={url} onChange={(e) => setUrl(e.target.value)} placeholder="https://" className="h-9" />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor={`at-${publicationId}`}>Published at (leave empty for now)</Label>
              <Input id={`at-${publicationId}`} type="datetime-local" value={at} onChange={(e) => setAt(e.target.value)} className="h-9" />
            </div>
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setOpen(false)} disabled={pending}>Cancel</Button>
              <Button type="submit" disabled={pending}>{pending ? <Loader2 className="animate-spin" /> : null}Record publishing</Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </>
  );
}
