"use server";

import { revalidatePath } from "next/cache";
import { z } from "zod";
import { assertRole, errorMessage } from "@/lib/permissions";
import { LIMITS, rateLimit } from "@/lib/rate-limit";
import { createClient } from "@/lib/supabase/server";
import { fail, ok, type ActionResult, type UserRole } from "@/lib/types";

/**
 * Rent paid straight to the owner's UPI ID. The tenant's word never marks a month as paid: only the
 * owner's answer does, and the database decides who may say what.
 */

/** What the database answered. "changed" carries the amount that is owed now. */
export interface SentReply {
  state: string;
  amount_paise?: number;
}

const TOO_OFTEN = "You're doing that too often. Please wait a while and try again.";

const sentSchema = z.object({
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/),
  paise: z.number().int().positive(),
  upiId: z.string().trim().min(3).max(256),
  utr: z.string().max(40).transform((v) => v.replace(/\s/g, "")).refine((v) => v === "" || /^\d{12}$/.test(v)),
});

const decideSchema = z.object({
  id: z.string().uuid(),
  received: z.boolean(),
  note: z.string().trim().max(200, "Keep the note under 200 letters."),
});

/** The database functions raise 22023 and 42501 with words meant for the person; built-in refusals are not. */
function words(error: { code?: string; message?: string }): string {
  const ours = error.code === "22023" || (error.code === "42501" && !/permission denied|row-level security/i.test(error.message ?? ""));
  return ours && error.message ? error.message : errorMessage(error);
}

async function signedIn(role: UserRole, limit: { max: number; windowSeconds: number } = LIMITS.uploadPerUser) {
  const user = await assertRole(role);
  const rl = await rateLimit(`direct-rent:${user.id}`, limit.max, limit.windowSeconds);
  return rl.allowed ? createClient() : null;
}

/** The tenant says the money was sent. The owner gets a message and looks in the bank. */
export async function directRentSent(input: z.input<typeof sentSchema>): Promise<ActionResult<SentReply>> {
  const parsed = sentSchema.safeParse(input);
  if (!parsed.success) {
    return fail(
      parsed.error.issues.some((i) => i.path[0] === "utr")
        ? "The UPI reference has 12 digits. You can also leave it empty."
        : "Refresh this page and try again.",
    );
  }
  try {
    const db = await signedIn("student");
    if (!db) return fail(TOO_OFTEN);
    const { month, paise, upiId, utr } = parsed.data;
    const { data, error } = await db.rpc("st_direct_rent_sent", {
      p_month: month,
      p_amount_paise: paise,
      p_upi_id: upiId,
      p_utr: utr || null,
    });
    if (error) return fail(words(error));
    revalidatePath("/student");
    return typeof data?.state === "string" ? ok(data as SentReply) : fail("Something went wrong. Please try again.");
  } catch (e) {
    return fail(errorMessage(e));
  }
}

/** The tenant takes it back while the owner has not answered yet. */
export async function withdrawDirectRent(id: string): Promise<ActionResult<null>> {
  if (!z.string().uuid().safeParse(id).success) return fail("Refresh this page and try again.");
  try {
    const db = await signedIn("student");
    if (!db) return fail(TOO_OFTEN);
    const { error } = await db.rpc("st_direct_rent_withdraw", { p_id: id });
    if (error) return fail(words(error));
    revalidatePath("/student");
    return ok(null);
  } catch (e) {
    return fail(errorMessage(e));
  }
}

/** The owner looked in the bank: the money is there, or it is not. */
export async function decideDirectRent(input: z.input<typeof decideSchema>): Promise<ActionResult<null>> {
  const parsed = decideSchema.safeParse(input);
  if (!parsed.success) return fail(parsed.error.issues.find((i) => i.path[0] === "note")?.message ?? "Refresh this page and try again.");
  try {
    const db = await signedIn("owner", LIMITS.writePerUser);
    if (!db) return fail(TOO_OFTEN);
    const { error } = await db.rpc("ow_direct_rent_decide", {
      p_id: parsed.data.id,
      p_received: parsed.data.received,
      p_note: parsed.data.note || null,
    });
    if (error) return fail(words(error));
    revalidatePath("/owner", "layout");
    return ok(null);
  } catch (e) {
    return fail(errorMessage(e));
  }
}
