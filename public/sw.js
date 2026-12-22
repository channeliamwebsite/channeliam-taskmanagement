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
 * Browser push (076): shows the server's push (title, body, url, tag) and, on
 * click, focuses an open app tab on that page or opens one. Same-origin paths
 * only; the payload never carries more than the notification text and link.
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

self.addEventListener("push", (event) => {
  let data = {};
  try {
    data = event.data ? event.data.json() : {};
  } catch {
    data = { title: "TaskManagement", body: event.data ? event.data.text() : "" };
  }
  const url = typeof data.url === "string" && data.url.startsWith("/") && !data.url.startsWith("//") ? data.url : "/my-day";
  event.waitUntil(
    self.registration.showNotification(data.title || "TaskManagement", {
      body: data.body || "",
      tag: data.tag || undefined,
      icon: "/icons/icon-192.png",
      badge: "/icons/icon-192.png",
      data: { url },
    }),
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const target = new URL((event.notification.data && event.notification.data.url) || "/my-day", self.location.origin);
  if (target.origin !== self.location.origin) return;
  event.waitUntil(
    self.clients.matchAll({ type: "window", includeUncontrolled: true }).then(async (windows) => {
      const same = windows.find((w) => new URL(w.url).pathname === target.pathname);
      if (same) return same.focus();
      const any = windows.find((w) => new URL(w.url).origin === target.origin);
      if (any) {
        await any.focus();
        return any.navigate(target.href).catch(() => self.clients.openWindow(target.href));
      }
      return self.clients.openWindow(target.href);
    }),
  );
});
