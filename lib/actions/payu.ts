"use server";

import { assertRole, errorMessage } from "@/lib/permissions";
import { createClient } from "@/lib/supabase/server";
import { fail, ok, type ActionResult } from "@/lib/types";

export type PayOrder =
  | { purpose: "rent"; month: string; paise: number }
  | { purpose: "plan"; hostelId: string; planId: string | null };

/** What the payu-checkout Edge Function answered. "ready" carries the signed form for PayU's page. */
export interface PayReply {
  state: string;
  amount_paise?: number | null;
  note?: string | null;
  can_restart?: boolean;
  action?: string;
  fields?: Record<string, string>;
}

const UNREACHABLE = "Could not reach PayU. If money left your account, do not pay again. Check again in a minute.";

/**
 * Asks about a payment, or for the signed form to start one. The Edge Function checks the signed-in
 * person again and takes the amount, the property and the receiving account from the database.
 */
export async function payWithPayu(
  order: PayOrder,
  options: { open?: boolean; email?: string; restart?: boolean } = {},
): Promise<ActionResult<PayReply>> {
  try {
    await assertRole(order.purpose === "rent" ? "student" : "owner");
    const db = await createClient();
    const { data, error } = await db.functions.invoke("payu-checkout", {
      body: {
        web: true,
        action: options.open ? "open" : "status",
        email: options.email,
        restart: options.restart === true,
        ...(order.purpose === "rent"
          ? { purpose: "rent", month: order.month, expected_paise: order.paise }
          : { purpose: "plan", hostel_id: order.hostelId, plan_id: order.planId }),
      },
    });
    if (error) {
      const reply = await (error as { context?: Response }).context?.json?.().catch(() => null);
      return fail(typeof reply?.error === "string" ? reply.error : UNREACHABLE);
    }
    return typeof data?.data?.state === "string" ? ok(data.data as PayReply) : fail(UNREACHABLE);
  } catch (e) {
    return fail(errorMessage(e, UNREACHABLE));
  }
}
