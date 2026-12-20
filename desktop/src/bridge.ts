// The window's one way to the engine: a call by name with JSON arguments.
// In the app (Tauri) it goes through the `api` command; in a browser
// (development, tests) to the local server's POST /api.

/** A call's failure: its kind, what happened in plain words, and the technical text behind it (the dialog's Details), when there is one. */
export class ApiError extends Error {
  kind: string;
  detail: string | null;
  constructor(kind: string, message: string, detail: string | null = null) {
    super(message);
    this.kind = kind;
    this.detail = detail;
  }
}

type TauriInvoke = (cmd: string, args?: Record<string, unknown>) => Promise<unknown>;
declare global {
  interface Window {
    __TAURI__?: { core: { invoke: TauriInvoke } };
  }
}

function toError(e: unknown): ApiError {
  if (e instanceof ApiError) return e;
  if (e && typeof e === "object" && "message" in e) {
    const o = e as { kind?: string; message?: string; detail?: string | null };
    return new ApiError(o.kind ?? "invalid", String(o.message ?? ""), o.detail ?? null);
  }
  return new ApiError("invalid", String(e));
}

export const inApp = () => typeof window !== "undefined" && !!window.__TAURI__;

export async function call<T>(method: string, args: Record<string, unknown> = {}): Promise<T> {
  if (window.__TAURI__) {
    try {
      return (await window.__TAURI__.core.invoke("api", { method, args })) as T;
    } catch (e) {
      throw toError(e);
    }
  }
  const r = await fetch("/api", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ method, args }) });
  const j = (await r.json()) as { ok?: T; error?: { kind: string; message: string; detail?: string | null } };
  if (j.error) throw new ApiError(j.error.kind, j.error.message, j.error.detail ?? null);
  return j.ok as T;
}
