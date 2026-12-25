/**
 * Security response headers (checklist §7, §17).
 * Applied to every response by the middleware; the CSP is nonce-based so Next.js'
 * inline RSC bootstrap scripts run without 'unsafe-inline' for scripts.
 * Safe to import from middleware (edge runtime) — no Node APIs.
 */

const SUPABASE_ORIGIN = (() => {
  try {
    return new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "").origin;
  } catch {
    return "";
  }
})();

export function generateNonce(): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin);
}

export function buildCsp(nonce: string): string {
  const isDev = process.env.NODE_ENV !== "production";
  const supabase = SUPABASE_ORIGIN;
  const supabaseWs = supabase.replace(/^https/, "wss");
  const directives = [
    `default-src 'self'`,
    // Next.js inline scripts carry the nonce; 'strict-dynamic' trusts what they load.
    // Cashfree's checkout script is one of those; its address is for browsers without 'strict-dynamic'.
    // Dev needs eval for React Refresh / webpack HMR.
    `script-src 'self' 'nonce-${nonce}' 'strict-dynamic' https://sdk.cashfree.com${isDev ? " 'unsafe-eval'" : ""}`,
    // Recharts (inline style attributes) and sonner (injected <style>) need inline styles.
    `style-src 'self' 'unsafe-inline'`,
    `img-src 'self' data: blob:${supabase ? ` ${supabase}` : ""}`,
    `font-src 'self' data:`,
    `connect-src 'self'${supabase ? ` ${supabase} ${supabaseWs}` : ""}${isDev ? " ws: wss:" : ""}`,
    // Cashfree's script opens a hidden frame, and on a phone its payment page in a frame.
    `frame-src 'self' https://*.cashfree.com`,
    `media-src 'self' blob:`,
    `worker-src 'self' blob:`,
    `manifest-src 'self'`,
    `object-src 'none'`,
    `base-uri 'self'`,
    // Cashfree's script posts a form to its payment page, which moves on between its own hosts.
    `form-action 'self' https://*.cashfree.com`,
    `frame-ancestors 'none'`,
    ...(isDev ? [] : [`upgrade-insecure-requests`]),
  ];
  return directives.join("; ");
}

export function applySecurityHeaders(headers: Headers, csp: string) {
  headers.set("Content-Security-Policy", csp);
  headers.set("X-Content-Type-Options", "nosniff");
  headers.set("Referrer-Policy", "strict-origin-when-cross-origin");
  headers.set("X-Frame-Options", "DENY");
  headers.set("X-DNS-Prefetch-Control", "off");
  // Cashfree's page opens a bank's page in a window of its own and has to see when it closes.
  headers.set("Cross-Origin-Opener-Policy", "same-origin-allow-popups");
  headers.set(
    "Permissions-Policy",
    // payment: on a phone Cashfree's page runs in a frame here and opens Google Pay through it.
    'camera=(self), microphone=(), geolocation=(), payment=(self "https://*.cashfree.com"), usb=(), browsing-topics=()',
  );
  if (process.env.NODE_ENV === "production") {
    headers.set("Strict-Transport-Security", "max-age=63072000; includeSubDomains; preload");
  }
}
