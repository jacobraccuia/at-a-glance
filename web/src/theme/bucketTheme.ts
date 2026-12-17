const SPOT_KEY = "taskr.bucket";
const HIDE_WORK_KEY = "taskr.hideWork";
const HIDE_FINISHED_KEY = "taskr.hideFinished";
const WIN_MINUTES_KEY = "taskr.winMinutes";

export function isWorkBucket(name: string): boolean {
  return name.trim().toLowerCase() === "work";
}

export function readHideWork(): boolean {
  try {
    return localStorage.getItem(HIDE_WORK_KEY) === "1";
  } catch {
    return false;
  }
}

export function saveHideWork(hide: boolean): void {
  try {
    localStorage.setItem(HIDE_WORK_KEY, hide ? "1" : "0");
  } catch {
    /* private mode */
  }
}

export function readHideFinished(): boolean {
  try {
    return localStorage.getItem(HIDE_FINISHED_KEY) === "1";
  } catch {
    return false;
  }
}

export function saveHideFinished(hide: boolean): void {
  try {
    localStorage.setItem(HIDE_FINISHED_KEY, hide ? "1" : "0");
  } catch {
    /* private mode */
  }
}

export function readWinMinutes(): number {
  try {
    const raw = Number(localStorage.getItem(WIN_MINUTES_KEY));
    if (raw === 15 || raw === 30 || raw === 45) return raw;
  } catch {
    /* private mode */
  }
  return 30;
}

export function saveWinMinutes(minutes: number): void {
  try {
    localStorage.setItem(WIN_MINUTES_KEY, String(minutes));
  } catch {
    /* private mode */
  }
}

export function readBucketSpot(): string {
  try {
    return localStorage.getItem(SPOT_KEY) ?? "";
  } catch {
    return "";
  }
}

export function saveBucketSpot(id: string): void {
  try {
    if (!id) localStorage.removeItem(SPOT_KEY);
    else localStorage.setItem(SPOT_KEY, id);
  } catch {
    /* private mode */
  }
}

type RGB = [number, number, number];

function parseHex(hex: string): RGB | null {
  const raw = hex.trim().replace("#", "");
  if (!/^[0-9a-fA-F]{6}$/.test(raw)) return null;
  return [parseInt(raw.slice(0, 2), 16), parseInt(raw.slice(2, 4), 16), parseInt(raw.slice(4, 6), 16)];
}

const TINT_KEYS = ["--bucket", "--bucket-glow"] as const;

/**
 * A bucket's color tints the accent and adds a soft glow to the top of the
 * sky. The sky itself stays, so text stays readable on every background.
 * All clears it.
 */
export function applyBucketTint(hex: string | null | undefined): void {
  const root = document.documentElement;
  const rgb = hex ? parseHex(hex) : null;
  if (!rgb) {
    for (const key of TINT_KEYS) root.style.removeProperty(key);
    delete root.dataset.bucket;
    return;
  }
  root.style.setProperty("--bucket", `rgb(${rgb[0]}, ${rgb[1]}, ${rgb[2]})`);
  root.style.setProperty("--bucket-glow", `rgba(${rgb[0]}, ${rgb[1]}, ${rgb[2]}, 0.22)`);
  root.dataset.bucket = "on";
}
