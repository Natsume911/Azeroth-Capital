// POST /api/feedback — the website's feedback form, forwarded to the
// #feedback forum of the project's Discord server through a webhook
// (Cloudflare Pages Function; the webhook's address is the secret
// DISCORD_WEBHOOK_FEEDBACK). Stores nothing.
//
// It refuses: a body over 8 KB, a message shorter than 10 or longer than
// 2000 characters, a contact longer than 100, and a form sent less than 3
// seconds after its page loaded (the hidden field t, which the page's script
// fills; without JavaScript the field is empty and only the hidden honeypot
// field guards the form). A filled honeypot gets an "ok" and nothing is sent.
// It also refuses a form another site makes a visitor's browser send, and
// more than 5 messages in 10 minutes from one address (counted in memory
// only, by each of Cloudflare's machines: a brake, not a wall; the wall is a
// rate limiting rule on /api/feedback in Cloudflare).
// Mentions are broken and none is allowed, links show no preview, and the
// answer never repeats the webhook's address or Discord's reply.
//
// Advertising (the contact-form campaigns that offer SEO, ads, followers or
// "indexing") never reaches the public forum: spamScore() counts its signs
// and, from SPAM_SCORE up, the sender gets the usual "ok" while the message
// goes only to the optional private webhook DISCORD_WEBHOOK_SPAM (so a real
// report caught by mistake can still be read), or nowhere without it.

const MAX_BODY = 8 * 1024;
const MIN_MESSAGE = 10;
const MAX_MESSAGE = 2000;
const MAX_CONTACT = 100;
const MIN_ELAPSED_MS = 3000;
const MAX_ELAPSED_MS = 24 * 60 * 60 * 1000;
const LIMIT = 5; // messages from one address…
const LIMIT_MS = 10 * 60 * 1000; // …in this time
const LIMIT_KEPT = 2000; // addresses remembered at most
const TYPES = { bug: "Bug", idea: "Idea", question: "Question" };
const PLATFORMS = ["addon", "mac", "windows", "site"];
const SPAM_SCORE = 3;
const WEBHOOK = /^https:\/\/(?:canary\.|ptb\.)?(?:discord|discordapp)\.com\/api\/webhooks\/\d+\/[\w-]+$/;

const TEXTS = {
  en: {
    ok: "Thank you! Your message is in the feedback channel.",
    short: `Please write at least ${MIN_MESSAGE} characters.`,
    long: `Please keep your message under ${MAX_MESSAGE} characters.`,
    contact: `The contact can be at most ${MAX_CONTACT} characters.`,
    big: "This message is too large.",
    fast: "That was quick! Please wait a few seconds and send it again.",
    stale: "This page is old. Please reload it and send your message again.",
    off: "Feedback is not available right now. Please write in the Discord server.",
    failed: "Your message could not be delivered. Try again in a few minutes, or write in the Discord server.",
    bad: "This request could not be read.",
    back: "Back to the feedback page",
    title: "Feedback",
  },
  it: {
    ok: "Grazie! Il tuo messaggio è nel canale feedback.",
    short: `Scrivi almeno ${MIN_MESSAGE} caratteri.`,
    long: `Il messaggio può avere al massimo ${MAX_MESSAGE} caratteri.`,
    contact: `Il contatto può avere al massimo ${MAX_CONTACT} caratteri.`,
    big: "Questo messaggio è troppo grande.",
    fast: "Troppo veloce! Aspetta qualche secondo e invialo di nuovo.",
    stale: "Questa pagina è vecchia. Ricaricala e invia di nuovo il messaggio.",
    off: "Il feedback non è disponibile in questo momento. Scrivi nel server Discord.",
    failed: "Non è stato possibile inviare il messaggio. Riprova tra qualche minuto, oppure scrivi nel server Discord.",
    bad: "Questa richiesta non si può leggere.",
    back: "Torna alla pagina del feedback",
    title: "Feedback",
  },
};

const DISCORD_INVITE = "https://discord.gg/Mbw7CKqhy";

// Control characters (newlines and tabs kept where asked), zero-width and
// direction-changing characters, halves of a character.
const INVISIBLE = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\u061C\u200B-\u200F\u2028-\u202E\u2060-\u2069\uFEFF]|\p{Surrogate}/gu;

export function clean(text, multiline) {
  let s = String(text ?? "").replace(/\r\n?/g, "\n").replace(INVISIBLE, "");
  s = multiline ? s.replace(/\t/g, "  ").replace(/\n{3,}/g, "\n\n") : s.replace(/[\n\t]+/g, " ");
  return s.trim();
}

// Mentions (@everyone, @here, <@id>, <@&id>, <#id>) can never ping, and
// masked links cannot hide where they go.
export function neutralise(text) {
  return text
    .replace(/@(everyone|here)/gi, "@​$1")
    .replace(/<([@#][!&]?)(\d+)>/g, "<$1​$2>")
    .replace(/\]\(/g, "]​(");
}

// Sites a player may link in a real report: screenshots, the game, the
// addon's pages and the usual WoW sites.
const TRUSTED_HOSTS = [
  "azerothcapital.com", "curseforge.com", "forgecdn.net", "github.com", "githubusercontent.com",
  "discord.gg", "discord.com", "discordapp.com", "discordapp.net", "blizzard.com", "battle.net",
  "wowhead.com", "imgur.com", "gyazo.com", "prnt.sc", "prntscr.com", "youtube.com", "youtu.be",
  "twitch.tv", "reddit.com", "redd.it", "wago.io", "umbralmarket.com", "forevertavern.net", "google.com",
  "streamable.com", "medal.tv",
];
// Endings that make a bare word.word a web address (a file such as Core.lua
// or a call such as C_Spell.GetSpellName is not one).
const TLDS = new Set(("com net org info biz io co live business online site top xyz store shop agency pro ai app " +
  "me us uk ca au in de fr es it nl eu ru cn click link space website tech digital marketing media services " +
  "solutions world today email club life news blog page cloud design studio tools work host zone fun icu vip").split(" "));
const ADDRESS = /\b(https?:\/\/)?((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,24}))\b/gi;
const EMAIL = /[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}/i;
const OWN_SITE = /azerothcapital\.com/i;
// What advertising says and a report about a gold-making addon does not.
const PITCH = [
  /\bseo\b/, /search engine/, /search (?:index|results)/, /\bindex(?:ed|ing)? (?:your|in google)/, /google (?:ads|index|ranking|search)/,
  /first page of google/, /rank (?:higher|on google)/, /backlinks?/, /guest post/, /domain authority/, /(?:website|organic) traffic/,
  /(?:online|digital|internet) marketing/, /marketing (?:agency|services|manager)/, /social media/, /instagram/, /tiktok/,
  /(?:facebook|meta|social) ads/, /followers/, /influencer/, /web(?:site)? (?:design|development)/, /app development/,
  /\bwordpress\b/, /(?:a|free|your) quote\b/, /free trial/, /no (?:credit )?card/, /unsubscribe/, /opt[ -]out/,
  /reach(?:ed)? out/, /our (?:team|agency|services|company)/, /businesses/, /lead generation/, /\bcrypto|bitcoin/,
  /\bcasino\b/, /virtual assistant/, /\bai search\b/, /indicizzazione|posizionamento|preventivo|consulenza|agenzia/,
];

function trustedHost(host) {
  const h = host.toLowerCase().replace(/^www\./, "");
  return TRUSTED_HOSTS.some((d) => h === d || h.endsWith("." + d));
}

// How much a message looks like advertising: 2 for a link to a site a
// player would not send, 1 for an e-mail address in the text, 1 for naming
// this site's address (campaigns greet the domain), 1 for each sales phrase.
export function spamScore(message, contact = "") {
  const text = `${message}\n${contact}`;
  const lower = text.toLowerCase();
  let score = 0;
  for (const m of text.matchAll(ADDRESS)) {
    const [, scheme, host, tld] = m;
    const before = text[m.index - 1] || "";
    if (before === "@" || before === "/") continue; // part of an e-mail or a path
    if (!scheme && !TLDS.has(tld.toLowerCase())) continue;
    if (OWN_SITE.test(host) || trustedHost(host)) continue;
    score += 2;
    break;
  }
  if (EMAIL.test(message)) score += 1;
  if (OWN_SITE.test(text)) score += 1;
  for (const p of PITCH) if (p.test(lower)) score += 1;
  return score;
}

function short(text, max) {
  return text.length <= max ? text : cut(text, max - 1).trimEnd() + "…";
}

// The first `max` units, never half a character (an emoji is two units, and
// Discord refuses a text that ends between them).
function cut(text, max) {
  return text.slice(0, max).replace(/[\uD800-\uDBFF]$/, "");
}

function tag(value, max) {
  return String(value ?? "").replace(/[^A-Za-z0-9 ._()+-]/g, "").slice(0, max).trim();
}

// The message as the forum post: its title and its text.
export function discordPayload(form) {
  const type = Object.hasOwn(TYPES, form.type) ? form.type : "question";
  const label = TYPES[type];
  const head = [`**${label}**`, form.platform, form.version && `v${form.version.replace(/^v/i, "")}`, form.client && `client ${form.client}`]
    .filter(Boolean)
    .join(" · ");
  const contact = form.contact ? `\nContact: ${neutralise(form.contact)}` : "";
  const top = `${head}${contact}\n\n`;
  const body = short(neutralise(form.message), 2000 - top.length);
  const first = cut(neutralise(form.message.replace(/\s+/g, " ")), 80);
  return {
    content: top + body,
    thread_name: short(`[${label}] ${first}`, 100),
    allowed_mentions: { parse: [] },
    flags: 4, // no link previews
  };
}

function language(request, fields) {
  if (fields && (fields.lang === "it" || fields.lang === "en")) return fields.lang;
  return /^\s*it\b/i.test(request.headers.get("Accept-Language") || "") ? "it" : "en";
}

function wantsJson(request) {
  return /application\/json/i.test(request.headers.get("Accept") || "") || /application\/json/i.test(request.headers.get("Content-Type") || "");
}

function escapeHtml(s) {
  return s.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

// Pages adds the site's _headers to its files only, never to a function's
// answers: they carry their own. The answer page needs its style, no more.
const HEADERS = {
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
  "Referrer-Policy": "strict-origin-when-cross-origin",
  "Strict-Transport-Security": "max-age=31536000; includeSubDomains",
  "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
};

function answer(request, lang, status, key) {
  const t = TEXTS[lang];
  const ok = status === 200;
  if (wantsJson(request)) {
    return new Response(JSON.stringify(ok ? { ok: true } : { ok: false, error: t[key] }), {
      status,
      headers: { ...HEADERS, "Content-Type": "application/json; charset=utf-8" },
    });
  }
  const back = lang === "it" ? "/it/feedback/" : "/feedback/";
  const page = `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex"><title>${t.title} · Azeroth Capital</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0F0E0C;color:#EDE8DC;font:17px/1.6 -apple-system,"Segoe UI",Roboto,Arial,sans-serif}main{max-width:560px;padding:32px}a{color:#D9B866}p{margin:0 0 16px}</style></head>
<body><main><p>${escapeHtml(t[key])}</p><p><a href="${back}">${escapeHtml(t.back)}</a> · <a href="${DISCORD_INVITE}">Discord</a></p></main></body></html>`;
  return new Response(page, { status, headers: { ...HEADERS, "Content-Type": "text/html; charset=utf-8" } });
}

// Whether the form was sent from this site's own page, as far as the browser
// says (Sec-Fetch-Site, else Origin). A client that says nothing is let
// through: it is no visitor's browser that another site makes write.
export function ownPage(request) {
  const site = request.headers.get("Sec-Fetch-Site");
  if (site) return site === "same-origin" || site === "none";
  const origin = request.headers.get("Origin");
  return !origin || origin === new URL(request.url).origin;
}

// Whether an address (Cloudflare's CF-Connecting-IP; an IPv6 one by its /64,
// what one customer holds) may send one more message now.
const sent = new Map(); // address → when its last messages were sent
function allowed(ip, now) {
  if (!ip) return true;
  const key = ip.includes(":") ? prefix64(ip) : ip;
  const times = (sent.get(key) || []).filter((t) => now - t < LIMIT_MS);
  if (times.length >= LIMIT) return false;
  sent.delete(key); // the newest last: the ones dropped are the oldest
  sent.set(key, [...times, now]);
  while (sent.size > LIMIT_KEPT) sent.delete(sent.keys().next().value);
  return true;
}

export function prefix64(ip) {
  const [head, tail] = ip.toLowerCase().split("::");
  const a = head ? head.split(":") : [];
  const b = tail ? tail.split(":") : [];
  const zeros = tail === undefined ? 0 : Math.max(0, 8 - a.length - b.length);
  return [...a, ...Array(zeros).fill("0"), ...b].slice(0, 4).map((h) => h.replace(/^0+(?=.)/, "")).join(":");
}

// The body's text, read no further than `max` bytes; null when longer.
export async function readBody(request, max = MAX_BODY) {
  if (!request.body) return "";
  const reader = request.body.getReader();
  const decoder = new TextDecoder();
  let size = 0;
  let text = "";
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return text + decoder.decode();
    size += value.byteLength;
    if (size > max) {
      await reader.cancel();
      return null;
    }
    text += decoder.decode(value, { stream: true });
  }
}

async function readFields(request) {
  const raw = await readBody(request);
  if (raw === null) return { tooBig: true };
  if (/application\/json/i.test(request.headers.get("Content-Type") || "")) {
    const data = JSON.parse(raw);
    if (!data || typeof data !== "object" || Array.isArray(data)) throw new Error("not an object");
    return { fields: Object.fromEntries(Object.entries(data).map(([k, v]) => [k, typeof v === "string" || typeof v === "number" ? String(v) : ""])) };
  }
  return { fields: Object.fromEntries(new URLSearchParams(raw)) };
}

export async function handle(request, env, now = Date.now()) {
  if (!ownPage(request)) return answer(request, language(request), 403, "bad");
  const declared = Number(request.headers.get("Content-Length") || "0");
  if (declared > MAX_BODY) return answer(request, language(request), 413, "big");
  let read;
  try {
    read = await readFields(request);
  } catch {
    return answer(request, language(request), 400, "bad");
  }
  if (read.tooBig) return answer(request, language(request), 413, "big");
  const f = read.fields;
  const lang = language(request, f);

  // A filled honeypot: say yes, send nothing.
  if ((f.website || "").trim() !== "") return answer(request, lang, 200, "ok");

  const message = clean(f.message, true);
  if (message.length < MIN_MESSAGE) return answer(request, lang, 400, "short");
  if (message.length > MAX_MESSAGE) return answer(request, lang, 400, "long");
  const contact = clean(f.contact, false);
  if (contact.length > MAX_CONTACT) return answer(request, lang, 400, "contact");

  if ((f.t || "").trim() !== "") {
    const loaded = Number(f.t);
    const elapsed = now - loaded;
    if (!Number.isFinite(loaded) || elapsed > MAX_ELAPSED_MS || elapsed < -60000) return answer(request, lang, 400, "stale");
    if (elapsed < MIN_ELAPSED_MS) return answer(request, lang, 429, "fast");
  }

  const hook = (env && env.DISCORD_WEBHOOK_FEEDBACK) || "";
  if (!WEBHOOK.test(hook)) return answer(request, lang, 503, "off");
  if (!allowed(request.headers.get("CF-Connecting-IP"), now)) return answer(request, lang, 429, "failed");

  // Advertising: the usual "ok", and at most a copy in the private channel.
  const score = spamScore(message, contact);
  if (score >= SPAM_SCORE) {
    const quarantine = (env && env.DISCORD_WEBHOOK_SPAM) || "";
    if (WEBHOOK.test(quarantine)) {
      const top = `**Held back as advertising** (score ${score})\n`;
      const body = discordPayload({ type: (f.type || "").toLowerCase(), message, contact, platform: "site" }).content;
      try {
        await fetch(quarantine, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ content: short(top + body, 2000), allowed_mentions: { parse: [] }, flags: 4 }),
        });
      } catch {
        // Nothing to tell the sender: the copy is only for the owner.
      }
    }
    return answer(request, lang, 200, "ok");
  }

  const platform = PLATFORMS.includes((f.p || "").toLowerCase()) ? f.p.toLowerCase() : "site";
  const payload = discordPayload({
    type: (f.type || "").toLowerCase(),
    message,
    contact,
    version: tag(f.v, 40),
    client: tag(f.c, 40),
    platform,
  });
  try {
    const res = await fetch(hook + "?wait=true", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    });
    if (!res.ok) return answer(request, lang, 502, "failed");
  } catch {
    return answer(request, lang, 502, "failed");
  }
  return answer(request, lang, 200, "ok");
}

export function onRequestPost(context) {
  return handle(context.request, context.env);
}

// Any other method.
export function onRequest(context) {
  if (context.request.method === "POST") return handle(context.request, context.env);
  return new Response("Method Not Allowed", { status: 405, headers: { ...HEADERS, Allow: "POST" } });
}
