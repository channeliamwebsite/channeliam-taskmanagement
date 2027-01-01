"use client";

import { Loader2, Pencil, Plus } from "lucide-react";
import { useState, useTransition, type FormEvent, type ReactNode } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Label } from "@/components/ui/label";
import { Input } from "@/components/ui/input";
import { NativeSelect } from "@/components/ui/native-select";
import { addPublications, updatePublicationPlan } from "@/lib/actions/workflow";
import { fromDateTimeInput, toDateTimeInput } from "@/lib/domain";
import { DESTINATION_LABELS, type Destination } from "@/lib/workflow";

import type { MemberOption } from "./new-work-item-button";
import { PlatformPicker } from "./platform-picker";


function PlanDialog({ trigger, title, description, onSave, children }: {
  trigger: (open: () => void) => ReactNode; title: string; description: string; onSave: () => Promise<{ ok: boolean; error?: string }>; children: ReactNode;
}) {
  const [open, setOpen] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  function submit(e: FormEvent) {
    e.preventDefault();
    setError(null);
    start(async () => {
      const r = await onSave();
      if (!r.ok) return setError(r.error ?? "Could not save.");
      toast.success("Publishing plan saved");
      setOpen(false);
    });
  }
  return (
    <>
      {trigger(() => setOpen(true))}
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{title}</DialogTitle>
            <DialogDescription>{description}</DialogDescription>
          </DialogHeader>
          <form className="grid gap-4" onSubmit={submit}>
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}
            {children}
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setOpen(false)} disabled={pending}>Cancel</Button>
              <Button type="submit" disabled={pending}>{pending ? <Loader2 className="animate-spin" /> : null}Save</Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </>
  );
}

function PublisherSelect({ id, value, onChange, members, disabled }: { id: string; value: string; onChange: (v: string) => void; members: MemberOption[]; disabled?: boolean }) {
  return (
    <NativeSelect id={id} value={value} onChange={(e) => onChange(e.target.value)} disabled={disabled} className="h-9">
      <option value="">Item coordinator (default)</option>
      {members.map((m) => (
        <option key={m.userId} value={m.userId}>{m.departmentName ? `${m.name} — ${m.departmentName}` : m.name}</option>
      ))}
    </NativeSelect>
  );
}

/** Edit publisher, schedule and required flag before publication (064 guard: managers only). */
export function EditPublicationButton({ publication, members }: {
  publication: { id: string; destination: Destination; assigneeId: string | null; scheduledAt: string | null; isRequired: boolean; taskId: string | null };
  members: MemberOption[];
}) {
  const p = publication;
  const [assigneeId, setAssigneeId] = useState(p.assigneeId ?? "");
  const [scheduledAt, setScheduledAt] = useState(toDateTimeInput(p.scheduledAt));
  const [required, setRequired] = useState(p.isRequired);
  const handedOver = !!p.taskId; // the publishing task already exists: its assignee is managed on the task
  return (
    <PlanDialog
      trigger={(open) => <Button size="sm" variant="outline" className="h-8" onClick={open}><Pencil aria-hidden="true" /> Edit plan</Button>}
      title={`${DESTINATION_LABELS[p.destination]} publishing plan`}
      description="Change who publishes and when, any time before it is published."
      onSave={() =>
        updatePublicationPlan(p.id, {
          ...(handedOver ? {} : { assigneeId: assigneeId || null }),
          scheduledAt: fromDateTimeInput(scheduledAt),
          isRequired: required,
        })
      }
    >
      <div className="grid gap-1.5">
        <Label htmlFor={`pub-a-${p.id}`}>Publisher</Label>
        <PublisherSelect id={`pub-a-${p.id}`} value={assigneeId} onChange={setAssigneeId} members={members} disabled={handedOver} />
        {handedOver ? <p className="text-xs text-muted-foreground">Handed over already: reassign the publishing task itself.</p> : null}
      </div>
      <div className="grid gap-1.5">
        <Label htmlFor={`pub-s-${p.id}`}>Scheduled time</Label>
        <Input id={`pub-s-${p.id}`} type="datetime-local" value={scheduledAt} onChange={(e) => setScheduledAt(e.target.value)} className="h-9" />
      </div>
      <label className="flex items-center gap-2 text-sm">
        <input type="checkbox" checked={required} onChange={(e) => setRequired(e.target.checked)} />
        Required before the item can complete
      </label>
    </PlanDialog>
  );
}

/** Add one or more platforms to an item's publishing plan in one step. */
export function AddPublicationButton({ itemId, available, members }: { itemId: string; available: Destination[]; members: MemberOption[] }) {
  const [picked, setPicked] = useState<Destination[]>([]);
  const [assigneeId, setAssigneeId] = useState("");
  const [scheduledAt, setScheduledAt] = useState("");
  if (available.length === 0) return null;
  const chosen = picked.filter((d) => available.includes(d));
  return (
    <PlanDialog
      trigger={(open) => <Button size="sm" variant="outline" className="h-8" onClick={open}><Plus aria-hidden="true" /> Add platforms</Button>}
      title="Add platforms"
      description="The publisher gets the task as soon as the content is ready."
      onSave={async () => {
        const r = await addPublications(itemId, chosen, assigneeId || null, fromDateTimeInput(scheduledAt));
        if (r.ok) setPicked([]);
        return r;
      }}
    >
      <PlatformPicker value={chosen} onChange={setPicked} available={available} />
      <div className="grid gap-1.5">
        <Label htmlFor={`add-a-${itemId}`}>Publisher</Label>
        <PublisherSelect id={`add-a-${itemId}`} value={assigneeId} onChange={setAssigneeId} members={members} />
      </div>
      <div className="grid gap-1.5">
        <Label htmlFor={`add-s-${itemId}`}>Scheduled time</Label>
        <Input id={`add-s-${itemId}`} type="datetime-local" value={scheduledAt} onChange={(e) => setScheduledAt(e.target.value)} className="h-9" />
      </div>
    </PlanDialog>
  );
}
