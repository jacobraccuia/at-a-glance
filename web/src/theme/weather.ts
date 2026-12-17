/**
 * A light touch of the local weather on the Auto sky.
 *
 * Weather comes from Open-Meteo (free, no key) for the device's rough location,
 * rounded to about a kilometer. It is checked at most every 30 minutes and only
 * nudges the sky a few percent toward a cloud, rain, snow, fog or storm tone,
 * and dims the stars when it is overcast.
 *
 * Same kinds and tints as ios/Taskr/Sky.swift and macos/TaskrMac/Sky.swift.
 * Change all three together.
 */
export type SkyWeather = "clear" | "cloudy" | "fog" | "rain" | "snow" | "storm";

export const WEATHER_STORAGE_KEY = "taskr.weatherSky";
const CACHE_KEY = "taskr.weatherNow";
const STALE_MS = 30 * 60_000;

interface Tint {
  dark: string;
  light: string;
  amount: number;
  stars: number;
}

export const WEATHER_TINTS: Record<SkyWeather, Tint> = {
  clear: { dark: "#000000", light: "#ffffff", amount: 0, stars: 1 },
  cloudy: { dark: "#5d6170", light: "#a3a7b2", amount: 0.1, stars: 0.35 },
  fog: { dark: "#777b86", light: "#b4b7be", amount: 0.14, stars: 0 },
  rain: { dark: "#2e4766", light: "#8ea3bd", amount: 0.12, stars: 0 },
  snow: { dark: "#c9d3e3", light: "#ffffff", amount: 0.07, stars: 0.25 },
  storm: { dark: "#120f22", light: "#6d6884", amount: 0.14, stars: 0 },
};

/** WMO weather code to a kind. */
export function weatherKind(code: number, cloudCover = 0): SkyWeather {
  if (code >= 95) return "storm";
  if ((code >= 71 && code <= 77) || code === 85 || code === 86) return "snow";
  if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) return "rain";
  if (code === 45 || code === 48) return "fog";
  if (code === 3 || (code === 2 && cloudCover >= 60)) return "cloudy";
  return "clear";
}

export function weatherSkyOn(): boolean {
  try {
    return localStorage.getItem(WEATHER_STORAGE_KEY) !== "off";
  } catch {
    return true;
  }
}

export function saveWeatherSkyOn(on: boolean): void {
  try {
    localStorage.setItem(WEATHER_STORAGE_KEY, on ? "on" : "off");
  } catch {
    /* ignore */
  }
}

function readCache(): { kind: SkyWeather; at: number } | null {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as { kind: SkyWeather; at: number };
    return parsed.kind in WEATHER_TINTS ? parsed : null;
  } catch {
    return null;
  }
}

/** The weather to draw now. Clear when it is off, unknown or more than three hours old. */
export function currentWeather(): SkyWeather {
  if (!weatherSkyOn()) return "clear";
  const cached = readCache();
  if (!cached || Date.now() - cached.at > 3 * 60 * 60_000) return "clear";
  return cached.kind;
}

let fetching = false;

/** Looks the weather up again when the last look is stale. Calls back when it changes. */
export function refreshWeather(onChange: () => void): void {
  if (!weatherSkyOn() || fetching || !("geolocation" in navigator)) return;
  const cached = readCache();
  if (cached && Date.now() - cached.at < STALE_MS) return;
  fetching = true;
  navigator.geolocation.getCurrentPosition(
    async (pos) => {
      try {
        const lat = pos.coords.latitude.toFixed(2);
        const lon = pos.coords.longitude.toFixed(2);
        const res = await fetch(
          `https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lon}&current=weather_code,cloud_cover`,
        );
        if (!res.ok) return;
        const body = (await res.json()) as { current?: { weather_code?: number; cloud_cover?: number } };
        const code = body.current?.weather_code;
        if (typeof code !== "number") return;
        const kind = weatherKind(code, body.current?.cloud_cover ?? 0);
        localStorage.setItem(CACHE_KEY, JSON.stringify({ kind, at: Date.now() }));
        if (kind !== cached?.kind) onChange();
      } catch {
        /* offline: keep the plain sky */
      } finally {
        fetching = false;
      }
    },
    () => {
      fetching = false;
    },
    { maximumAge: STALE_MS, timeout: 15_000, enableHighAccuracy: false },
  );
}

type RGB = [number, number, number];

function hex(h: string): RGB {
  return [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)];
}

function toward(color: string, target: string, t: number): string {
  const x = hex(color);
  const y = hex(target);
  const c = x.map((v, i) => Math.round(v + (y[i] - v) * t));
  return `#${c.map((v) => v.toString(16).padStart(2, "0")).join("")}`;
}

/** Nudges a sky color toward the weather's tone. */
export function weathered(color: string, kind: SkyWeather, light: boolean): string {
  const tint = WEATHER_TINTS[kind];
  if (tint.amount === 0) return color;
  return toward(color, light ? tint.light : tint.dark, tint.amount);
}
