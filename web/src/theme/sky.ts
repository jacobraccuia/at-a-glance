/**
 * The moving sky behind Taskr when Background is Auto.
 *
 * Each style is a loop of stops around the clock: minute of day, top color,
 * bottom color, whether the stop is light (dark text), and the accent.
 * Colors blend at an even pace between stops, so the sky is always moving a
 * little and never holds still and then jumps.
 *
 * The iPhone (ios/Taskr/Theme.swift) and Mac (macos/TaskrMac/MacColors.swift)
 * use the same stops. Change all three together.
 */

export type SkyStyle = "dark" | "light" | "daynight" | "system";
export type Tone = "dark" | "light";

type Stop = [minute: number, top: string, bottom: string, light: boolean, accent: string];

const DARK: Stop[] = [
  [0, "#10111f", "#1a1930", false, "#a8b6e2"],
  [180, "#16132a", "#221b36", false, "#bcaee0"],
  [360, "#1b1a2e", "#272438", false, "#d0b4cf"],
  [540, "#111a26", "#18243a", false, "#9fbcdc"],
  [720, "#111c24", "#182833", false, "#98c6c4"],
  [900, "#141a2a", "#1e2338", false, "#a8b6e2"],
  [1080, "#1e1626", "#291d32", false, "#d6aab8"],
  [1260, "#141428", "#1d1b33", false, "#b8b0e6"],
  [1440, "#10111f", "#1a1930", false, "#a8b6e2"],
];

const LIGHT: Stop[] = [
  [0, "#e4e3f0", "#f3f2f8", true, "#7c70bd"],
  [240, "#e8e1ee", "#f4f0f5", true, "#8f6fa8"],
  [420, "#efe4da", "#f7f2ed", true, "#a8775a"],
  [600, "#ece8dc", "#f7f6f0", true, "#5f8a80"],
  [780, "#e1e8f1", "#f3f6f9", true, "#6a83c4"],
  [960, "#e4e2ef", "#f4f3f8", true, "#7c70bd"],
  [1140, "#ecdfe0", "#f5eeee", true, "#a06f80"],
  [1320, "#e2e1ee", "#f3f2f8", true, "#7c70bd"],
  [1440, "#e4e3f0", "#f3f2f8", true, "#7c70bd"],
];

/** Dark at night, light by day, with a short switch at 6:15 AM and 6:45 PM. */
const DAY_NIGHT: Stop[] = [
  [0, "#10111f", "#1a1930", false, "#a8b6e2"],
  [120, "#111626", "#1a2034", false, "#a3bcd9"],
  [240, "#16132a", "#221b36", false, "#bcaee0"],
  [375, "#1d1a33", "#2a2440", false, "#c7b2dc"],
  [390, "#e9ded6", "#f4eee9", true, "#a8775a"],
  [540, "#efe4d4", "#f7f3ed", true, "#5f8a80"],
  [660, "#e1e8f2", "#f2f5f9", true, "#6a83c4"],
  [780, "#dfe5ef", "#f3f4f8", true, "#6a83c4"],
  [900, "#e4e2ef", "#f4f3f8", true, "#7c70bd"],
  [1020, "#e8dcdc", "#f3eded", true, "#a06f80"],
  [1125, "#e0d4d9", "#ebe2e7", true, "#966478"],
  [1140, "#26243e", "#1f1d35", false, "#c4b0ec"],
  [1320, "#15152a", "#1b1a2f", false, "#b2b0e4"],
  [1440, "#10111f", "#1a1930", false, "#a8b6e2"],
];

export const SKY_STYLES: { id: SkyStyle; label: string; hint: string }[] = [
  { id: "dark", label: "Always dark", hint: "Only the hue drifts" },
  { id: "light", label: "Always light", hint: "Soft pastels drift" },
  { id: "daynight", label: "Day and night", hint: "Light by day, dark at night" },
  { id: "system", label: "Match device", hint: "Dark when your device is" },
];

export interface SkyColors {
  top: string;
  bottom: string;
  accent: string;
  tone: Tone;
}

type RGB = [number, number, number];

function hex(h: string): RGB {
  return [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)];
}

function blend(a: string, b: string, t: number): string {
  const x = hex(a);
  const y = hex(b);
  const c = x.map((v, i) => Math.round(v + (y[i] - v) * t));
  return `#${c.map((v) => v.toString(16).padStart(2, "0")).join("")}`;
}

function prefersDark(): boolean {
  try {
    return window.matchMedia("(prefers-color-scheme: dark)").matches;
  } catch {
    return true;
  }
}

function stopsFor(style: SkyStyle): Stop[] {
  if (style === "light") return LIGHT;
  if (style === "daynight") return DAY_NIGHT;
  if (style === "system") return prefersDark() ? DARK : LIGHT;
  return DARK;
}

export function skyAt(style: SkyStyle, now = new Date()): SkyColors {
  const minute = now.getHours() * 60 + now.getMinutes() + now.getSeconds() / 60;
  const stops = stopsFor(style);
  let i = 0;
  while (i < stops.length - 2 && stops[i + 1][0] <= minute) i++;
  const a = stops[i];
  const b = stops[i + 1];
  const t = Math.min(1, Math.max(0, (minute - a[0]) / (b[0] - a[0])));
  const light = t < 0.5 ? a[3] : b[3];
  return {
    top: blend(a[1], b[1], t),
    bottom: blend(a[2], b[2], t),
    accent: blend(a[4], b[4], t),
    tone: light ? "light" : "dark",
  };
}
