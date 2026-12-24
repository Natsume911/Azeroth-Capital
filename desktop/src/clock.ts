// The computer's time zone, told to the engine: it keeps every date in UTC
// and writes the hours of its sentences where the player is.
import type { ClockStretch } from "./generated/engine";
import { call } from "./bridge";

const DAY = 86_400;

/** Seconds east of UTC at a moment (Unix seconds), as the system says. */
const systemOffset = (at: number) => -new Date(at * 1000).getTimezoneOffset() * 60;

/** The zone as stretches of one offset, from two months back (an auction of
 * last month) to eight ahead: where summer time changes, to the minute. */
export function clockStretches(now: number, offset: (at: number) => number = systemOffset): ClockStretch[] {
  const from = now - 60 * DAY;
  const out = [{ at: from, seconds: offset(from) }];
  for (let day = from; day < now + 240 * DAY; day += DAY) {
    const [before, after] = [offset(day), offset(day + DAY)];
    if (before === after) continue;
    let [lo, hi] = [day, day + DAY];
    while (hi - lo > 1) {
      const mid = Math.floor((lo + hi) / 2);
      if (offset(mid) === before) lo = mid;
      else hi = mid;
    }
    out.push({ at: hi, seconds: after });
  }
  return out;
}

/** Told at start, and again every hour: a journey, a change of zone. */
export function tellClock() {
  let last = "";
  const tell = () => {
    const stretches = clockStretches(Math.floor(Date.now() / 1000));
    const said = JSON.stringify(stretches.map((s) => s.seconds));
    if (said === last) return;
    // The word stands once it has arrived: a refused call is tried again.
    void call("app.set_clock", { stretches }).then(() => (last = said), () => undefined);
  };
  tell();
  setInterval(tell, 3_600_000);
}
