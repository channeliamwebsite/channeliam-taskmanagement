import type { MetadataRoute } from "next";

import { DEFAULT_AUTHENTICATED_ROUTE } from "@/lib/auth/routes";
import { APP_TITLE, ORG_NAME, PRODUCT_NAME, PWA_BACKGROUND_COLOR, PWA_THEME_COLOR } from "@/lib/brand";

/**
 * Web app manifest, served at /manifest.webmanifest. Makes the app installable
 * (Chrome / Edge on Windows and Android; iOS uses the apple-* metadata in
 * layout.tsx). Excluded from the auth proxy because browsers fetch it without
 * cookies.
 */
export default function manifest(): MetadataRoute.Manifest {
  return {
    id: "/",
    name: APP_TITLE,
    // Home-screen label: short enough not to be truncated on phones.
    short_name: ORG_NAME,
    description: `${ORG_NAME} ${PRODUCT_NAME.toLowerCase()}`,
    // Signed-out users are sent on to /login by the proxy.
    start_url: DEFAULT_AUTHENTICATED_ROUTE,
    scope: "/",
    display: "standalone",
    background_color: PWA_BACKGROUND_COLOR,
    theme_color: PWA_THEME_COLOR,
    categories: ["productivity", "business"],
    icons: [
      { src: "/icons/icon-192.png", sizes: "192x192", type: "image/png", purpose: "any" },
      { src: "/icons/icon-512.png", sizes: "512x512", type: "image/png", purpose: "any" },
      { src: "/icons/maskable-512.png", sizes: "512x512", type: "image/png", purpose: "maskable" },
    ],
    shortcuts: [
      { name: "My Day", url: "/my-day", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
      { name: "My Tasks", url: "/tasks", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
      { name: "Workflow", url: "/workflow", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
      { name: "Inbox", url: "/inbox", icons: [{ src: "/icons/icon-192.png", sizes: "192x192" }] },
    ],
  };
}
