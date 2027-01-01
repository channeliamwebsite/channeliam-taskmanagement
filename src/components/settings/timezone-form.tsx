"use client";

import { Loader2 } from "lucide-react";
import { useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { updateWorkspaceTimezone } from "@/lib/actions/workspace";
import { BUSINESS_TIMEZONE } from "@/lib/domain";

/**
 * The one company timezone. Shown, not chosen: a workspace on another zone
 * would have a different "today" from every time shown in the app, so a super
 * admin is only offered to put it back.
 */
export function CompanyTimezone({ workspaceId, timezone, canFix }: { workspaceId: string; timezone: string; canFix: boolean }) {
  const [pending, startTransition] = useTransition();
  const differs = timezone !== BUSINESS_TIMEZONE;
  return (
    <div className="grid gap-2 text-sm">
      <p>
        Company time: <span className="font-medium">India Standard Time ({BUSINESS_TIMEZONE})</span>
      </p>
      <p className="text-xs text-muted-foreground">All dates, times, reminders and reports use it, whatever the device is set to.</p>
      {differs ? (
        <div className="flex flex-wrap items-center gap-2 rounded-lg bg-amber-50 px-3 py-2 text-amber-900" role="alert">
          <span>This workspace is set to {timezone}, so its “today” can differ.</span>
          {canFix ? (
            <Button
              size="sm"
              variant="outline"
              disabled={pending}
              onClick={() =>
                startTransition(async () => {
                  const r = await updateWorkspaceTimezone(workspaceId, BUSINESS_TIMEZONE);
                  if (r.ok) toast.success("Workspace now uses company time");
                  else toast.error(r.error);
                })
              }
            >
              {pending ? <Loader2 className="animate-spin" /> : null} Use company time
            </Button>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
