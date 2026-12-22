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
import { PlatformLabel } from "./platform-icon";
import { PRIORITIES, PRIORITY_LABELS, type Priority } from "@/lib/domain";
import {
  DEPARTMENT_FOR_WORKFLOW,
  DESTINATIONS,
  DESTINATION_LABELS,
  STAGE_KINDS,
  STAGE_LABELS,
  STAGE_TEMPLATES,
  WORKFLOW_LABELS,
  WORKFLOW_TYPES,
  type Destination,
  type StageKind,
  type WorkflowType,
} from "@/lib/workflow";

/** One shared workflow: a Writing, a Creative and a Posting stage (owners chosen per stage). */
function sharedStages(type: WorkflowType): StageDraft[] {
  const title = (kind: StageKind, fallback: string) => STAGE_TEMPLATES[type].find((s) => s.kind === kind)?.title ?? fallback;
  return [
    { kind: "WRITING", title: title("WRITING", "Writing"), assigneeId: "", dueDate: "" },
    { kind: "CREATIVE", title: title("CREATIVE", "Creative"), assigneeId: "", dueDate: "" },
    { kind: "PUBLISHING", title: "Posting", assigneeId: "", dueDate: "", scheduledAt: "", platforms: ["INSTAGRAM", "FACEBOOK"] },
  ];
}

export type MemberOption = { userId: string; name: string; departmentId: string | null; departmentName: string | null };
export type ProjectOption = { id: string; name: string; clientName: string | null; workspaceId: string; workspaceName: string };
export type DepartmentOption = { id: string; code: "NEWS" | "CREATIVE" | "DIGITAL"; name: string };

type StageDraft = { kind: StageKind; title: string; assigneeId: string; dueDate: string; scheduledAt?: string; platforms?: Destination[] };
type PubDraft = { enabled: boolean; assigneeId: string; scheduledAt: string };

const emptyPubs = (): Record<Destination, PubDraft> => ({
  WEBSITE: { enabled: true, assigneeId: "", scheduledAt: "" },
  INSTAGRAM: { enabled: true, assigneeId: "", scheduledAt: "" },
  FACEBOOK: { enabled: false, assigneeId: "", scheduledAt: "" },
  YOUTUBE: { enabled: false, assigneeId: "", scheduledAt: "" },
  LINKEDIN: { enabled: false, assigneeId: "", scheduledAt: "" },
  TWITTER: { enabled: false, assigneeId: "", scheduledAt: "" },
});

/** One form: item + parallel stages + publishing plan, saved in one transaction. */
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
  const [priority, setPriority] = useState<Priority>("MEDIUM");
  const [dueDate, setDueDate] = useState("");
  const [stages, setStages] = useState<StageDraft[]>(() => sharedStages(defaultType));
  const [pubs, setPubs] = useState(emptyPubs);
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
    setPubs(emptyPubs());
  }

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    setError(null);
    if (!title.trim()) return setError("Title is required.");
    if (!projectId) return setError("Choose a client project.");
    // "Posting" rows are not production stages: they become the publishing plan
    // (one publication per platform, same publisher and time), as before.
    const posting = stages.filter((s) => s.kind === "PUBLISHING");
    const production = stages.filter((s) => s.kind !== "PUBLISHING");
    if (posting.length > 1) return setError("Add one Posting stage; choose all its platforms in it.");
    if (posting[0] && !posting[0].platforms?.length) return setError("Choose at least one platform for Posting.");
    if (production.some((s) => !s.title.trim() || !s.assigneeId)) return setError("Every stage needs a title and an owner.");
    const chosen = posting[0] ? DESTINATIONS.filter((d) => posting[0].platforms!.includes(d)) : DESTINATIONS.filter((d) => pubs[d].enabled);
    const pubOf = (d: Destination) =>
      posting[0] ? { assigneeId: posting[0].assigneeId, scheduledAt: posting[0].scheduledAt ?? "" } : { assigneeId: pubs[d].assigneeId, scheduledAt: pubs[d].scheduledAt };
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
        stages: production.map((s) => ({ title: s.title, kind: s.kind, assigneeId: s.assigneeId, departmentId: deptOf(s.assigneeId), dueDate: s.dueDate || null })),
        publications: chosen.map((d) => ({
          destination: d,
          assigneeId: pubOf(d).assigneeId || null,
          scheduledAt: pubOf(d).scheduledAt ? new Date(pubOf(d).scheduledAt).toISOString() : null,
        })),
      });
      if (!r.ok) return setError(r.error);
      toast.success("Item created");
      setOpen(false);
      setTitle("");
      setDescription("");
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
            <DialogDescription>Writing hands off to creative, and creative to posting, as soon as each is submitted; no approval step. Each stage has one accountable owner.</DialogDescription>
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
                <Label htmlFor="wf-priority">Priority</Label>
                <NativeSelect id="wf-priority" value={priority} onChange={(e) => setPriority(e.target.value as Priority)} className="h-9">
                  {PRIORITIES.map((p) => <option key={p} value={p}>{PRIORITY_LABELS[p]}</option>)}
                </NativeSelect>
              </div>
              <div className="grid gap-1.5">
                <Label htmlFor="wf-due">Due date</Label>
                <Input id="wf-due" type="date" value={dueDate} onChange={(e) => setDueDate(e.target.value)} className="h-9" />
              </div>
            </div>

            <fieldset className="grid gap-2 rounded-lg border border-border/70 p-3">
              <legend className="px-1 text-sm font-medium">Shared workflow stages: Writing → Creative → Posting</legend>
              {stages.map((s, i) => {
                const set = (p: Partial<StageDraft>) => setStages((all) => all.map((x, j) => (j === i ? { ...x, ...p } : x)));
                const posting = s.kind === "PUBLISHING";
                const platforms = s.platforms ?? [];
                const all = platforms.length === DESTINATIONS.length;
                return (
                  <div key={i} className="grid gap-2">
                    <div className="grid gap-2 sm:grid-cols-[8rem_1fr_1fr_8.5rem_auto] sm:items-center">
                      <NativeSelect value={s.kind} aria-label="Stage type" className="h-9"
                        onChange={(e) => {
                          const kind = e.target.value as StageKind;
                          set(kind === "PUBLISHING" ? { kind, title: "Posting", platforms: s.platforms ?? [...DESTINATIONS] } : { kind });
                        }}>
                        {STAGE_KINDS.filter((k) => k !== "PUBLISHING").map((k) => <option key={k} value={k}>{STAGE_LABELS[k]}</option>)}
                        <option value="PUBLISHING">Posting</option>
                      </NativeSelect>
                      {posting ? (
                        <span className="text-sm text-muted-foreground">Posting · {all ? "All platforms" : `${platforms.length} platform${platforms.length === 1 ? "" : "s"}`}</span>
                      ) : (
                        <Input value={s.title} aria-label="Stage title" placeholder="e.g. Poster, Reel" className="h-9" maxLength={200} onChange={(e) => set({ title: e.target.value })} />
                      )}
                      {people(s.assigneeId, (v) => set({ assigneeId: v }), posting ? "Posting employee" : `${STAGE_LABELS[s.kind]} employee`, posting)}
                      {posting ? (
                        <Input type="datetime-local" value={s.scheduledAt ?? ""} aria-label="Posting time" className="h-9" onChange={(e) => set({ scheduledAt: e.target.value })} />
                      ) : (
                        <Input type="date" value={s.dueDate} aria-label="Stage due date" className="h-9" onChange={(e) => set({ dueDate: e.target.value })} />
                      )}
                      <Button type="button" variant="ghost" size="sm" aria-label="Remove stage" onClick={() => setStages((rows) => rows.filter((_, j) => j !== i))}>
                        <Trash2 aria-hidden="true" />
                      </Button>
                    </div>
                    {posting ? (
                      <div className="flex flex-wrap items-center gap-x-4 gap-y-2 rounded-lg bg-surface/60 px-3 py-2 text-sm">
                        <label className="flex items-center gap-2 font-medium">
                          <input type="checkbox" checked={all} onChange={(e) => set({ platforms: e.target.checked ? [...DESTINATIONS] : [] })} />
                          All platforms
                        </label>
                        {DESTINATIONS.map((d) => (
                          <label key={d} className="flex items-center gap-2">
                            <input type="checkbox" checked={platforms.includes(d)}
                              onChange={(e) => set({ platforms: e.target.checked ? [...platforms, d] : platforms.filter((x) => x !== d) })} />
                            <PlatformLabel destination={d} />
                          </label>
                        ))}
                      </div>
                    ) : null}
                  </div>
                );
              })}
              <Button type="button" variant="outline" size="sm" className="w-fit"
                onClick={() => setStages((all) => [...all, { kind: "CREATIVE", title: "", assigneeId: "", dueDate: "" }])}>
                <Plus aria-hidden="true" /> Add stage
              </Button>
            </fieldset>

            {stages.some((s) => s.kind === "PUBLISHING") ? null : (
            <fieldset className="grid gap-2 rounded-lg border border-border/70 p-3">
              <legend className="px-1 text-sm font-medium">Publishing per platform (or add a Posting stage above)</legend>
              {DESTINATIONS.map((d) => (
                <div key={d} className="grid gap-2 sm:grid-cols-[9rem_1fr_13rem] sm:items-center">
                  <label className="flex items-center gap-2 text-sm">
                    <input type="checkbox" checked={pubs[d].enabled} onChange={(e) => setPubs((p) => ({ ...p, [d]: { ...p[d], enabled: e.target.checked } }))} />
                    <PlatformLabel destination={d} />
                  </label>
                  {people(pubs[d].assigneeId, (v) => setPubs((p) => ({ ...p, [d]: { ...p[d], assigneeId: v } })), `${DESTINATION_LABELS[d]} publisher`, true)}
                  <Input type="datetime-local" value={pubs[d].scheduledAt} aria-label={`${DESTINATION_LABELS[d]} scheduled time`} className="h-9"
                    onChange={(e) => setPubs((p) => ({ ...p, [d]: { ...p[d], scheduledAt: e.target.value } }))} />
                </div>
              ))}
            </fieldset>
            )}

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
