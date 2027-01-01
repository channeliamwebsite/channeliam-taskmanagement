"use client";

import { Globe, Loader2 } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { markPublished } from "@/lib/actions/workflow";
import { fromDateTimeInput } from "@/lib/domain";
import { DESTINATION_LABELS, type Destination } from "@/lib/workflow";

import { PlatformIcon } from "./platform-icon";
import { PlatformPicker } from "./platform-picker";

export type PublishTarget = { id: string; destination: Destination };

/**
 * Records publishing for one or several platforms of the same item in one
 * step. `preselected` platforms are ticked when it opens; links are optional.
 */
export function PublishButton({ targets, preselected, label = "Mark published" }: { targets: PublishTarget[]; preselected?: Destination[]; label?: string }) {
  const [open, setOpen] = useState(false);
  const [picked, setPicked] = useState<Destination[]>([]);
  const [urls, setUrls] = useState<Partial<Record<Destination, string>>>({});
  const [at, setAt] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  if (!targets.length) return null;
  const available = targets.map((t) => t.destination);
  const chosen = targets.filter((t) => picked.includes(t.destination));

  const show = () => {
    setPicked((preselected ?? available).filter((d) => available.includes(d)));
    setUrls({});
    setAt("");
    setError(null);
    setOpen(true);
  };
  const submit = () =>
    start(async () => {
      setError(null);
      const publishedAt = fromDateTimeInput(at);
      if (at && !publishedAt) return setError("The publishing time is not valid.");
      const r = await markPublished(chosen.map((t) => ({ id: t.id, url: urls[t.destination]?.trim() || null })), publishedAt);
      if (!r.ok) return setError(r.error);
      toast.success(chosen.length === 1 ? `Published on ${DESTINATION_LABELS[chosen[0].destination]}` : `Published on ${chosen.length} platforms`);
      setOpen(false);
    });

  return (
    <>
      <Button size="sm" className="h-8" onClick={show}>
        <Globe aria-hidden="true" /> {label}
      </Button>
      <Dialog open={open} onOpenChange={(o) => !pending && setOpen(o)}>
        <DialogContent className="max-h-[90vh] overflow-y-auto sm:max-w-lg">
          <DialogHeader>
            <DialogTitle>Mark as published</DialogTitle>
            <DialogDescription>Choose where it is live. Post links are optional.</DialogDescription>
          </DialogHeader>
          <form
            className="grid gap-4"
            onSubmit={(e) => {
              e.preventDefault();
              submit();
            }}
          >
            {error ? <p role="alert" className="rounded-lg bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</p> : null}
            <PlatformPicker value={picked} onChange={setPicked} available={available} label="Published on" />
            {chosen.length ? (
              <div className="grid gap-2">
                <span className="text-sm font-medium">Post links <span className="font-normal text-muted-foreground">(optional)</span></span>
                {chosen.map((t) => (
                  <label key={t.id} className="flex items-center gap-2">
                    <PlatformIcon destination={t.destination} className="size-5" />
                    <Input
                      type="url"
                      value={urls[t.destination] ?? ""}
                      onChange={(e) => setUrls((u) => ({ ...u, [t.destination]: e.target.value }))}
                      placeholder={`${DESTINATION_LABELS[t.destination]} link: https://`}
                      aria-label={`${DESTINATION_LABELS[t.destination]} link`}
                      className="h-9"
                    />
                  </label>
                ))}
              </div>
            ) : null}
            <details>
              <summary className="cursor-pointer text-sm text-muted-foreground hover:text-foreground">Posted earlier? Set the time</summary>
              <div className="mt-2 grid gap-1.5">
                <Label htmlFor={`at-${targets[0].id}`}>Published at (leave empty for now)</Label>
                <Input id={`at-${targets[0].id}`} type="datetime-local" value={at} onChange={(e) => setAt(e.target.value)} className="h-9" />
              </div>
            </details>
            <DialogFooter>
              <Button type="button" variant="outline" onClick={() => setOpen(false)} disabled={pending}>Cancel</Button>
              <Button type="submit" disabled={pending || !chosen.length}>
                {pending ? <Loader2 className="animate-spin" /> : null}
                {chosen.length > 1 ? `Mark ${chosen.length} as published` : "Mark as published"}
              </Button>
            </DialogFooter>
          </form>
        </DialogContent>
      </Dialog>
    </>
  );
}
