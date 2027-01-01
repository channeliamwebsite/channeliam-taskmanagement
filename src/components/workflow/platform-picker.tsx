"use client";

import { Check } from "lucide-react";

import { cn } from "@/lib/utils";
import { DESTINATIONS, DESTINATION_LABELS, type Destination } from "@/lib/workflow";

import { PlatformIcon } from "./platform-icon";

/** The one way to choose platforms: tap to select or deselect, several at once. */
export function PlatformPicker({ value, onChange, available = DESTINATIONS, label = "Platforms" }: {
  value: Destination[];
  onChange: (next: Destination[]) => void;
  available?: readonly Destination[];
  label?: string;
}) {
  const all = available.length > 0 && available.every((d) => value.includes(d));
  return (
    <div className="grid gap-2" role="group" aria-label={label}>
      <div className="flex items-center justify-between gap-2 text-sm">
        <span className="font-medium">
          {label}{" "}
          <span className="font-normal text-muted-foreground" aria-live="polite">
            {value.length ? `· ${value.length} selected` : "· none selected"}
          </span>
        </span>
        {available.length > 1 ? (
          <button type="button" className="min-h-8 px-1 text-xs font-medium text-primary hover:underline" onClick={() => onChange(all ? [] : [...available])}>
            {all ? "Clear all" : "Select all"}
          </button>
        ) : null}
      </div>
      <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
        {available.map((d) => {
          const on = value.includes(d);
          return (
            <button
              key={d}
              type="button"
              aria-pressed={on}
              onClick={() => onChange(DESTINATIONS.filter((x) => (x === d ? !on : value.includes(x))))}
              className={cn(
                "flex min-h-11 items-center gap-1.5 rounded-lg border px-2 text-left text-[13px] sm:gap-2 sm:px-3 sm:text-sm transition-colors",
                on ? "border-primary bg-brand-soft font-medium text-brand-soft-foreground" : "border-border bg-card hover:bg-accent",
              )}
            >
              <PlatformIcon destination={d} className="size-5 shrink-0" />
              <span className="min-w-0 flex-1 leading-tight break-words">{DESTINATION_LABELS[d]}</span>
              {on ? <Check className="size-3.5 shrink-0 sm:size-4" aria-hidden="true" /> : null}
            </button>
          );
        })}
      </div>
    </div>
  );
}
