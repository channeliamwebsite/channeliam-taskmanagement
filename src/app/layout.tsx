import type { Metadata, Viewport } from "next";
import { Geist, Geist_Mono } from "next/font/google";
import { ServiceWorkerRegister } from "@/components/app/service-worker-register";
import { Toaster } from "@/components/ui/sonner";
import { APP_TITLE, ORG_NAME, PWA_THEME_COLOR } from "@/lib/brand";
import { THEME_INIT_SCRIPT } from "@/lib/theme";

import "./globals.css";

const geistSans = Geist({
  variable: "--font-geist-sans",
  subsets: ["latin"],
});

const geistMono = Geist_Mono({
  variable: "--font-geist-mono",
  subsets: ["latin"],
});

export const metadata: Metadata = {
  title: {
    default: APP_TITLE,
    template: `%s | ${ORG_NAME}`,
  },
  description: `${ORG_NAME} internal task management`,
  applicationName: APP_TITLE,
  // manifest: src/app/manifest.ts; apple-touch-icon: src/app/apple-icon.png.
  appleWebApp: {
    capable: true,
    title: ORG_NAME,
    statusBarStyle: "default",
  },
  formatDetection: { telephone: false },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  // Content may extend under the iPhone notch / home indicator; the shell pads with safe-area insets.
  viewportFit: "cover",
  themeColor: PWA_THEME_COLOR,
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html
      lang="en"
      className={`${geistSans.variable} ${geistMono.variable} h-full antialiased`}
      // The theme script adds "dark" before React hydrates.
      suppressHydrationWarning
    >
      <head>
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT_SCRIPT }} />
      </head>
      <body className="min-h-full flex flex-col">
        {children}
        {/* --toast-bottom (globals.css) lifts toasts above the phone/tablet bottom bar. */}
        <Toaster
          position="bottom-right"
          richColors
          closeButton
          offset={{ bottom: "var(--toast-bottom)" }}
          mobileOffset={{ bottom: "var(--toast-bottom)" }}
        />
        <ServiceWorkerRegister />
      </body>
    </html>
  );
}
