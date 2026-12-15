import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
import tailwindcss from "@tailwindcss/vite";
import { fileURLToPath } from "node:url";
const fixture = fileURLToPath(new URL("./prm/fixture.ts", import.meta.url));
export default defineConfig({
  // Dedicated local harness; no runtime config, credentials, auth or backend.
  envDir: fileURLToPath(new URL("./prm", import.meta.url)),
  publicDir: false,
  resolve: {
    alias: { "@": fileURLToPath(new URL("../src", import.meta.url)) },
  },
  plugins: [
    {
      name: "prm-synthetic-only",
      enforce: "pre",
      resolveId(source, importer) {
        if (
          source === "../providers/supabase/supabase" &&
          importer?.includes("/prm/")
        )
          return fixture;
      },
    },
    react(),
    tailwindcss(),
  ],
});
