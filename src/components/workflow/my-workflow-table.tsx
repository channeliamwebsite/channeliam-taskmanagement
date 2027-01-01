import Link from "next/link";

import { PriorityBadge, StatusBadge } from "@/components/app/badges";
import { ClickableRow } from "@/components/app/clickable-row";
import { PlatformIcon } from "@/components/workflow/platform-icon";
import { NewsDeskTags } from "@/components/workflow/news-desk-tags";
import { PublishButton } from "@/components/workflow/publish-button";
import { StageOwnerActions, StartStageButton } from "@/components/workflow/workflow-actions";
import type { MyStage } from "@/lib/data/workflow";
import { formatDate, formatDateTime } from "@/lib/domain";
import { myWorkflowLinks, stageLabelOf } from "@/lib/news-desk";
import { cn } from "@/lib/utils";

type Row = MyStage & { contentType?: string | null };

const GRID = "xl:grid-cols-[minmax(16rem,1fr)_minmax(8rem,11rem)_6.5rem_7.5rem_8.5rem_auto]";
/** News Desk: no Client / project column; the headline takes the space. */
const NEWS_GRID = "xl:grid-cols-[minmax(20rem,1fr)_6.5rem_7.5rem_8.5rem_auto]";

/**
 * The employee's own workflow stages as a compact table. News Desk employees
 * (internal editorial work) see only the news headline with content-type and
 * stage badges; the headline, the row and Workspace open the item's shared
 * workflow workspace,
 * where the full brief, writing, references and files are. Everyone else also
 * sees client / project and the brief, as before.
 */
export function MyWorkflowTable({ rows, newsDesk }: { rows: Row[]; newsDesk: boolean }) {
  const grid = newsDesk ? NEWS_GRID : GRID;
  // All of this person's unpublished platforms of one item can be recorded together.
  const publishTargets = (parentId: string | null, own: Row) =>
    rows.flatMap((r) =>
      r.publication && !r.publication.publishedAt && r.status !== "COMPLETED" && (r.id === own.id || (parentId !== null && r.parentId === parentId))
        ? [{ id: r.publication.id, destination: r.publication.destination }]
        : [],
    );
  return (
    <div className="overflow-hidden rounded-xl border bg-card">
      <div className={cn("hidden gap-x-3 border-b bg-muted/40 px-3 py-2 text-xs font-medium text-muted-foreground xl:grid", grid)}>
        <span>{newsDesk ? "Headline" : "Task"}</span>
        {newsDesk ? null : <span>Client / project</span>}
        <span>Priority</span>
        <span>Status</span>
        <span>Scheduled</span>
        <span className="text-right">Actions</span>
      </div>
      <ul className="divide-y">
        {rows.map((s) => {
          // News Desk: headline + badges only; the headline, the row and Workspace all open the
          // item's shared workspace (/workflow/<item>), where the brief, writing, references and files are.
          const links = myWorkflowLinks(s, newsDesk);
          const main = newsDesk ? s.parentTitle ?? s.title : s.title;
          const sub = newsDesk ? null : s.parentTitle;
          const scheduled = s.publication?.scheduledAt ? formatDateTime(s.publication.scheduledAt) : s.scheduledDate ? formatDate(s.scheduledDate) : null;
          return (
            <ClickableRow key={s.id} href={links.row} className={cn("grid grid-cols-[1fr_auto] items-center gap-x-3 gap-y-1.5 px-3 py-2 hover:bg-muted/40", grid)}>
              {/* Headline / task */}
              <div className="min-w-0">
                <Link
                  href={links.headline}
                  title={sub ? `${main} — ${sub}` : main}
                  className={cn("line-clamp-2 text-sm font-medium break-words hover:underline", s.status === "COMPLETED" && "text-muted-foreground line-through")}
                >
                  {main}
                </Link>
                {newsDesk ? (
                  <span className="flex flex-wrap items-center gap-1">
                    <NewsDeskTags contentType={s.contentType} stageLabel={stageLabelOf(s.stageKind)} />
                  </span>
                ) : (
                  <span className="flex flex-wrap items-center gap-1">
                    <NewsDeskTags stageLabel={stageLabelOf(s.stageKind)} />
                    {sub ? <span className="max-w-full truncate text-[11px] text-muted-foreground">{sub}</span> : null}
                    {s.references ? <span className="text-[11px] text-info-foreground">{s.references} reference{s.references === 1 ? "" : "s"}</span> : null}
                    <span className="truncate text-[11px] text-muted-foreground xl:hidden">{s.clientName ?? "Internal"}</span>
                  </span>
                )}
                {!newsDesk && s.parentBrief ? <span className="line-clamp-1 block text-xs text-muted-foreground" title={s.parentBrief}>{s.parentBrief}</span> : null}
              </div>

              {/* Client / project (not for the News Desk) */}
              {newsDesk ? null : (
                <div className="hidden min-w-0 xl:block">
                  <span className="block truncate text-xs">{s.projectName ?? "—"}</span>
                  <span className="block truncate text-[11px] text-muted-foreground">{s.clientName ?? "Internal"}</span>
                </div>
              )}

              {/* Priority */}
              <div className="hidden xl:block">
                <PriorityBadge priority={s.priority} />
              </div>

              {/* Status */}
              <div className="col-start-2 row-start-1 justify-self-end xl:col-auto xl:row-auto xl:justify-self-start">
                <StatusBadge status={s.status} />
              </div>

              {/* Scheduled */}
              <div className="col-span-2 flex flex-wrap items-center gap-2 text-xs text-muted-foreground xl:col-span-1">
                <span className="xl:hidden">
                  <PriorityBadge priority={s.priority} />
                </span>
                <span>{scheduled ?? "—"}</span>
                {s.dueDate ? <span className="xl:block">Due {formatDate(s.dueDate)}</span> : null}
              </div>

              {/* Actions */}
              <div className="col-span-2 flex flex-wrap items-center justify-end gap-2 xl:col-span-1">
                {links.workspace ? <Link href={links.workspace} className="text-xs font-medium text-primary hover:underline">Workspace →</Link> : null}
                {s.publication ? <PlatformIcon destination={s.publication.destination} className="size-5" /> : null}
                {s.publication && !s.publication.publishedAt && s.status !== "COMPLETED" ? (
                  <>
                    {s.status === "TODO" ? <StartStageButton stageId={s.id} /> : null}
                    <PublishButton targets={publishTargets(s.parentId, s)} preselected={[s.publication.destination]} />
                  </>
                ) : s.stageKind !== "PUBLISHING" ? (
                  <StageOwnerActions stageId={s.id} status={s.status} kind={s.stageKind} />
                ) : null}
              </div>
            </ClickableRow>
          );
        })}
      </ul>
    </div>
  );
}
