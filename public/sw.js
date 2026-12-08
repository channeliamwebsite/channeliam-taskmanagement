/*
 * Service worker for the installed app (PWA).
 *
 * Deliberately minimal and SAFE for an authenticated app:
 *  - Caches exactly one thing: the static, public /offline.html page and its icon.
 *  - Never caches pages, RSC payloads, API / Supabase responses or Server
 *    Actions; every request goes straight to the network as if there were no
 *    service worker.
 *  - Only when a full-page navigation fails because the device is offline does
 *    it show /offline.html instead of the browser's error page.
 *
 * Bump VERSION when offline.html changes.
 */
const VERSION = "v1";
const CACHE = `tm-offline-${VERSION}`;
const OFFLINE_URL = "/offline.html";
const PRECACHE = [OFFLINE_URL, "/icons/icon-192.png"];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches
      .open(CACHE)
      .then((cache) => cache.addAll(PRECACHE.map((url) => new Request(url, { cache: "reload" }))))
      .then(() => self.skipWaiting()),
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => k.startsWith("tm-offline-") && k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (event) => {
  const { request } = event;
  // Same-origin icon used by the offline page.
  if (request.method === "GET" && new URL(request.url).pathname === "/icons/icon-192.png") {
    event.respondWith(fetch(request).catch(() => caches.match("/icons/icon-192.png")));
    return;
  }
  // Only top-level page loads; everything else is left to the browser untouched.
  if (request.mode !== "navigate" || request.method !== "GET") return;
  event.respondWith(
    fetch(request).catch(async () => (await caches.match(OFFLINE_URL)) ?? Response.error()),
  );
});
