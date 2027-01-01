"use client";

import { CheckCircle2, Loader2 } from "lucide-react";
import { useTransition } from "react";
import { toast } from "sonner";

import { Button } from "@/components/ui/button";
import { approveTask } from "@/lib/actions/tasks";

/** Completes a task its owner marked as in review; the server re-checks the reviewer's permission. */
export function ApproveTaskButton({ taskId, title }: { taskId: string; title: string }) {
  const [pending, startTransition] = useTransition();
  return (
    <Button
      size="sm"
      variant="outline"
      className="h-8 shrink-0"
      disabled={pending}
      aria-label={`Mark ${title} as completed`}
      onClick={() =>
        startTransition(async () => {
          const r = await approveTask(taskId);
          if (r.ok) toast.success("Task completed");
          else toast.error(r.error);
        })
      }
    >
      {pending ? <Loader2 className="animate-spin" /> : <CheckCircle2 aria-hidden="true" />}
      Mark complete
    </Button>
  );
}
