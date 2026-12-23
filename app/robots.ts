import type { MetadataRoute } from "next";
import { SITE_URL } from "@/lib/site-url";

// The product overview and policies are public. Keep auth and workspace URLs private.
export default function robots(): MetadataRoute.Robots {
  return {
    rules: [{
      userAgent: "*",
      allow: ["/$", "/about$", "/pricing$", "/contact$", "/legal$", "/legal/", "/icons/", "/_next/static/"],
      disallow: "/",
    }],
    sitemap: SITE_URL + "/sitemap.xml",
  };
}
