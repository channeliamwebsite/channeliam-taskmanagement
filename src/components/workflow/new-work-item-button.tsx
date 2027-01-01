"use client";

import { Loader2, Plus, Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { useState, useTransition, type FormEvent } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect } from "@/components/ui/native-select";
import { Textarea } from "@/components/ui/textarea";
import { createWorkItem } from "@/lib/actions/workflow";
import { PRIORITIES, PRIORITY_LABELS, fromDateTimeInput, type Priority } from "@/lib/domain";
import {
  DEPARTMENT_FOR_WORKFLOW,
  NEW_STAGE_KINDS,
  STAGE_LABELS,
  STAGE_TEMPLATES,
  WORKFLOW_LABELS,
  WORKFLOW_TYPES,
  type Destination,
  type StageKind,
  type WorkflowType,
} from "@/lib/workflow";

import { PlatformPicker } from "./platform-picker";

/** The production stages offered: Writing, then Creative (each with one owner). Publishing has its own section. */
function sharedStages(type: WorkflowType): StageDraft[] {
  const title = (kind: StageKind, fallback: string) => STAGE_TEMPLATES[type].find((s) => s.kind === kind)?.title ?? fallback;
  return [
    { kind: "WRITING", title: title("WRITING", "Writing"), assigneeId: "", dueDate: "" },
    { kind: "CREATIVE", title: title("CREATIVE", "Creative"), assigneeId: "", dueDate: "" },
  ];
}

export type MemberOption = { userId: string; name: string; departmentId: string | null; departmentName: string | null };
export type ProjectOption = { id: string; name: string; clientName: string | null; workspaceId: string; workspaceName: string };
export type DepartmentOption = { id: string; code: "NEWS" | "CREATIVE" | "DIGITAL"; name: string };

type StageDraft = { kind: StageKind; title: string; assigneeId: string; dueDate: string };

/** One form: item + steps + publishing plan, saved in one transaction. */
export function NewWorkItemButton({
  defaultType,
  members,
  projects,
  departments,
  currentUserId,
}: {
  defaultType: WorkflowType;
  members: MemberOption[];
  projects: ProjectOption[];
  departments: DepartmentOption[];
  currentUserId: string;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [type, setType] = useState<WorkflowType>(defaultType);
  const [title, setTitle] = useState("");
  const [description, setDescription] = useState("");
  const [projectId, setProjectId] = useState(projects[0]?.id ?? "");
  const [ownerId, setOwnerId] = useState(currentUserId);
  const [priority, setPriority] = useState<Priority | null>(null);
  const [dueDate, setDueDate] = useState("");
  const [stages, setStages] = useState<StageDraft[]>(() => sharedStages(defaultType));
  const [platforms, setPlatforms] = useState<Destination[]>(["INSTAGRAM", "FACEBOOK"]);
  const [publisherId, setPublisherId] = useState("");
  const [publishAt, setPublishAt] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [addRefs, setAddRefs] = useState(true);
  const [pending, start] = useTransition();

  // Every active employee: someone from another department is given access to
  // the chosen project only (066, in the database, which checks every rule again).
  const eligible = members;
  const deptOf = (id: string) => members.find((m) => m.userId === id)?.departmentId ?? null;

  function reset(next: WorkflowType) {
    setType(next);
    setStages(sharedStages(next));
  }

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    setError(null);
    if (!title.trim()) return setError("Title is required.");
    if (!projectId) return setError("Choose a client project.");
    if (stages.some((s) => !s.title.trim() || !s.assigneeId)) return setError("Choose who does each step, or remove the step.");
    if (!stages.length && !platforms.length) return setError("Add a step or choose at least one platform.");
    const scheduledAt = fromDateTimeInput(publishAt);
    if (publishAt && !scheduledAt) return setError("The publishing time is not valid.");
    start(async () => {
      const r = await createWorkItem({
        workflowType: type,
        title,
        description,
        projectId,
        ownerId,
        departmentId: departments.find((d) => d.code === DEPARTMENT_FOR_WORKFLOW[type])?.id ?? null,
        priority,
        dueDate: dueDate || null,
        stages: stages.map((s) => ({ title: s.title, kind: s.kind, assigneeId: s.assigneeId, departmentId: deptOf(s.assigneeId), dueDate: s.dueDate || null })),
        publications: platforms.map((destination) => ({ destination, assigneeId: publisherId || null, scheduledAt })),
      });
      if (!r.ok) return setError(r.error);
      toast.success("Item created");
      setOpen(false);
      setTitle("");
      setDescription("");
      setPriority(null);
      setDueDate("");
      setStages(sharedStages(type));
      router.push(`/workflow/${r.data.id}${addRefs ? "?references=1" : ""}`);
    });
  }

  const people = (value: string, onChange: (v: string) => void, label: string, allowEmpty = false) => (
    <NativeSelect value={value} onChange={(e) => onChange(e.target.value)} aria-label={label} className="h-9">
      <option value="">{allowEmpty ? "Item coordinator (default)" : "Choose…"}</option>
      {eligible.map((m) => (
        <option key={m.userId} value={m.userId}>{m.departmentName ? `${m.name} — ${m.departmentName}` : m.name}</option>
      ))}
    </NativeSelect>
  );

  return (
    <>
      <Button className="h-9" onClick={() => setOpen(true)} disabled={!projects.length}>
        <Plus aria-hidden="true" /> New item
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-2xl">
          <DialogHeader>
            <DialogTitle>New workflow item</DialogTitle>
            <DialogDescription>Each step moves to the next person as soon as it is submitted. Nobody has to approve it.</DialogDescription>
          </DialogHeader>
          <form onSubmit={onSubmit} className="grid gap-4" noValidate>
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}
            <div className="grid gap-3 sm:grid-cols-3">
              <div className="grid gap-1.5">
                <Label htmlFor="wf-type">Workflow</Label>
                <NativeSelect id="wf-type" value={type} onChange={(e) => reset(e.target.value as WorkflowType)} className="h-9">
                  {WORKFLOW_TYPES.map((t) => <option key={t} value={t}>{WORKFLOW_LABELS[t]}</option>)}
                </NativeSelect>
              </div>
              <div className="grid gap-1.5 sm:col-span-2">
                <Label htmlFor="wf-project">Client / project</Label>
                <NativeSelect id="wf-project" value={projectId} onChange={(e) => setProjectId(e.target.value)} className="h-9">
                  {projects.map((p) => (
                    <option key={p.id} value={p.id}>{p.clientName ? `${p.clientName} · ${p.name}` : `${p.name} (internal)`} — {p.workspaceName}</option>
                  ))}
                </NativeSelect>
              </div>
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="wf-title">Title</Label>
              <Input id="wf-title" value={title} onChange={(e) => setTitle(e.target.value)} maxLength={500} className="h-9" autoFocus />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="wf-desc">Work brief and instructions</Label>
              <Textarea id="wf-desc" value={description} onChange={(e) => setDescription(e.target.value)} rows={5} maxLength={20000} placeholder="What is needed, key messages, tone, sizes, deadlines, publishing instructions…" />
            </div>
            <div className="grid gap-3 sm:grid-cols-3">
              <div className="grid gap-1.5">
                <Label>Coordinator</Label>
                {people(ownerId, setOwnerId, "Coordinator")}
              </div>
              <div className="grid gap-1.5">
                <Label htmlFor="wf-priority">Priority <span className="text-xs text-muted-foreground">(optional)</span></Label>
                <NativeSelect id="wf-priority" value={priority ?? ""} onChange={(e) => setPriority((e.target.value || null) as Priority | null)} className="h-9">
                  <option value="">No priority</option>
                  {PRIORITIES.map((p) => <option key={p} value={p}>{PRIORITY_LABELS[p]}</option>)}
                </NativeSelect>
              </div>
              <div className="grid gap-1.5">
                <Label htmlFor="wf-due">Due date <span className="text-xs text-muted-foreground">(optional)</span></Label>
                <Input id="wf-due" type="date" value={dueDate} onChange={(e) => setDueDate(e.target.value)} className="h-9" />
              </div>
            </div>

            <fieldset className="grid gap-3 rounded-lg border border-border/70 p-3">
              <legend className="px-1 text-sm font-medium">1. Who prepares it</legend>
              {stages.map((s, i) => {
                const set = (p: Partial<StageDraft>) => setStages((all) => all.map((x, j) => (j === i ? { ...x, ...p } : x)));
                return (
                  <div key={i} className="grid grid-cols-2 gap-2 border-b border-border/60 pb-3 last:border-0 last:pb-0 sm:grid-cols-[7.5rem_1fr_1fr_8.5rem_auto] sm:items-center sm:border-0 sm:pb-0">
                    <NativeSelect value={s.kind} aria-label="Step type" className="h-9" onChange={(e) => set({ kind: e.target.value as StageKind })}>
                      {NEW_STAGE_KINDS.map((k) => <option key={k} value={k}>{STAGE_LABELS[k]}</option>)}
                    </NativeSelect>
                    <Input value={s.title} aria-label="Step title" placeholder="e.g. Poster, Reel" className="h-9" maxLength={200} onChange={(e) => set({ title: e.target.value })} />
                    <div className="col-span-2 sm:col-span-1">{people(s.assigneeId, (v) => set({ assigneeId: v }), `${STAGE_LABELS[s.kind]} employee`)}</div>
                    <Input type="date" value={s.dueDate} aria-label="Step due date (optional)" className="h-9" onChange={(e) => set({ dueDate: e.target.value })} />
                    <Button type="button" variant="ghost" size="sm" aria-label={`Remove ${s.title || "step"}`} className="justify-self-end" onClick={() => setStages((rows) => rows.filter((_, j) => j !== i))}>
                      <Trash2 aria-hidden="true" />
                    </Button>
                  </div>
                );
              })}
              <Button type="button" variant="outline" size="sm" className="w-fit"
                onClick={() => setStages((all) => [...all, { kind: "CREATIVE", title: "", assigneeId: "", dueDate: "" }])}>
                <Plus aria-hidden="true" /> Add step
              </Button>
            </fieldset>

            <fieldset className="grid gap-3 rounded-lg border border-border/70 p-3">
              <legend className="px-1 text-sm font-medium">2. Where it is published</legend>
              <PlatformPicker value={platforms} onChange={setPlatforms} />
              {platforms.length ? (
                <div className="grid gap-3 sm:grid-cols-2">
                  <div className="grid gap-1.5">
                    <Label>Publisher</Label>
                    {people(publisherId, setPublisherId, "Publisher", true)}
                  </div>
                  <div className="grid gap-1.5">
                    <Label htmlFor="wf-publish-at">Publishing time <span className="text-xs text-muted-foreground">(optional)</span></Label>
                    <Input id="wf-publish-at" type="datetime-local" value={publishAt} onChange={(e) => setPublishAt(e.target.value)} className="h-9" />
                  </div>
                </div>
              ) : null}
            </fieldset>

            <label className="flex items-center gap-2 text-sm">
              <input type="checkbox" checked={addRefs} onChange={(e) => setAddRefs(e.target.checked)} />
              Add reference images and links after creating
            </label>

            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setOpen(false)} disabled={pending}>Cancel</Button>
              <Button type="submit" disabled={pending}>{pending ? <Loader2 className="animate-spin" /> : null}Create item</Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </>
  );
}
