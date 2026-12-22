"use client";

import { useRouter } from "next/navigation";
import type { MouseEvent } from "react";

/** Controls inside a row keep their own behaviour; a click on them never opens the row. */
const INTERACTIVE = "a,button,input,select,textarea,label,[role=button],[role=combobox],[role=menuitem],[role=checkbox],[data-row-ignore]";

/**
 * Click handler that opens `href` when the row itself is clicked: not one of
 * its controls, not a text selection, and not something rendered elsewhere
 * through a portal (dialogs and menus opened from the row). Keyboard users use
 * the row's own link, so the row needs no extra tab stop.
 */
export function rowClickHandler(href: string | null | undefined, push: (href: string) => void) {
  if (!href) return undefined;
  return (e: MouseEvent<HTMLElement>) => {
    const target = e.target as HTMLElement;
    if (!e.currentTarget.contains(target)) return; // portal content (dialogs, menus)
    if (target.closest(INTERACTIVE)) return;
    if (window.getSelection()?.toString()) return;
    if (e.metaKey || e.ctrlKey) window.open(href, "_blank", "noopener");
    else push(href);
  };
}

/** Router-bound `rowClickHandler` factory for client lists. */
export function useRowLink() {
  const router = useRouter();
  return (href: string | null | undefined) => rowClickHandler(href, router.push);
}
