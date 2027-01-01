"use client";

import { CheckCircle2, Loader2, Play, RotateCcw, Truck } from "lucide-react";
import { useState, useTransition, type ReactNode } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { approveTask, updateTaskStatus } from "@/lib/actions/tasks";
import { handoverWorkItem, requestChanges } from "@/lib/actions/workflow";

import type { Writing } from "@/lib/workflow-workspace";

import { EditSubmissionButton, SubmitForVerificationButton, SubmitWritingButton, type OwnFile } from "./verification-submit";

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

/** Optional: shows others that work has begun. Submitting or publishing never needs it. */
export function StartStageButton({ stageId, label = "Start" }: { stageId: string; label?: string }) {
  return <ActionButton label={label} icon={<Play aria-hidden="true" />} success="In progress" run={() => updateTaskStatus(stageId, "IN_PROGRESS")} />;
}

/**
 * Stage owner: submit straight away (submitting completes the step and moves
 * the item on; no approval), optionally mark it started first, and correct the
 * submission afterwards while the item is open.
 */
export function StageOwnerActions({ stageId, status, revision, kind, lastWriting, files, editable }: {
  stageId: string; status: string; revision?: boolean; kind?: string | null; lastWriting?: Writing | null;
  /** The owner's own current files, removable when editing. */
  files?: OwnFile[];
  /** The item is still open, so a submitted step can be corrected. */
  editable?: boolean;
}) {
  const complete = <ActionButton label="Mark completed" icon={<CheckCircle2 aria-hidden="true" />} variant="default" success="Step completed" run={() => updateTaskStatus(stageId, "COMPLETED")} />;
  if (status === "BLOCKED") return <StartStageButton stageId={stageId} label="Resume" />;
  if (status === "TODO" || status === "IN_PROGRESS")
    return (
      <span className="flex flex-wrap justify-end gap-1.5">
        {status === "TODO" ? <StartStageButton stageId={stageId} /> : null}
        {kind === "WRITING" ? (
          <SubmitWritingButton stageId={stageId} revision={revision} initial={lastWriting} />
        ) : (
          <SubmitForVerificationButton stageId={stageId} revision={revision} creative={kind === "CREATIVE"} />
        )}
      </span>
    );
  if (status === "IN_REVIEW") return complete;
  if (status === "COMPLETED" && editable && (kind === "WRITING" || kind === "CREATIVE"))
    return <EditSubmissionButton stageId={stageId} writing={kind === "WRITING" ? lastWriting ?? { headline: "", caption: "", body: "" } : null} files={files ?? []} />;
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
