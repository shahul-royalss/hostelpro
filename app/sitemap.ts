import type { MetadataRoute } from "next";
import { SITE_URL } from "@/lib/site-url";

export default function sitemap(): MetadataRoute.Sitemap {
  return ["", "/about", "/pricing", "/contact", "/legal/terms", "/legal/privacy", "/legal/refunds", "/legal/delivery", "/legal/account-deletion"]
    .map((path) => ({ url: SITE_URL + path }));
}
