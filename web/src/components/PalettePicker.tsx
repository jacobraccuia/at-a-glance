import { useEffect, useState } from "react";
import {
  PALETTES,
  applyPalette,
  readPaletteChoice,
  readSkyStyle,
  savePaletteChoice,
  saveSkyStyle,
  type PaletteChoice,
} from "../theme/palette";
import { SKY_STYLES, type SkyStyle } from "../theme/sky";

export function PalettePicker() {
  const [choice, setChoice] = useState<PaletteChoice>(() => readPaletteChoice());
  const [style, setStyle] = useState<SkyStyle>(() => readSkyStyle());

  useEffect(() => {
    applyPalette(choice);
  }, [choice]);

  function pick(next: PaletteChoice) {
    setChoice(next);
    savePaletteChoice(next);
  }

  function pickStyle(next: SkyStyle) {
    setStyle(next);
    saveSkyStyle(next);
  }

  return (
    <section className="palette-picker" aria-label="Background">
      <div className="palette-picker-head">
        <h2 className="settings-subhead">Background</h2>
        <span className="muted small">{choice === "auto" ? "Moving sky" : "Stays put"}</span>
      </div>
      <div className="palette-row">
        <button
          type="button"
          className={`palette-swatch auto${choice === "auto" ? " selected" : ""}`}
          onClick={() => pick("auto")}
          aria-pressed={choice === "auto"}
        >
          <span className={`palette-swatch-sky auto-sky auto-sky-${style}`} aria-hidden />
          <span>Auto</span>
          <span className="muted small">Moves all day</span>
        </button>
        {PALETTES.map((p) => (
          <button
            key={p.id}
            type="button"
            className={`palette-swatch${choice === p.id ? " selected" : ""}`}
            onClick={() => pick(p.id)}
            aria-pressed={choice === p.id}
          >
            <span className={`palette-swatch-sky sky-${p.id}`} aria-hidden />
            <span>{p.label}</span>
            <span className="muted small">{p.hint}</span>
          </button>
        ))}
      </div>
      {choice === "auto" && (
        <div className="sky-styles" role="group" aria-label="How the sky moves">
          {SKY_STYLES.map((s) => (
            <button
              key={s.id}
              type="button"
              className={`view-chip${style === s.id ? " active" : ""}`}
              onClick={() => pickStyle(s.id)}
              aria-pressed={style === s.id}
              title={s.hint}
            >
              {s.label}
            </button>
          ))}
        </div>
      )}
    </section>
  );
}
