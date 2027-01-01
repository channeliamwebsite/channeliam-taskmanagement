import { AlertTriangle, CheckCircle2, CircleDot, Hourglass, Send } from "lucide-react";
import type { Metadata } from "next";
import Link from "next/link";

import { EmptyState, PageHeader, Section } from "@/components/app/page-header";
import { StatCard } from "@/components/dashboard/widgets";
import { Badge } from "@/components/ui/badge";
import { PlatformIcon } from "@/components/workflow/platform-icon";
import { PublishButton } from "@/components/workflow/publish-button";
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
  const late = rows.filter((r) => r.state.late).length;
  // Everything on the same item this person can record, so one dialog covers all platforms.
  const targetsOf = (item: (typeof items)[number]) =>
    item.publications
      .filter((p) => p.taskId && !p.publishedAt && ((p.taskOwnerId ?? p.assigneeId) === me || coordinator))
      .map((p) => ({ id: p.id, destination: p.destination }));

  return (
    <>
      <PageHeader title="Publishing queue" description="What is pending, in progress and published on every platform." >
        <Link href="/workflow" className="mb-2 inline-block text-xs font-medium text-muted-foreground hover:text-foreground hover:underline">← Workflow</Link>
      </PageHeader>
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-4">
        <StatCard label="Pending" value={count("Pending")} icon={Hourglass} />
        <StatCard label="In progress" value={count("In progress")} icon={CircleDot} tone="violet" />
        <StatCard label="Past scheduled time" value={late} icon={AlertTriangle} tone={late ? "danger" : "default"} />
        <StatCard label="Published (3 days)" value={count("Published")} icon={CheckCircle2} tone="success" />
      </div>
      {rows.length === 0 ? (
        <EmptyState icon={Send} title="Nothing to publish" description="Publishing tasks appear here as soon as the content is ready." />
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
                          {p.publishedAt ? ` · published ${formatDateTime(p.publishedAt)}` : ""}
                          {state.label === "Pending" && state.note ? ` · ${state.note}` : ""}
                        </span>
                        <span className="font-medium hover:underline">{item.title}</span>
                      </Link>
                      <span className="flex flex-wrap items-center gap-1.5">
                        <PlatformIcon destination={d} className="size-5" />
                        <Badge variant={state.tone}>{state.text}</Badge>
                        {readOnly ? null : (
                          <>
                            {p.taskId && !p.publishedAt && (owner === me || coordinator) ? <PublishButton targets={targetsOf(item)} preselected={[d]} /> : null}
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
