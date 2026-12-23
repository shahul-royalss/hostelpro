/**
 * Owner plans as printed on the public site. The database table `platform_plans` is what the app
 * charges against and what an owner sees under Plan & billing; change both together.
 */
export const SITE_PLANS = [
  {
    id: "monthly",
    name: "Monthly",
    total: 1099,
    perMonth: 1099,
    note: "Renew one month at a time.",
  },
  {
    id: "quarterly",
    name: "Quarterly",
    total: 2997,
    perMonth: 999,
    note: "Three months paid together.",
  },
  {
    id: "yearly",
    name: "Yearly",
    total: 11508,
    perMonth: 959,
    note: "Twelve months paid together, with one extra month free.",
  },
] as const;

export const rupees = (n: number) => "₹" + n.toLocaleString("en-IN");
