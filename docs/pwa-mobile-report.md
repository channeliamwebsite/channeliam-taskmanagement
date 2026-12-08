# PWA, mobile experience and performance (branch `feature/pwa-mobile`)

Cut from `feature/workflow-2.0` (2d0c86a). No migrations, no new dependencies,
no notification features. Roles, permissions, RLS, workflows, publishing,
timers, Inbox and uploads are untouched: every change is presentation, PWA
metadata, or the order in which existing read queries are sent.

## 1. Installable app (PWA)

| Piece | File |
|---|---|
| Web app manifest (`/manifest.webmanifest`): name, short name "Channel I'm", standalone, start `/my-day`, brand red `#d92232` theme, white splash, 192/512 + maskable icons, shortcuts (My Day, My Tasks, Workflow, Inbox) | `src/app/manifest.ts` |
| iOS: apple-touch-icon 180 px, `apple-mobile-web-app-capable`, title, status bar | `src/app/apple-icon.png`, `metadata.appleWebApp` in `src/app/layout.tsx` |
| Viewport: `viewport-fit=cover` (notch / home indicator), theme colour | `viewport` in `src/app/layout.tsx` |
| Icons (generated from `public/brand.webp`; re-run with a >= 512 px logo for sharper icons) | `public/icons/*`, `scripts/pwa/generate-icons.mjs` |
| Service worker: **offline fallback page only**. Caches just `/offline.html` + one icon; never caches pages, RSC payloads, Supabase/API responses or Server Actions; only intercepts top-level page loads and only answers when the network fails. Registered after `load`, production builds only; served `no-cache`. | `public/sw.js`, `public/offline.html`, `src/components/app/service-worker-register.tsx`, `next.config.ts` |
| Manifest, `sw.js` and `offline.html` excluded from the auth proxy (browsers fetch the manifest without cookies; it was being redirected to `/login`) | `src/proxy.ts` |

Verified on the staging build: manifest, icons, `sw.js`, `offline.html` all
return 200 **without cookies**; head contains manifest, theme-color,
apple-touch-icon and apple meta tags. `sw.js` passes `node --check`.
**Not verified:** service-worker registration and the actual install prompt —
the desktop app's built-in browser blocks service workers. Check in real
Chrome/Edge (Windows), Android Chrome and iPhone Safari (checklist section 1).

## 2. Mobile UI (all four roles)

- **Bottom tab bar** below `lg` (phones and tablets): the role's four most-used
  pages + **Menu** (opens the existing full menu sheet). Super Admin: Dashboard,
  Team, Workflow, Inbox. Operational Manager / Admin / Individual: My Day, My
  Tasks, Workflow, Inbox. Only links already in each role's menu; unread badge
  on Inbox; safe-area padding. Desktop sidebar unchanged.
- **Touch targets:** on touch screens (`pointer: coarse`) every button, select,
  input, menu item and tab is >= 44 px; form fields use 16 px text so iPhone
  does not zoom on focus. Mouse/trackpad keeps the dense desktop layout.
- **My Tasks filters:** below `lg` only the client picker and a **Filters (n)**
  button show; the rest folds away. First task moved from y = 715 px to
  y = 363 px on a 390 px phone (it was below the first screen).
- **Task list:** titles wrap to two lines on phones instead of truncating.
- **Task board:** columns swipe one per screen with snap scrolling; each card
  has a status picker on touch screens (drag-and-drop does not work with touch).
- **Task details:** on phones the Details panel (status, dates, progress,
  assignees) comes first, above description and comments.
- **Stat cards:** smaller icon/padding on phones, labels wrap to two lines
  (were cut off, e.g. "In producti…").
- **Workflow:** department tabs scroll sideways in one row on phones.
- **Page-width bugs fixed:** Dashboard, Team Today, Turnaround and workflow item
  pages were wider than the phone (browser zoomed out to 600–730 px): sections
  holding wide tables now let the table scroll inside the card, and horizontal
  scroll boxes contain their absolutely positioned (screen-reader) labels.
  21 Super Admin pages scanned at 390 px: all fit.
- Toasts sit above the bottom bar.

Checked in the built-in browser against staging at 390 x 844 (iPhone), 412 x 915
(Android), 768 x 1024 (tablet) and 1366 x 800 (desktop) as the QA **Super Admin**.
Operational Manager / Admin / Individual pages share the same components, but
their own screens (My Day, board with status pickers, approve / submit buttons)
were not opened with those accounts — covered by the employee checklist.

## 3. Performance

Server work is dominated by sequential Supabase round trips from the server to
staging (~300–700 ms each, varying run to run). Two loaders sent independent
queries one after another:

- **Task details** (`getTask`): task -> ancestors -> subtasks -> counts ran
  strictly in sequence; now task + subtasks together, then ancestors + counts
  together, and the page starts comments alongside the task. 4 sequential round
  trips after the session check -> 2.
- **Workflow pages** (`assemble` in `src/lib/data/workflow.ts`, used by the
  workflow boards, publishing queue, workflow item and Turnaround): status
  history now comes embedded in the stages query (same RLS), so stages,
  publications and history load in one parallel round trip instead of two.

### Before / after (same staging data, both builds running side by side, measured in the same minutes)

Full server render incl. streamed content, median of 7, QA Super Admin, ms:

| Page | Before | After | Change |
|---|---:|---:|---:|
| Task details | 1732 | 1426 | **-18%** |
| Workflow board (News) | 1396 | 1158 | **-17%** |
| Publishing queue | 1389 | 1174 | **-15%** |
| Workflow item | 1551 | 1174 | **-24%** |
| My Tasks (all) — not changed, control | 806 | 796 | noise |
| Switching client (My Tasks, client filter) — control | 1059 | 1098 | noise |
| My Day — control | 666 | 651 | noise |
| Dashboard — control | 1686 | 1537 | noise |

(An earlier sequential before/after run varied by up to 50% on unchanged pages,
which is why the final numbers were taken with both builds side by side.)

Client side, cold load of My Tasks at 390 px: JS 241 -> 242 KB, CSS 23 -> 24 KB
(compressed), fonts 51 KB, HTML ~21 KB — the mobile work adds ~2 KB. The
service worker registers after `load`, so it adds nothing to first render.
Workflow / publishing list scroll at 390 px: 60 fps (p95 frame 16.8 ms, no
dropped frames).

**Throttled network:** the built-in browser cannot throttle, so this is an
estimate, not a measurement: on Chrome's "Slow 4G" profile (~1.6 Mbit/s,
150 ms RTT) the ~336 KB cold load is ~1.7 s of transfer plus the server render
above, i.e. roughly 3–4 s for the first visit; later navigations reuse the
cached JS and fetch only the page payload (tens of KB).

**Status update:** not timed. The QA Super Admin is read-only and no staging
data was changed. The status pickers were already optimistic (instant) and the
server action is unchanged.

**Not changed (and why):** the Super Admin dashboard was already batched in
earlier performance work; its remaining waits are dependent queries inside
helpers (projects -> per-project counts, attendance settings -> sessions).

## 4. Notes

- `next build` intermittently stops after a successful build with a Next.js
  **security advisory** for 16.4.2 (build output is complete). Upgrading Next.js
  was out of scope here; worth doing separately.
- `.claude/launch.json` and `scripts/run-staging-local.ps1` were used locally
  and are not committed.
