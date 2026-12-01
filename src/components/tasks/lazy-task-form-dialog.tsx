"use client";

import dynamic from "next/dynamic";

// Shared across every call site that renders TaskFormDialog (new-task-button,
// task-detail-controls, calendar-view): one dynamic import, so the dialog's
// code -- including the recurring-schedule and subtask UI most visits never
// touch -- is code-split out of the page's own bundle and fetched only once
// a dialog is actually opened, instead of shipped unconditionally to every
// visitor of every page with a "New task"/"Edit" button (Phase 3 performance
// work, finding #2). No ssr:false: callers already render this only when
// their own "open" state is true, so there's nothing server-rendered to skip.
export const LazyTaskFormDialog = dynamic(() => import("./task-form-dialog").then((m) => m.TaskFormDialog), {
  loading: () => (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/30" role="status" aria-live="polite">
      <span className="rounded-lg border bg-card px-4 py-2 text-sm shadow-lg">Loading…</span>
    </div>
  ),
});
