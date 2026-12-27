const SUPABASE_URL = "https://igiahmrrihqpsxdyicfx.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_5DdczTbo3tXfs3CU5DJTvA_EuCef_sC";
const SITE_URL = "https://shoplink-nigeria.pages.dev";

function xmlEscape(value) {
  return String(value).replace(/[<>&'"]/g, character => ({
    "<": "&lt;",
    ">": "&gt;",
    "&": "&amp;",
    "'": "&apos;",
    '"': "&quot;"
  })[character]);
}

function buildSitemap(shops = []) {
  const urls = [
    "/",
    "/shops.html",
    "/privacy.html",
    "/terms.html",
    "/support.html"
  ].map(path => `  <url><loc>${SITE_URL}${path}</loc></url>`);

  for (const shop of shops) {
    if (!shop || typeof shop.slug !== "string" || !/^[a-z0-9-]{2,100}$/i.test(shop.slug)) continue;
    const location = `${SITE_URL}/store.html?slug=${encodeURIComponent(shop.slug)}`;
    const lastmod = shop.updated_at && !Number.isNaN(Date.parse(shop.updated_at))
      ? `<lastmod>${new Date(shop.updated_at).toISOString()}</lastmod>`
      : "";
    urls.push(`  <url><loc>${xmlEscape(location)}</loc>${lastmod}</url>`);
  }

  return `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.join("\n")}\n</urlset>\n`;
}

function xmlResponse(shops = []) {
  return new Response(buildSitemap(shops), {
    status: 200,
    headers: {
      "Content-Type": "application/xml; charset=utf-8",
      "Cache-Control": "public, max-age=300, s-maxage=300",
      "X-Content-Type-Options": "nosniff"
    }
  });
}

export async function onRequestGet() {
  try {
    const endpoint = new URL("/rest/v1/shops", SUPABASE_URL);
    endpoint.searchParams.set("select", "slug,updated_at");
    endpoint.searchParams.set("status", "eq.published");
    endpoint.searchParams.set("order", "updated_at.desc");
    endpoint.searchParams.set("limit", "5000");

    const response = await fetch(endpoint, {
      headers: {
        apikey: SUPABASE_PUBLISHABLE_KEY,
        Authorization: "Bearer " + SUPABASE_PUBLISHABLE_KEY,
        Accept: "application/json"
      }
    });

    if (!response.ok) {
      console.error("Sitemap shop lookup failed:", response.status);
      return xmlResponse();
    }

    const shops = await response.json();
    if (!Array.isArray(shops)) {
      console.error("Sitemap shop lookup returned an unexpected response.");
      return xmlResponse();
    }

    return xmlResponse(shops);
  } catch (error) {
    console.error("Sitemap generation failed; returning the valid core sitemap.", error);
    return xmlResponse();
  }
}
