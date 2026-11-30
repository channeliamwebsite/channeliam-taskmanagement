-- =============================================================================
-- 055_daily_reports_super_admin_only_read.sql
--
-- Security correction: daily_reports (morning plan + evening report) must be
-- readable only by its own author, or company-wide by Super Admin. The
-- original 002 policy also let a workspace Admin read every daily_reports
-- row in their workspace -- every employee's and every other Admin's
-- morning/evening report, both through the app's "Team updates" view and
-- through any direct API/DB call using the Admin's own session (RLS, not
-- app-level filtering, was the actual boundary). Operational Manager was
-- never granted a matching branch here, so this migration only removes
-- reach Admin already had; it grants nothing new to anyone.
--
-- New authorization, replacing the single 002 SELECT policy:
--   * user_id = auth.uid()        -- everyone reads their own reports
--   * private.is_company_admin()  -- Super Admin reads every report,
--     company-wide (unchanged from before -- same helper 025 already uses
--     for every other company-wide read policy)
--
-- INSERT/UPDATE/DELETE policies (002/010) and the write lock-down (submission
-- only through submit_morning_plan/submit_evening_report, 009/010) are
-- untouched -- every role keeps submitting exactly as before. No other
-- table or policy is touched.
-- =============================================================================

drop policy if exists "daily_reports: own reports, or admins of the workspace" on public.daily_reports;

create policy "daily_reports: own reports, or company-wide for super admin"
  on public.daily_reports for select to authenticated
  using (
    user_id = (select auth.uid())
    or private.is_company_admin()
  );
