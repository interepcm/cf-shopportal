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

    return container.fetch(request);
  },
};

function getRegionFromCf(cf: any): string {
  const country = (cf.country || "").toLowerCase();

  if (["us", "ca"].includes(country)) return "us";
  if (["jp", "kr", "cn", "sg"].includes(country)) return "asia";
  if (["de", "fr", "nl", "gb", "it", "es"].includes(country)) return "eu";
  return "eu"; // default fallback
}