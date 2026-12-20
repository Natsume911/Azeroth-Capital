// The illustrations of empty pages: thin line art, drawn by
// scripts/gen-illustrations.py (the Mac app draws the same paths). They take
// the text colour of where they sit: gold on obsidian, the darker gold on
// paper (theme.css, `.illo`).

import anvil from "./anvil.svg?raw";
import atlas from "./atlas.svg?raw";
import flask from "./flask.svg?raw";
import ledger from "./ledger.svg?raw";
import lens from "./lens.svg?raw";
import moon from "./moon.svg?raw";
import satchel from "./satchel.svg?raw";
import scale from "./scale.svg?raw";
import shield from "./shield.svg?raw";

export const ILLUSTRATIONS = { scale, flask, anvil, satchel, atlas, ledger, moon, shield, lens };

export type Art = keyof typeof ILLUSTRATIONS;
