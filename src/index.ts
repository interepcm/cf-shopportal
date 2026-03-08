import { Container, getContainer } from "@cloudflare/containers";

export class containerpool extends Container {
  defaultPort = 8080;
  sleepAfter = "2m";
  envVars = {
    MESSAGE: "I was passed in via the container class!",
  };

  override onStart() {
    console.log("Container successfully started");
  }

  override onStop() {
    console.log("Container successfully shut down");
  }

  override onError(error: unknown) {
    console.log("Container error:", error);
  }
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const requestUrl = new URL(request.url);
    const proxyRequest = rewriteHostForDomainScopedLaravel(request, requestUrl, env);

    // Geo-Region (vereinfacht) aus Cloudflare Request Object ermitteln
    const cf = (request as any).cf || {};
    const region = getRegionFromCf(cf);

    // Container-ID anhand Region selektieren
    const idByRegion: Record<string, string> = {
      eu: "container-eu",
      us: "container-us",
      asia: "container-asia",
    };
    
    const containerId = idByRegion[region] ?? idByRegion["eu"];

    // Container mit spezifischer ID holen
    const container = getContainer(env.CONTAINERPOOL, containerId);

    return container.fetch(proxyRequest);
  },
};

function getRegionFromCf(cf: any): string {
  const country = (cf.country || "").toLowerCase();

  if (["us", "ca"].includes(country)) return "us";
  if (["jp", "kr", "cn", "sg"].includes(country)) return "asia";
  if (["de", "fr", "nl", "gb", "it", "es"].includes(country)) return "eu";
  return "eu"; // default fallback
}

function rewriteHostForDomainScopedLaravel(request: Request, requestUrl: URL, env: Env): Request {
  const knownHosts = new Set([
    "shop.inter-epcm.com",
    "backend.inter-epcm.com",
    "www.inter-epcm.com",
  ]);

  if (knownHosts.has(requestUrl.hostname)) {
    return request;
  }

  const configuredUpstreamHost = (env as Env & { DEV_UPSTREAM_HOST?: string }).DEV_UPSTREAM_HOST;
  const upstreamHost = configuredUpstreamHost || "shop.inter-epcm.com";

  const rewrittenUrl = new URL(request.url);
  rewrittenUrl.hostname = upstreamHost;
  rewrittenUrl.port = "";

  const rewrittenHeaders = new Headers(request.headers);
  rewrittenHeaders.set("host", upstreamHost);
  rewrittenHeaders.set("x-forwarded-host", requestUrl.host);
  rewrittenHeaders.set("x-original-host", requestUrl.host);

  return new Request(rewrittenUrl.toString(), {
    method: request.method,
    headers: rewrittenHeaders,
    body: request.body,
    redirect: request.redirect,
    cf: request.cf,
  });
}
