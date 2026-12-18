"use client";

import { House, Loader2, Plus } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { ConfirmDialog } from "@/components/app/confirm-dialog";
import { EmptyState } from "@/components/app/page-header";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { Textarea } from "@/components/ui/textarea";
import { cancelCompanyWfhDay, saveCompanyWfhDay } from "@/lib/actions/geofence";
import { formatDay } from "@/lib/attendance";
import type { CompanyWfhDay } from "@/lib/hr/geofence";

/**
 * Super admin list of company-wide work-from-home days for one year: add,
 * edit, cancel (never delete). On these days everyone may check in from
 * anywhere once geofencing is on; they are still working days.
 */
export function CompanyWfhManager({ days, defaultDate }: { days: CompanyWfhDay[]; defaultDate: string }) {
  const [pending, startTransition] = useTransition();
  const [editing, setEditing] = useState<CompanyWfhDay | "new" | null>(null);
  const [cancelling, setCancelling] = useState<CompanyWfhDay | null>(null);
  const [name, setName] = useState("");
  const [date, setDate] = useState(defaultDate);
  const [description, setDescription] = useState("");

  function open(d: CompanyWfhDay | "new") {
    setEditing(d);
    setName(d === "new" ? "" : d.name);
    setDate(d === "new" ? defaultDate : d.date);
    setDescription(d === "new" ? "" : (d.description ?? ""));
  }

  function save() {
    startTransition(async () => {
      const input = { name, date, description };
      const r = editing === "new" ? await saveCompanyWfhDay(input) : await saveCompanyWfhDay(input, (editing as CompanyWfhDay).id);
      if (!r.ok) {
        toast.error(r.error);
        return;
      }
      toast.success(editing === "new" ? "Work-from-home day added for everyone." : "Work-from-home day updated.");
      setEditing(null);
    });
  }

  return (
    <div className="grid gap-4">
      <div className="flex justify-end">
        <Button onClick={() => open("new")}>
          <Plus aria-hidden="true" /> Add work-from-home day
        </Button>
      </div>
      {days.length === 0 ? (
        <EmptyState
          icon={House}
          title="No company work-from-home days this year"
          description="On these days every employee may check in from anywhere. They are still working days."
        />
      ) : (
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Date</TableHead>
              <TableHead>Name</TableHead>
              <TableHead>Description</TableHead>
              <TableHead>Status</TableHead>
              <TableHead className="w-0" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {days.map((d) => (
              <TableRow key={d.id} className={d.isActive ? undefined : "text-muted-foreground"}>
                <TableCell className="whitespace-nowrap tabular-nums">{formatDay(d.date)}</TableCell>
                <TableCell className="font-medium">{d.name}</TableCell>
                <TableCell className="max-w-72 truncate" title={d.description ?? ""}>
                  {d.description ?? "—"}
                </TableCell>
                <TableCell>{d.isActive ? "Active" : "Cancelled"}</TableCell>
                <TableCell className="whitespace-nowrap">
                  {d.isActive ? (
                    <div className="flex gap-1">
                      <Button size="sm" variant="ghost" onClick={() => open(d)} disabled={pending}>
                        Edit
                      </Button>
                      <Button size="sm" variant="ghost" onClick={() => setCancelling(d)} disabled={pending}>
                        Cancel
                      </Button>
                    </div>
                  ) : null}
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}

      <Dialog open={editing !== null} onOpenChange={(o) => !o && setEditing(null)}>
        <DialogContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{editing === "new" ? "Add a company work-from-home day" : "Edit work-from-home day"}</DialogTitle>
            <DialogDescription>Everyone may check in from anywhere on this date. Not allowed on holidays or weekly offs.</DialogDescription>
          </DialogHeader>
          <div className="grid gap-4">
            <div className="grid gap-1.5">
              <Label htmlFor="wfh-name">Name</Label>
              <Input id="wfh-name" value={name} onChange={(e) => setName(e.target.value)} maxLength={120} className="h-9" placeholder="e.g. Heavy rain" />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="wfh-date">Date</Label>
              <Input id="wfh-date" type="date" value={date} onChange={(e) => setDate(e.target.value)} className="h-9" />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="wfh-description">Description (optional)</Label>
              <Textarea id="wfh-description" value={description} onChange={(e) => setDescription(e.target.value)} maxLength={500} rows={2} />
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setEditing(null)} disabled={pending}>
              Back
            </Button>
            <Button onClick={save} disabled={pending || name.trim().length < 2 || !date}>
              {pending ? <Loader2 className="animate-spin" aria-hidden="true" /> : null}
              Save
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <ConfirmDialog
        open={cancelling !== null}
        onOpenChange={(o) => !o && setCancelling(null)}
        title={cancelling ? `Cancel ${cancelling.name}?` : ""}
        description="The date becomes a normal office day again. It stays in the history."
        confirmLabel="Cancel work-from-home day"
        pending={pending}
        onConfirm={() =>
          startTransition(async () => {
            const r = await cancelCompanyWfhDay(cancelling!.id);
            if (r.ok) toast.success("Work-from-home day cancelled.");
            else toast.error(r.error);
            setCancelling(null);
          })
        }
      />
    </div>
  );
}
