"use client";

import { Archive, Loader2, MoreHorizontal, Pencil, Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { ConfirmDialog } from "@/components/app/confirm-dialog";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from "@/components/ui/dropdown-menu";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect } from "@/components/ui/native-select";
import { Textarea } from "@/components/ui/textarea";
import { cancelWorkItem, deleteWorkItem, updateWorkItem, type WorkItemEdit } from "@/lib/actions/workflow";
import { PRIORITIES, PRIORITY_LABELS, type Priority } from "@/lib/domain";

type Item = { id: string; title: string; description: string | null; priority: Priority | null; dueDate: string | null; stageCount: number; publicationCount: number };

/** Edit, cancel (archive) or delete a workflow item. Shown to coordinators; the server and database decide. */
export function WorkItemManage({ item, canDelete, canCancel }: { item: Item; canDelete: boolean; canCancel: boolean }) {
  const router = useRouter();
  const [dialog, setDialog] = useState<"edit" | "delete" | "cancel" | null>(null);
  const [pending, start] = useTransition();
  const [form, setForm] = useState({ title: item.title, description: item.description ?? "", priority: item.priority as Priority | null, dueDate: item.dueDate ?? "" });
  const [error, setError] = useState<string | null>(null);

  const openEdit = () => {
    setForm({ title: item.title, description: item.description ?? "", priority: item.priority, dueDate: item.dueDate ?? "" });
    setError(null);
    setDialog("edit");
  };

  const save = () =>
    start(async () => {
      const changes: WorkItemEdit = {};
      if (form.title.trim() !== item.title) changes.title = form.title;
      if (form.description.trim() !== (item.description ?? "")) changes.description = form.description || null;
      if (form.priority !== item.priority) changes.priority = form.priority;
      if ((form.dueDate || null) !== item.dueDate) changes.dueDate = form.dueDate || null;
      const r = await updateWorkItem(item.id, changes);
      if (!r.ok) return setError(r.error);
      toast.success("Item updated");
      setDialog(null);
    });

  const remove = () =>
    start(async () => {
      const r = await deleteWorkItem(item.id);
      if (!r.ok) {
        toast.error(r.error);
        return setDialog(null);
      }
      toast.success("Item deleted");
      router.push("/workflow");
    });

  const archive = () =>
    start(async () => {
      const r = await cancelWorkItem(item.id);
      if (r.ok) toast.success("Item cancelled");
      else toast.error(r.error);
      setDialog(null);
    });

  return (
    <>
      <DropdownMenu>
        <DropdownMenuTrigger render={<Button size="sm" variant="outline" className="h-8" aria-label="Manage item" />}>
          <MoreHorizontal aria-hidden="true" />
        </DropdownMenuTrigger>
        <DropdownMenuContent align="end">
          <DropdownMenuItem onClick={openEdit}>
            <Pencil aria-hidden="true" /> Edit item
          </DropdownMenuItem>
          {canCancel ? (
            <DropdownMenuItem onClick={() => setDialog("cancel")}>
              <Archive aria-hidden="true" /> Cancel item
            </DropdownMenuItem>
          ) : null}
          {canDelete ? (
            <DropdownMenuItem variant="destructive" onClick={() => setDialog("delete")}>
              <Trash2 aria-hidden="true" /> Delete item
            </DropdownMenuItem>
          ) : null}
        </DropdownMenuContent>
      </DropdownMenu>

      <Dialog open={dialog === "edit"} onOpenChange={(o) => (pending ? undefined : setDialog(o ? "edit" : null))}>
        <DialogContent className="sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Edit workflow item</DialogTitle>
            <DialogDescription>Stages, owners and the publishing plan are managed in their own sections.</DialogDescription>
          </DialogHeader>
          <form
            className="grid gap-4"
            onSubmit={(e) => {
              e.preventDefault();
              setError(null);
              save();
            }}
          >
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}
            <div className="grid gap-1.5">
              <Label htmlFor="wi-title">Title</Label>
              <Input id="wi-title" value={form.title} maxLength={500} required onChange={(e) => setForm({ ...form, title: e.target.value })} className="h-9" />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="wi-desc">Brief</Label>
              <Textarea id="wi-desc" value={form.description} rows={5} maxLength={20000} onChange={(e) => setForm({ ...form, description: e.target.value })} />
            </div>
            <div className="grid grid-cols-2 gap-3">
              <div className="grid gap-1.5">
                <Label htmlFor="wi-priority">Priority</Label>
                <NativeSelect id="wi-priority" value={form.priority ?? ""} onChange={(e) => setForm({ ...form, priority: (e.target.value || null) as Priority | null })} className="h-9">
                  <option value="">No priority</option>
                  {PRIORITIES.map((p) => (
                    <option key={p} value={p}>{PRIORITY_LABELS[p]}</option>
                  ))}
                </NativeSelect>
              </div>
              <div className="grid gap-1.5">
                <Label htmlFor="wi-due">Due date</Label>
                <Input id="wi-due" type="date" value={form.dueDate} onChange={(e) => setForm({ ...form, dueDate: e.target.value })} className="h-9" />
              </div>
            </div>
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setDialog(null)} disabled={pending}>Cancel</Button>
              <Button type="submit" disabled={pending}>{pending ? <Loader2 className="animate-spin" /> : null}Save changes</Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>

      <ConfirmDialog
        open={dialog === "delete"}
        onOpenChange={(o) => setDialog(o ? "delete" : null)}
        title="Delete this workflow item?"
        description={`"${item.title}" will be permanently deleted with its ${item.stageCount} stage task(s) and ${item.publicationCount} planned destination(s). This cannot be undone. Other tasks, projects and files are not affected.`}
        confirmLabel="Delete item"
        pending={pending}
        onConfirm={remove}
      >
        <p className="text-muted-foreground">Only possible while no work has started. Once a stage has moved, been commented on or published, cancel the item instead.</p>
      </ConfirmDialog>

      <ConfirmDialog
        open={dialog === "cancel"}
        onOpenChange={(o) => setDialog(o ? "cancel" : null)}
        title="Cancel this workflow item?"
        description="The item and its open stages are marked Cancelled. Its stages, status history, comments, attachments and publishing records are kept for reporting."
        confirmLabel="Cancel item"
        pending={pending}
        onConfirm={archive}
      />
    </>
  );
}
