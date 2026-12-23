/* The page where a player without the app pastes the card the addon shows
   (/ac share): it says in plain words what is in it, sends it on a click and
   deletes it on request. The secret in the pasted text goes in a header, and
   is never part of what is sent as the card. The page's words are in the
   form's data-words; the site's own answer says whether cards are taken. */
(function (root) {
  "use strict";
  const ADDRESS = "/api/share";

  // The pasted text: the install, its secret and what would be sent; null
  // when it is not the addon's text, whole.
  function read(text) {
    let v;
    try {
      v = JSON.parse(String(text).trim());
    } catch {
      return null;
    }
    if (!v || typeof v !== "object" || !/^[A-Za-z0-9]{22}$/.test(v.id) || !/^[A-Za-z0-9]{43}$/.test(v.key)) return null;
    if (!Array.isArray(v.cards) || v.cards.length === 0 || !v.cards.every((c) => c && typeof c === "object" && typeof c.week === "string")) return null;
    return { id: v.id, key: v.key, cards: v.cards, body: JSON.stringify({ v: v.v, id: v.id, cards: v.cards }, null, 1) };
  }

  const list = (v) => (Array.isArray(v) ? v : []);
  const sum = (rows, ...fields) => list(rows).reduce((a, r) => a + fields.reduce((b, f) => b + (Number(r && r[f]) || 0), 0), 0);
  const fill = (text, values) => text.replace(/\{(\w+)\}/g, (_, k) => String(values[k]));

  // A card in plain words: its title and one line for each thing in it.
  function describe(card, w) {
    const [year, week] = [card.week.slice(0, 4), Number(card.week.slice(6))];
    const about = [w.regions[card.region] || w.unknown, w.houses[card.house] || w.unknown];
    if (typeof card.level === "number") about.push(fill(w.level, { a: Math.max(1, card.level), b: card.level + 4 }));
    about.push(fill(w.version, { v: card.version }));
    const lines = [];
    const say = (n, text, values) => n > 0 && lines.push(fill(text, { n, ...values }));
    say(list(card.farm).length, w.farm, { m: sum(card.farm, "minutes") });
    say(Math.max(sum(card.advice, "n"), sum(card.advice, "timed")), w.advice);
    say(sum(card.lots, "sold", "expired", "cancelled"), w.lots, { s: sum(card.lots, "sold"), e: sum(card.lots, "expired"), c: sum(card.lots, "cancelled") });
    say(sum(card.goals, "reached", "missed"), w.goals, { r: sum(card.goals, "reached") });
    say(sum(card.disenchants, "n"), w.disenchants);
    say(sum(card.crates, "n"), w.crates);
    return { title: fill(w.week, { week, year }), about: about.join(" · "), lines };
  }

  // The words for the site's answer: its reason, or the plain failure.
  function reason(answer, w) {
    const why = answer && typeof answer.error === "string" ? answer.error : "";
    return (Object.hasOwn(w.errors, why) && w.errors[why]) || w.errors.other;
  }

  root.AzerothShare = { read, describe, reason };
  const doc = root.document;
  const form = doc && doc.getElementById("share-form");
  if (!form) return;

  const w = JSON.parse(form.dataset.words);
  const $ = (id) => doc.getElementById(id);
  const [box, status, state, about, send, forget, exact] = ["share-text", "share-status", "share-state", "share-about", "share-send", "share-delete", "share-exact"].map($);
  let open = false;
  let pasted = null;

  function say(where, text, kind) {
    where.className = "fb-status" + (kind ? " " + kind : "");
    where.textContent = text;
  }

  function element(tag, text) {
    const e = doc.createElement(tag);
    e.textContent = text;
    return e;
  }

  function show() {
    pasted = read(box.value);
    about.hidden = !pasted;
    send.disabled = !(pasted && open);
    forget.disabled = !pasted;
    about.querySelector("[data-cards]").replaceChildren();
    exact.textContent = pasted ? pasted.body : "";
    say(status, !pasted && box.value.trim() !== "" ? w.errors.read : "", "err");
    if (!pasted) return;
    for (const card of pasted.cards) {
      const d = describe(card, w);
      const section = doc.createElement("section");
      const items = doc.createElement("ul");
      for (const line of d.lines) items.append(element("li", line));
      section.append(element("h3", d.title), element("p", d.about), items);
      about.querySelector("[data-cards]").append(section);
    }
  }

  async function ask(button, label, init, done) {
    const words = button.textContent;
    button.disabled = true;
    button.textContent = label;
    try {
      const res = await fetch(ADDRESS, init);
      const answer = await res.json().catch(() => null);
      if (res.ok && answer && answer.ok) say(status, done(answer), "ok");
      else say(status, reason(answer, w), "err");
    } catch {
      say(status, w.errors.other, "err");
    }
    button.textContent = words;
    button.disabled = !pasted || (button === send && !open);
  }

  box.addEventListener("input", show);
  form.addEventListener("submit", (e) => {
    e.preventDefault();
    if (!pasted || !open) return;
    ask(send, w.sending, { method: "POST", headers: { "Content-Type": "application/json", "X-Share-Key": pasted.key }, body: pasted.body }, () => w.sent);
  });
  forget.addEventListener("click", () => {
    if (!pasted) return;
    ask(forget, w.deleting, { method: "DELETE", headers: { "X-Share-Id": pasted.id, "X-Share-Key": pasted.key } }, (a) => (a.deleted > 0 ? w.deleted : w.nothing));
  });

  fetch(ADDRESS)
    .then((r) => (r.ok ? r.json() : null))
    .catch(() => null)
    .then((a) => {
      open = Boolean(a && a.open === true && a.v === 1);
      if (!open) say(state, w.closed, "err");
      show();
    });
})(globalThis);
