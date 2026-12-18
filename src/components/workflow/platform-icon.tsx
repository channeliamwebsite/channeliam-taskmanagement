import { cn } from "@/lib/utils";
import { DESTINATION_LABELS, type Destination } from "@/lib/workflow";

/** Small, recognisable platform marks (no brand assets loaded; plain inline SVG). */
const MARKS: Record<Destination, { bg: string; glyph: React.ReactNode }> = {
  WEBSITE: {
    bg: "#475569",
    glyph: (
      <g fill="none" stroke="#fff" strokeWidth="1.6">
        <circle cx="12" cy="12" r="6.5" />
        <path d="M5.5 12h13M12 5.5c2 2 2 11 0 13M12 5.5c-2 2-2 11 0 13" />
      </g>
    ),
  },
  INSTAGRAM: {
    bg: "#d62976",
    glyph: (
      <g fill="none" stroke="#fff" strokeWidth="1.7">
        <rect x="6" y="6" width="12" height="12" rx="3.5" />
        <circle cx="12" cy="12" r="2.8" />
        <circle cx="15.6" cy="8.4" r="0.5" fill="#fff" />
      </g>
    ),
  },
  FACEBOOK: {
    bg: "#1877f2",
    glyph: <path fill="#fff" d="M13.2 19v-5.6h1.9l.3-2.3h-2.2V9.7c0-.7.2-1.1 1.1-1.1h1.2V6.6a15 15 0 0 0-1.7-.1c-1.7 0-2.9 1-2.9 3v1.6H9v2.3h1.9V19z" />,
  },
  YOUTUBE: {
    bg: "#ff0000",
    glyph: <path fill="#fff" d="M10 8.5v7l6-3.5z" />,
  },
  LINKEDIN: {
    bg: "#0a66c2",
    glyph: (
      <g fill="#fff">
        <rect x="6.5" y="10" width="2.4" height="7.5" />
        <circle cx="7.7" cy="7.6" r="1.4" />
        <path d="M10.6 10h2.3v1.1c.4-.7 1.2-1.3 2.4-1.3 2 0 2.6 1.3 2.6 3.2v4.5h-2.4v-4c0-.9-.2-1.7-1.1-1.7-1 0-1.4.7-1.4 1.7v4h-2.4z" />
      </g>
    ),
  },
  TWITTER: {
    bg: "#000000",
    glyph: <path fill="#fff" d="M15.3 6.5h1.9l-4.1 4.7 4.8 6.3h-3.8l-3-3.9-3.4 3.9H5.8l4.4-5-4.6-6h3.9l2.7 3.6zm-.7 9.9h1L9.2 7.6H8.1z" />,
  },
};

export function PlatformIcon({ destination, className }: { destination: Destination; className?: string }) {
  const m = MARKS[destination];
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true" className={cn("size-4 shrink-0", className)}>
      <rect width="24" height="24" rx="6" fill={m.bg} />
      {m.glyph}
    </svg>
  );
}

/** Icon + name, used wherever a destination is shown. */
export function PlatformLabel({ destination, className }: { destination: Destination; className?: string }) {
  return (
    <span className={cn("inline-flex items-center gap-1.5", className)}>
      <PlatformIcon destination={destination} />
      {DESTINATION_LABELS[destination]}
    </span>
  );
}
