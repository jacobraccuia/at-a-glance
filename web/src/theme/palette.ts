import { skyAt, type SkyStyle, type Tone } from "./sky";
import { WEATHER_TINTS, currentWeather, refreshWeather, saveWeatherSkyOn, weathered } from "./weather";

export const PALETTE_STORAGE_KEY = "taskr.palette";
export const SKY_STYLE_STORAGE_KEY = "taskr.skyStyle";

export type PaletteId = "night" | "clear" | "warm" | "dusk";
export type PaletteChoice = "auto" | PaletteId;

export const PALETTES: { id: PaletteId; label: string; hint: string }[] = [
  { id: "night", label: "Night", hint: "Soft indigo" },
  { id: "clear", label: "Clear", hint: "Daylight" },
  { id: "warm", label: "Warm", hint: "Morning" },
  { id: "dusk", label: "Dusk", hint: "Evening" },
];

const THEME_COLORS: Record<PaletteId, string> = {
  night: "#0e0f1c",
  clear: "#d5e7ff",
  warm: "#ffd7ae",
  dusk: "#cdcaf5",
};

const TONES: Record<PaletteId, Tone> = { night: "dark", clear: "light", warm: "light", dusk: "light" };

export function readPaletteChoice(): PaletteChoice {
  try {
    const raw = localStorage.getItem(PALETTE_STORAGE_KEY);
    if (raw === "night" || raw === "clear" || raw === "warm" || raw === "dusk" || raw === "auto") return raw;
  } catch {
    /* private mode */
  }
  return "auto";
}

export function readSkyStyle(): SkyStyle {
  try {
    const raw = localStorage.getItem(SKY_STYLE_STORAGE_KEY);
    if (raw === "dark" || raw === "light" || raw === "daynight" || raw === "system") return raw;
  } catch {
    /* private mode */
  }
  return "dark";
}

/** Turns the weather tint on or off and repaints. Turning it on asks for location. */
export function setWeatherSky(on: boolean): void {
  saveWeatherSkyOn(on);
  applyPalette(readPaletteChoice());
  if (on) refreshWeather(() => applyPalette(readPaletteChoice()));
}

export function saveSkyStyle(style: SkyStyle): void {
  try {
    localStorage.setItem(SKY_STYLE_STORAGE_KEY, style);
  } catch {
    /* ignore */
  }
  applyPalette(readPaletteChoice());
}

/** Paints the background. Auto is the moving sky; the rest stay put. */
export function applyPalette(choice: PaletteChoice, now = new Date()): Tone {
  const root = document.documentElement;
  const meta = document.querySelector('meta[name="theme-color"]');
  if (choice === "auto") {
    const sky = skyAt(readSkyStyle(), now);
    const weather = currentWeather();
    const light = sky.tone === "light";
    sky.top = weathered(sky.top, weather, light);
    sky.bottom = weathered(sky.bottom, weather, light);
    root.dataset.theme = "sky";
    root.dataset.tone = sky.tone;
    root.dataset.weather = weather;
    root.style.setProperty("--stars", String(WEATHER_TINTS[weather].stars));
    root.style.setProperty("--sky-top", sky.top);
    root.style.setProperty("--sky-bottom", sky.bottom);
    root.style.setProperty("--sky-accent", sky.accent);
    meta?.setAttribute("content", sky.top);
    return sky.tone;
  }
  root.dataset.theme = choice;
  root.dataset.tone = TONES[choice];
  delete root.dataset.weather;
  for (const key of ["--sky-top", "--sky-bottom", "--sky-accent", "--stars"]) root.style.removeProperty(key);
  meta?.setAttribute("content", THEME_COLORS[choice]);
  return TONES[choice];
}

export function savePaletteChoice(choice: PaletteChoice): Tone {
  try {
    localStorage.setItem(PALETTE_STORAGE_KEY, choice);
  } catch {
    /* ignore */
  }
  return applyPalette(choice);
}

let ticking = false;

/** Keeps the moving sky moving. A small step every two minutes. */
export function startSky(): void {
  if (ticking) return;
  ticking = true;
  const tick = () => {
    if (readPaletteChoice() !== "auto") return;
    applyPalette("auto");
    refreshWeather(() => applyPalette("auto"));
  };
  tick();
  window.setInterval(tick, 120_000);
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "visible") tick();
  });
  try {
    window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", tick);
  } catch {
    /* old Safari */
  }
}
