"use client";

import { CalendarClock } from "lucide-react";

import { EmptyState, Section } from "@/components/app/page-header";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";

import { TaskList, type TaskRow } from "./task-list";

/**
 * Daily Tasks (Step 2): each tab is a disjoint date range (src/lib/daily-tasks.ts
 * occurrenceDateRange) -- Today is exactly today, Upcoming starts tomorrow, so
 * an upcoming occurrence is never part of today's submission requirement.
 * All three lists are fetched server-side up front; switching tabs is
 * instant, no refetch, no full-page reload.
 */
export function DailyTasksPanel({
  today,
  dateLabel,
  previousTasks,
  todayTasks,
  upcomingTasks,
}: {
  today: string;
  dateLabel: string;
  previousTasks: TaskRow[];
  todayTasks: TaskRow[];
  upcomingTasks: TaskRow[];
}) {
  return (
    <Section title="Daily Tasks" icon={CalendarClock} description={`Recurring task occurrences scheduled for you · ${dateLabel}`}>
      <Tabs defaultValue="today">
        <TabsList className="mb-3">
          <TabsTrigger value="previous">Previous {previousTasks.length ? `(${previousTasks.length})` : ""}</TabsTrigger>
          <TabsTrigger value="today">Today {todayTasks.length ? `(${todayTasks.length})` : ""}</TabsTrigger>
          <TabsTrigger value="upcoming">Upcoming {upcomingTasks.length ? `(${upcomingTasks.length})` : ""}</TabsTrigger>
        </TabsList>
        <TabsContent value="previous">
          {previousTasks.length ? (
            <TaskList tasks={previousTasks} today={today} showProject />
          ) : (
            <EmptyState icon={CalendarClock} title="Nothing pending from earlier days" className="py-6" />
          )}
        </TabsContent>
        <TabsContent value="today">
          {todayTasks.length ? (
            <TaskList tasks={todayTasks} today={today} showProject />
          ) : (
            <EmptyState icon={CalendarClock} title="No recurring tasks scheduled for today" className="py-6" />
          )}
        </TabsContent>
        <TabsContent value="upcoming">
          {upcomingTasks.length ? (
            <>
              <p className="-mt-1 mb-3 text-xs text-muted-foreground">Not due today -- shown for planning only.</p>
              <TaskList tasks={upcomingTasks} today={today} showProject />
            </>
          ) : (
            <EmptyState icon={CalendarClock} title="Nothing scheduled in the next two weeks" className="py-6" />
          )}
        </TabsContent>
      </Tabs>
    </Section>
  );
}
