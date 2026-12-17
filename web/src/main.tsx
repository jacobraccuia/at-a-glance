import React from "react";
import ReactDOM from "react-dom/client";
import { BrowserRouter } from "react-router-dom";
import App from "./App";
import { applyPalette, readPaletteChoice, startSky } from "./theme/palette";
import "./styles.css";
import "./reso.css";

applyPalette(readPaletteChoice());
startSky();

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    <BrowserRouter>
      <App />
    </BrowserRouter>
  </React.StrictMode>
);
