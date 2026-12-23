import { headers } from "next/headers";
import { Smartphone } from "lucide-react";
import { signOut } from "@/lib/actions/session";

export const metadata = { title: "Finish setting up", robots: { index: false, follow: false } };

const PLAY_URL = "https://play.google.com/store/apps/details?id=com.nivorasr.app";

/**
 * A signed-in person with no property yet (lib/permissions.ts, requireHostelContext). Adding a
 * property and asking to join one both happen in the Android app, so this page says so.
 * headers() keeps it dynamic so the CSP nonce is present, as on app/install.
 */
export default async function OnboardingPage() {
  await headers();
  return (
    <div className="relative flex min-h-dvh items-center justify-center overflow-hidden px-page-mobile py-10">
      <div className="ambient-glow" aria-hidden />
      <main className="relative z-10 w-full max-w-md">
        <div className="glass-card flex flex-col items-center gap-4 p-8 text-center md:p-10">
          <div className="flex h-12 w-12 items-center justify-center rounded-control bg-navy text-white">
            <Smartphone className="h-6 w-6" strokeWidth={1.75} />
          </div>
          <div>
            <h1 className="text-title text-navy">Finish setting up in the app</h1>
            <p className="mt-1 text-sm text-muted">
              Your account is not linked to a property yet. In the Android app, owners add their
              property, and tenants and staff ask to join one. Then sign in here again.
            </p>
          </div>
          <a
            href={PLAY_URL}
            className="mt-2 inline-flex h-12 items-center justify-center rounded-control bg-navy px-5 text-sm font-medium text-white transition-opacity hover:opacity-90"
          >
            Open Google Play
          </a>
          <form action={signOut}>
            <button type="submit" className="h-12 px-4 text-sm font-medium text-navy underline underline-offset-4">
              Sign out
            </button>
          </form>
        </div>
      </main>
    </div>
  );
}
