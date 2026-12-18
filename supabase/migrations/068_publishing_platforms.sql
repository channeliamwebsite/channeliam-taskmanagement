-- 068: YouTube, LinkedIn and X (Twitter) as publishing destinations.
--
-- Only adds values to the existing enum. Publications, handover, assignment,
-- verification, RLS and grants are unchanged: every rule in 064/066 works per
-- destination value, so the new platforms behave exactly like the existing ones
-- (one row per item and platform, planned publisher, schedule, URL, verify).
-- No external posting: publishers still record the live URL by hand.
--
-- ADD VALUE cannot be undone with ALTER TYPE; see the rollback file.
alter type public.publish_destination add value if not exists 'YOUTUBE';
alter type public.publish_destination add value if not exists 'LINKEDIN';
alter type public.publish_destination add value if not exists 'TWITTER';
