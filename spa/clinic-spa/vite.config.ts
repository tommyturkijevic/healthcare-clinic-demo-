import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Port 5175: 5173/5174 belong to the alvkulla demo's edge container on this machine.
export default defineConfig({
  plugins: [react()],
  server: { port: 5175, strictPort: true },
  preview: { port: 5175, strictPort: true },
});
