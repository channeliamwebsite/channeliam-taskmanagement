"use client";

import { Plus } from "lucide-react";
import { useState } from "react";

import { Button } from "@/components/ui/button";

import type { MemberOption } from "./assignee-picker";
import { LazyTaskFormDialog as TaskFormDialog } from "./lazy-task-form-dialog";
import type { ProjectOption } from "./task-form-dialog";

export function NewTaskButton({
  projects,
  clients,
  members,
  workspaceId,
  selfOnly,
  defaultProjectId,
  defaultScheduledDate,
  parentTask,
  label,
  variant = "default",
  size = "default",
  /** Admin/Operational Manager only (role permissions): shows the Repeat task field in the dialog below, creating through the existing recurring-schedule server action instead of createTask. */
  allowRecurring = false,
}: {
  projects: ProjectOption[];
  /** Every client of the workspace, so ones without projects are listed too. */
  clients?: { id: string; name: string }[];
  members: MemberOption[];
  workspaceId?: string;
  /** Individuals: create a task assigned only to this user. */
  selfOnly?: { userId: string } | null;
  defaultProjectId?: string;
  defaultScheduledDate?: string;
  parentTask?: { id: string; title: string; projectId: string } | null;
  label?: string;
  variant?: "default" | "outline";
  size?: "default" | "sm";
  allowRecurring?: boolean;
}) {
  const [open, setOpen] = useState(false);

  return (
    <>
      <Button variant={variant} size={size} onClick={() => setOpen(true)} className={size === "default" ? "h-9" : undefined}>
        <Plus aria-hidden="true" />
        {label ?? (parentTask ? "Add subtask" : "New task")}
      </Button>
      {open ? (
        <TaskFormDialog
          mode="create"
          open={open}
          onOpenChange={setOpen}
          projects={projects}
          clients={clients}
          members={members}
          workspaceId={workspaceId}
          selfOnly={selfOnly}
          defaultProjectId={defaultProjectId}
          defaultScheduledDate={defaultScheduledDate}
          parentTask={parentTask}
          allowRecurring={allowRecurring}
        />
      ) : null}
    </>
  );
}
