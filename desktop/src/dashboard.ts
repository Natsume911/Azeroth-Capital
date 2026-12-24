// The dashboard's answer, asked once by the window (App.tsx) and read by the
// sidebar and by every page that needs it: a page opened later finds it
// there, so it never says that something is missing while it loads.

import { createContext } from "preact";
import { useContext, useEffect } from "preact/hooks";
import type { Dashboard } from "./generated/engine";
import { store, type Loaded } from "./store";
import { stage, type Stage, type StartFacts } from "./start";

export const DashboardData = createContext<Loaded<Dashboard>>({ data: undefined, error: null, loading: true, reload: () => undefined });

/** The dashboard as last answered (undefined: not in yet), its reload. */
export function useDashboard(): Loaded<Dashboard> {
  return useContext(DashboardData);
}

/** What the rules of start.ts read, as it stands now. */
export function startFacts(data: Dashboard | undefined): StartFacts {
  const app = store.app;
  return {
    demo: !!app?.demo,
    busy: !!app?.busy,
    data,
    folder: !!app?.wow_folder,
    folderAway: !!app?.folder_away,
    addon: app?.addon_status ?? "unknown",
    autoSync: app?.auto_sync ?? true,
  };
}

const STAGE_KEY = "stage";

/**
 * What Today and the Overview open with (`stage`). While the first answer
 * is on its way, what the last launch ended with: the page does not change
 * under the player's eyes a moment later.
 */
export function useStage(): { stage: Stage; data: Dashboard | undefined } {
  const { data } = useDashboard();
  const facts = startFacts(data);
  const now = stage(facts);
  useEffect(() => {
    if (now !== "loading" && !facts.demo) localStorage.setItem(STAGE_KEY, now);
  }, [now, facts.demo]);
  return { stage: now === "loading" && localStorage.getItem(STAGE_KEY) === "connect" ? "connect" : now, data };
}
