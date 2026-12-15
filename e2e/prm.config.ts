import { fileURLToPath } from "node:url";
import { defineConfig } from "@playwright/test";
export default defineConfig({
  testDir: ".",
  timeout: 60000,
  testMatch: "prmWorkspace.spec.ts",
  fullyParallel: false,
  workers: 1,
  use: { baseURL: "http://127.0.0.1:5198", browserName: "chromium" },
  webServer: {
    cwd: fileURLToPath(new URL("..", import.meta.url)),
    command:
      "npx vite --config e2e/prm.vite.config.ts --host 127.0.0.1 --port 5198 --strictPort",
    url: "http://127.0.0.1:5198/e2e/prm/index.html",
    reuseExistingServer: false,
  },
});
