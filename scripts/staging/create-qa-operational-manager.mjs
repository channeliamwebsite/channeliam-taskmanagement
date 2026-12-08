// Creates ONE temporary QA Operational Manager account on the STAGING Supabase
// project only (approved 2026-12-08 for the TaskManagement 2.0 OM UI check):
//
//   node scripts/staging/create-qa-operational-manager.mjs
//
// * Reads .env.staging (git-ignored). Refuses unless the URL is the staging
//   project zjldhnfsjdnpeolqxqmc; refuses any production reference.
// * The service role key is used ONLY to create the user (confirmed, no email
//   sent) and set role OPERATIONAL_MANAGER -- the same way the other staging QA
//   accounts were created. No workspace membership is added: an Operational
//   Manager is company-wide by role, exactly as in production.
// * Stops if the account already exists; never deletes or updates other data.
// * The password is random and appended to .env.qa-accounts (git-ignored); it
//   is never printed.
// To remove the account later: Supabase dashboard (staging) -> Authentication
// -> Users -> qa-om@channeliam-qa.test -> Delete user.
import { createClient } from "@supabase/supabase-js";
import { randomBytes } from "node:crypto";
import { appendFileSync, existsSync, readFileSync } from "node:fs";

const STAGING_REF = "zjldhnfsjdnpeolqxqmc";
const PRODUCTION_REF = "ptgtsrbaxczphezegial";
const OUT = ".env.qa-accounts";
const EMAIL = "qa-om@channeliam-qa.test";

const stop = (msg) => {
  console.error(`STOPPED: ${msg}`);
  process.exit(1);
};
const env = Object.fromEntries(
  readFileSync(".env.staging", "utf8")
    .split(/\r?\n/)
    .map((l) => l.match(/^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\s*$/))
    .filter(Boolean)
    .map((m) => [m[1], m[2].trim().replace(/^["']|["']$/g, "")]),
);
const url = env.NEXT_PUBLIC_SUPABASE_URL ?? "";
const service = env.SUPABASE_SERVICE_ROLE_KEY;
if (!url.includes(STAGING_REF)) stop(`NEXT_PUBLIC_SUPABASE_URL is not the staging project (${STAGING_REF}).`);
if (Object.values(env).some((v) => String(v).includes(PRODUCTION_REF))) stop(".env.staging contains a production reference.");
if (!service) stop("SUPABASE_SERVICE_ROLE_KEY is required in .env.staging.");
if (existsSync(OUT) && readFileSync(OUT, "utf8").includes("QA_OPERATIONAL_MANAGER_EMAIL=")) stop(`${OUT} already has an Operational Manager entry. Nothing was changed.`);

const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
const { data: existing, error: listError } = await admin.auth.admin.listUsers({ perPage: 1000 });
if (listError) stop(`listing users: ${listError.message}`);
if (existing.users.some((u) => u.email?.toLowerCase() === EMAIL)) stop(`${EMAIL} already exists on staging. Nothing was changed.`);

const password = `Qa-${randomBytes(12).toString("base64url")}-1`;
const { data, error } = await admin.auth.admin.createUser({
  email: EMAIL,
  password,
  email_confirm: true,
  user_metadata: { full_name: "QA Operational Manager" },
});
if (error || !data.user) stop(`creating ${EMAIL}: ${error?.message ?? "no user returned"}`);
appendFileSync(OUT, `QA_OPERATIONAL_MANAGER_EMAIL=${EMAIL}\nQA_OPERATIONAL_MANAGER_PASSWORD=${password}\n`);

const { error: roleError } = await admin
  .from("profiles")
  .update({ role: "OPERATIONAL_MANAGER", full_name: "QA Operational Manager" })
  .eq("id", data.user.id);
if (roleError) stop(`setting the role: ${roleError.message} (the user exists; its password is in ${OUT})`);

console.log(`Done (staging only): ${EMAIL} created as OPERATIONAL_MANAGER. Password appended to ${OUT} (not printed).`);
