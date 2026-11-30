"use client";

import { ChevronDown, Plus, Repeat } from "lucide-react";
import { useState } from "react";

import { Button } from "@/components/ui/button";
import { DropdownMenu, DropdownMenuContent, DropdownMenuItem, DropdownMenuTrigger } from "@/components/ui/dropdown-menu";

import type { MemberOption } from "./assignee-picker";
import { RecurringTaskDialog } from "./recurring-task-dialog";
import { TaskFormDialog, type ProjectOption } from "./task-form-dialog";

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
  /** Admin/Operational Manager only (role permissions, 2026): offers "Recurring task" alongside the one-time form, both creating through the existing Step 1 server actions. */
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
  const [recurringOpen, setRecurringOpen] = useState(false);

  if (!allowRecurring || !workspaceId) {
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
          />
        ) : null}
      </>
    );
  }

  return (
    <>
      <div className="inline-flex">
        <Button variant={variant} size={size} onClick={() => setOpen(true)} className={size === "default" ? "h-9 rounded-r-none" : "rounded-r-none"}>
          <Plus aria-hidden="true" />
          {label ?? "New task"}
        </Button>
        <DropdownMenu>
          <DropdownMenuTrigger
            className={
              variant === "outline"
                ? "inline-flex items-center justify-center rounded-r-lg border border-l-0 border-input bg-background px-1.5 outline-none hover:bg-accent focus-visible:ring-3 focus-visible:ring-ring/50"
                : "inline-flex items-center justify-center rounded-r-lg bg-primary px-1.5 text-primary-foreground outline-none hover:bg-primary/90 focus-visible:ring-3 focus-visible:ring-ring/50"
            }
            aria-label="More task options"
          >
            <ChevronDown className="size-4" aria-hidden="true" />
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end">
            <DropdownMenuItem onClick={() => setOpen(true)}>
              <Plus aria-hidden="true" /> One-time task
            </DropdownMenuItem>
            <DropdownMenuItem onClick={() => setRecurringOpen(true)}>
              <Repeat aria-hidden="true" /> Recurring task
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>
      </div>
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
        />
      ) : null}
      {recurringOpen ? (
        <RecurringTaskDialog open={recurringOpen} onOpenChange={setRecurringOpen} workspaceId={workspaceId} members={members} />
      ) : null}
    </>
  );
}
