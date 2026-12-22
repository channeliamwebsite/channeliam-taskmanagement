"use client";

import type { ReactNode } from "react";

import { cn } from "@/lib/utils";

import { useRowLink } from "./row-link";

/** A list row that opens `href` when the row itself (not one of its controls) is clicked. */
export function ClickableRow({ href, className, children }: { href: string | null; className?: string; children: ReactNode }) {
  const rowLink = useRowLink();
  return (
    <li className={cn(className, href && "cursor-pointer")} onClick={rowLink(href)}>
      {children}
    </li>
  );
}
