// What stands in place of a list without rows: `none`, "nothing to do", is
// said only when the answer is in and there were prices to work with.

import type { ComponentChildren } from "preact";
import { Hourglass } from "lucide-preact";
import { L } from "../i18n";
import type { Loaded } from "../store";
import { startFacts, useDashboard } from "../dashboard";
import { emptyList, pricesStep } from "../start";
import { refreshNow } from "../pages/DashboardParts";
import { EmptyLine, EmptyState } from "./ui";

/**
 * `children` are the words for a list that really has none. `prices`: the
 * list is worked out from this house's prices; `sheet`: it fills the page;
 * `failed`: what did not load, when it is not a list.
 */
export function NoRows(p: { of: Loaded<unknown>; prices?: boolean; sheet?: boolean; failed?: string; children: ComponentChildren }) {
  const dash = useDashboard();
  const prices = !p.prices ? "in" : !dash.data && !dash.loading ? "failed" : pricesStep(startFacts(dash.data));
  const say = (text: string, action?: { title: string; run: () => void }, why?: string | null) =>
    p.sheet ? (
      <EmptyState icon={Hourglass} title={text} message={why ?? undefined} action={action} prominent={false} />
    ) : (
      <div title={why ?? undefined}>
        <EmptyLine text={text} action={action} />
      </div>
    );
  switch (emptyList(p.of, prices)) {
    case "loading":
      return say(L("Un momento…", "One moment…"));
    case "failed":
      return say(
        p.failed ?? L("Questo elenco non si è caricato.", "This list did not load."),
        {
          title: L("Riprova", "Try again"),
          run: () => {
            p.of.reload();
            if (prices === "failed") dash.reload();
          },
        },
        p.of.error ?? dash.error,
      );
    case "prices":
      return say(L("Ancora nessun prezzo per questa casa d'aste.", "No prices for this auction house yet."), { title: L("Aggiorna", "Refresh"), run: refreshNow });
    default:
      return <>{p.children}</>;
  }
}
