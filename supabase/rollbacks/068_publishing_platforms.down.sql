-- Rollback for 068. Postgres cannot drop an enum value, and the extra values are
-- harmless while unused, so the safe rollback is to deploy the previous app
-- (which never offers them) and leave the type as is.
--
-- Only if the values must really go: refuse while any row uses them, then
-- rebuild the type. Run inside one transaction.
do $$
begin
  if exists (select 1 from public.task_publications where destination::text in ('YOUTUBE', 'LINKEDIN', 'TWITTER')) then
    raise exception 'Publications use YouTube, LinkedIn or X: remove them first';
  end if;
end $$;
-- Full removal (optional, needs every dependent function recompiled; not normally required):
--   alter type public.publish_destination rename to publish_destination_068;
--   create type public.publish_destination as enum ('WEBSITE', 'INSTAGRAM', 'FACEBOOK');
--   alter table public.task_publications alter column destination type public.publish_destination
--     using destination::text::public.publish_destination;
--   drop type public.publish_destination_068;
