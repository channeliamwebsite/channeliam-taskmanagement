"use client";

import { useEffect } from "react";

/**
 * Registers /sw.js (offline fallback page only; see public/sw.js). Production
 * builds only, so `next dev` keeps its normal reload behaviour.
 */
export function ServiceWorkerRegister() {
  useEffect(() => {
    if (process.env.NODE_ENV !== "production" || !("serviceWorker" in navigator)) return;
    const register = () => {
      navigator.serviceWorker.register("/sw.js", { scope: "/", updateViaCache: "none" }).catch(() => {
        // Installation still works without it; nothing to tell the user.
      });
    };
    // Off the critical path: after the page has finished loading.
    if (document.readyState === "complete") register();
    else window.addEventListener("load", register, { once: true });
  }, []);
  return null;
}
