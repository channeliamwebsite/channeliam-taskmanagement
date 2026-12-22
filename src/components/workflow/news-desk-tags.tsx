import { Badge } from "@/components/ui/badge";

/** Small content-type and stage badges for News Desk rows ("Poster + Article", "Writing"). */
export function NewsDeskTags({ contentType, stageLabel }: { contentType?: string | null; stageLabel?: string | null }) {
  if (!contentType && !stageLabel) return null;
  return (
    <>
      {contentType ? <Badge variant="violet" className="h-auto px-1.5 py-px text-[11px]">{contentType}</Badge> : null}
      {stageLabel ? <Badge variant="info" className="h-auto px-1.5 py-px text-[11px]">{stageLabel}</Badge> : null}
    </>
  );
}
