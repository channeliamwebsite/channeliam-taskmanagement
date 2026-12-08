import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  /* config options here */
  experimental: {
    agentFeedback: true,
    // HR profile photos are up to 2 MB (bucket limit, 035); the form adds a little overhead.
    serverActions: {
      bodySizeLimit: "3mb",
    },
    // Keep pages the user has just visited in the browser's own memory for 30 s,
    // so switching back to a tab shows it instantly instead of re-rendering it
    // on the server. Per browser tab only (nothing shared, nothing on disk);
    // every Server Action clears it after a change (src/lib/refresh-all.ts).
    staleTimes: {
      dynamic: 30,
    },
  },
  // The service worker must never be served stale, or a fixed version could not reach installed apps.
  async headers() {
    return [
      {
        source: "/sw.js",
        headers: [
          { key: "Cache-Control", value: "no-cache, no-store, must-revalidate" },
          { key: "Content-Type", value: "application/javascript; charset=utf-8" },
        ],
      },
    ];
  },
  cacheComponents: true,
  partialPrefetching: true,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
