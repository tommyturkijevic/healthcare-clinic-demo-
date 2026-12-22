// Runtime config (public/runtime.json) so the same build works on the Vite dev server (localhost:5175)
// and in-cluster (clinic.localhost:8080). Pattern from the ThunderID 1.1.2 React SDK sample.
export type RuntimeConfig = { baseUrl: string; clientId: string; scopes: string[]; resource: string };

export async function loadConfig(): Promise<RuntimeConfig> {
  const r = await fetch("/runtime.json");
  if (!r.ok) throw new Error("runtime.json missing");
  return (await r.json()) as RuntimeConfig;
}
