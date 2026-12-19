const isDev = process.env.NODE_ENV === "development";

// Supabase is the only outside service the browser talks to (data, sign-in, live updates).
const supabaseOrigin = (() => {
  try {
    return new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "").origin;
  } catch {
    return "";
  }
})();
const supabaseSocket = supabaseOrigin.replace(/^https:/, "wss:");

// Inline scripts stay allowed: the theme and app-entry scripts in app/layout.tsx run before the
// page draws, and nonces would force every page to render on demand. The rest still limits where
// scripts, data and frames can come from.
const contentSecurityPolicy = [
  "default-src 'self'",
  `script-src 'self' 'unsafe-inline'${isDev ? " 'unsafe-eval'" : ""}`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' blob: data:",
  "font-src 'self' data:",
  // Focus music can play from any https link the person pastes.
  "media-src 'self' blob: data: https:",
  `connect-src 'self'${supabaseOrigin ? ` ${supabaseOrigin} ${supabaseSocket}` : ""}${isDev ? " ws:" : ""}`,
  "worker-src 'self'",
  "manifest-src 'self'",
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'self'",
  "frame-ancestors 'none'",
  ...(isDev ? [] : ["upgrade-insecure-requests"])
].join("; ");

const securityHeaders = [
  { key: "Content-Security-Policy", value: contentSecurityPolicy },
  { key: "X-Frame-Options", value: "DENY" },
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  // Microphone: voice input in the assistant. Nothing else needs device access.
  { key: "Permissions-Policy", value: "camera=(), microphone=(self), geolocation=(), payment=(), usb=(), interest-cohort=()" },
  { key: "Strict-Transport-Security", value: "max-age=63072000" }
];

/** @type {import('next').NextConfig} */
const nextConfig = {
  // Let the dev server be opened from any private-network IP (phone, VPN,
  // WSL/Hyper-V adapters) — these addresses change, so allow the ranges.
  allowedDevOrigins: ["10.*.*.*", "172.*.*.*", "192.168.*.*"],
  poweredByHeader: false,
  async headers() {
    return [{ source: "/:path*", headers: securityHeaders }];
  }
};

export default nextConfig;
