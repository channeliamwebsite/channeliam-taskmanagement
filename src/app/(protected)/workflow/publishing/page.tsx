import { AlertTriangle, CalendarClock, CheckCircle2, Hourglass, Send, ShieldCheck } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { StatCard } from "@/components/dashboard/widgets";
import { Badge } from "@/components/ui/badge";
import { PlatformIcon } from "@/components/workflow/platform-icon";
import { MarkPublishedButton, VerifyButton } from "@/components/workflow/workflow-actions";
import { listPublishingQueue } from "@/lib/data/workflow";
import { formatDateTime } from "@/lib/domain";
import { DESTINATIONS, DESTINATION_LABELS } from "@/lib/workflow";

import { getPageContext } from "../../_components/context";
import { canCoordinate, pubState } from "../_shared";

export const metadata: Metadata = { title: "Publishing queue" };

export default async function PublishingPage() {
  const { session } = await getPageContext(["SUPER_ADMIN", "ADMIN", "OPERATIONAL_MANAGER"]);
  const items = await listPublishingQueue();
  const me = session.user.id;
  const readOnly = session.profile.role === "SUPER_ADMIN";
  const coordinator = canCoordinate(session);

  const rows = items
    .flatMap((i) => i.publications.map((p) => ({ item: i, p, state: pubState(p) })))
    .sort((a, b) => (a.p.scheduledAt ?? "9").localeCompare(b.p.scheduledAt ?? "9"));
  const count = (label: string) => rows.filter((r) => r.state.label === label).length;

  return (
    <>
      <PageHeader title="Publishing queue" description="Website, Instagram and Facebook publishing across every client: planned, scheduled, published and verified." >
        <Link href="/workflow" className="mb-2 inline-block text-xs font-medium text-muted-foreground hover:text-foreground hover:underline">← Workflow</Link>
      </PageHeader>
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-5">
        <StatCard label="Waiting for approval" value={count("Waiting for approval") + count("Planned")} icon={Hourglass} />
        <StatCard label="Scheduled / pending" value={count("Scheduled") + count("Pending")} icon={CalendarClock} tone="violet" />
        <StatCard label="Overdue" value={count("Overdue")} icon={AlertTriangle} tone={count("Overdue") ? "danger" : "default"} />
        <StatCard label="Awaiting verification" value={count("Published · awaiting verification")} icon={ShieldCheck} tone="warning" />
        <StatCard label="Verified (3 days)" value={count("Verified")} icon={CheckCircle2} tone="success" />
      </div>
      {rows.length === 0 ? (
        <EmptyState icon={Send} title="Nothing to publish" description="Publishing tasks appear here once production is approved." />
      ) : (
        DESTINATIONS.map((d) => {
          const list = rows.filter((r) => r.p.destination === d);
          if (!list.length) return null;
          return (
            <Section key={d} title={`${DESTINATION_LABELS[d]} (${list.length})`} icon={Send} className="mb-6">
              <ul className="-my-2 divide-y divide-border/70">
                {list.map(({ item, p, state }) => {
                  const owner = p.taskOwnerId ?? p.assigneeId;
                  return (
                    <li key={p.id} className="grid gap-2 py-2.5 sm:grid-cols-[1fr_auto] sm:items-center">
                      <Link href={`/workflow/${item.id}`} className="min-w-0 text-sm">
                        <span className="block text-xs text-muted-foreground">
                          {item.clientName ?? "Internal"} · publisher {p.taskOwnerName ?? p.assigneeName ?? item.ownerName ?? "—"}
                          {p.scheduledAt ? ` · scheduled ${formatDateTime(p.scheduledAt)}` : ""}
                          {p.publishedAt ? ` · live ${formatDateTime(p.publishedAt)}` : ""}
                        </span>
                        <span className="font-medium hover:underline">{item.title}</span>
                      </Link>
                      <span className="flex flex-wrap items-center gap-1.5">
                        <PlatformIcon destination={d} className="size-5" />
                        <Badge variant={state.tone}>{state.label}</Badge>
                        {readOnly ? null : (
                          <>
                            {p.taskId && !p.publishedAt && (owner === me || coordinator) ? <MarkPublishedButton publicationId={p.id} destination={DESTINATION_LABELS[d]} /> : null}
                            {p.publishedAt && !p.verifiedAt && coordinator && p.publishedBy !== me ? <VerifyButton publicationId={p.id} /> : null}
                          </>
                        )}
                      </span>
                    </li>
                  );
                })}
              </ul>
            </Section>
          );
        })
      )}
    </>
  );
}
