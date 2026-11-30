import { AppController } from "./views/app.ts";

// Synthetic UI preview only. Published pages always enter through cloud-entry.ts.
window.__SILL_PREVIEW__ = true;
const app = new AppController();
app.init();

export { app };
