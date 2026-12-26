/* Azeroth Capital — the price pages' script: the house picker (remembered),
   the item search, the hub's lists and best flip for the chosen house, an
   item page's numbers and chart for it, and a profession page's recipes;
   on every page with prices, when they were collected in the visitor's own
   time and whether the hourly collection is late. Plain JavaScript, no requests to other sites;
   every page works without it (the default house is in the HTML). The
   settings every page shares (AC_MARKET: the houses, the texts) are put
   above this line by build.py (market_shared). */
(function () {
  "use strict";
  var cfgEl = document.getElementById("ac-market");
  if (!cfgEl) return;
  var cfg = Object.assign({}, AC_MARKET, JSON.parse(cfgEl.textContent));
  cfg.months = cfg.months[cfg.lang];
  cfg.fresh = cfg.fresh[cfg.lang];
  var root = cfg.root || "/";
  var STORE = "ac-house";
  var houses = {};
  cfg.houses.forEach(function (h) { houses[h[0]] = { key: h[0], region: h[1], ruleset: h[2], faction: h[3] }; });

  function esc(s) {
    return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; });
  }
  // An item's icon from Blizzard's image service (its file name only, as
  // build.py's icon_img()), or nothing.
  function ic(name) {
    if (!name || !/^[a-z0-9_-]{1,96}$/.test(name) || !cfg.icons) return "";
    return '<img class="ic" src="' + cfg.icons + name + '.jpg" width="18" height="18" alt="" loading="lazy" decoding="async" referrerpolicy="no-referrer">';
  }
  // Copper as the game writes it; the same as build.py's money().
  function money(c) {
    c = Math.round(c);
    var g = Math.floor(c / 10000), s = Math.floor((c % 10000) / 100), k = c % 100;
    if (g >= 100) return '<span class="mg">' + g.toLocaleString("en-US") + "g</span>";
    if (g) return '<span class="mg">' + g + "g</span>" + (s ? ' <span class="ms">' + s + "s</span>" : "");
    if (s) return '<span class="ms">' + s + "s</span>" + (k ? ' <span class="mc">' + k + "c</span>" : "");
    return '<span class="mc">' + k + "c</span>";
  }
  function pct(v) { return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v).toFixed(1) + "%"; }
  function label(key) {
    var h = houses[key], n = cfg.names;
    return (n.regions[h.region] || h.region.toUpperCase()) + " " + (n.rulesets[h.ruleset] || h.ruleset) + " " + n.factions[h.faction];
  }
  function cut(key) { return houses[key].faction === "blackwater" ? 0.15 : 0.05; }
  var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  // Day `d` of the history as "14 Dec 2026"; the same as build.py's short_day().
  function shortDay(d0, d) {
    var t = new Date(Date.parse(d0 + "T00:00:00Z") + d * 864e5);
    return t.getUTCDate() + " " + MONTHS[t.getUTCMonth()] + " " + t.getUTCFullYear();
  }
  // +66s · +29.7%: a gain a unit and its return; the same as build.py's roi_html().
  function roi(gain, base) {
    return '<b class="up">+' + money(gain) + '</b> <span class="vs">·</span> <b class="up">' + pct(gain / base * 100) + "</b>";
  }

  // ------------------------------------------------------------ the house
  function chosen() {
    var k = null;
    try { k = localStorage.getItem(STORE); } catch (e) {}
    // Nothing chosen yet: a guide's page shows its own house.
    return k && houses[k] ? k : (cfg.here && houses[cfg.here] ? cfg.here : cfg.def);
  }
  var listeners = [], pickers = [];
  function setHouse(key) {
    try { localStorage.setItem(STORE, key); } catch (e) {}
    listeners.forEach(function (f) { f(key); });
  }
  function initPicker(box) {
    var sel = { region: box.querySelector('[name="region"]'), ruleset: box.querySelector('[name="ruleset"]'), faction: box.querySelector('[name="faction"]') };
    function options(field, values, current) {
      sel[field].innerHTML = values.map(function (v) {
        var name = field === "region" ? cfg.names.regions[v] || v.toUpperCase() : field === "ruleset" ? cfg.names.rulesets[v] || v : cfg.names.factions[v];
        return '<option value="' + esc(v) + '"' + (v === current ? " selected" : "") + ">" + esc(name) + "</option>";
      }).join("");
    }
    function uniq(list) { return list.filter(function (v, i) { return list.indexOf(v) === i; }); }
    function fill(key) {
      var h = houses[key], all = cfg.houses.map(function (x) { return houses[x[0]]; });
      options("region", uniq(all.map(function (x) { return x.region; })), h.region);
      options("ruleset", uniq(all.filter(function (x) { return x.region === h.region; }).map(function (x) { return x.ruleset; })), h.ruleset);
      options("faction", uniq(all.filter(function (x) { return x.region === h.region && x.ruleset === h.ruleset; }).map(function (x) { return x.faction; })), h.faction);
    }
    function pick() {
      var r = sel.region.value, rs = sel.ruleset.value, f = sel.faction.value, best = null;
      cfg.houses.forEach(function (x) {
        var h = houses[x[0]];
        if (h.region !== r) return;
        var score = (h.ruleset === rs ? 2 : 0) + (h.faction === f ? 1 : 0);
        if (!best || score > best[0]) best = [score, h.key];
      });
      if (best) { fill(best[1]); setHouse(best[1]); }
    }
    ["region", "ruleset", "faction"].forEach(function (f) { sel[f].addEventListener("change", pick); });
    fill(chosen());
    listeners.push(fill);
    pickers.push(fill);
    box.hidden = false;
  }

  // A file of the site, asked for once; one that did not come is asked for
  // again the next time.
  var files = {};
  function file(path) {
    if (!files[path]) {
      files[path] = fetch(root + path).then(function (r) { if (!r.ok) throw new Error(path + ": " + r.status); return r.json(); });
      files[path].catch(function () { files[path] = null; });
    }
    return files[path];
  }

  // ------------------------------------------------------------ search
  var index = null;
  function loadIndex() {
    if (index) return Promise.resolve(index);
    return file("prices/search.json").then(function (d) {
      index = index || d.map(function (x) { return { id: x[0], name: x[1], slug: x[2], q: x[3], it: x[4] || "", ic: x[5] || "", key: (x[1] + " " + (x[4] || "")).toLowerCase() }; });
      return index;
    });
  }
  function initSearch(box) {
    var input = box.querySelector("input"), list = box.querySelector("ul"), active = -1, hits = [], asked = 0;
    function close() { asked++; hits = []; active = -1; render(); }
    function render() {
      list.innerHTML = hits.map(function (h, i) {
        return '<li role="option" id="ps-' + i + '"' + (i === active ? ' aria-selected="true"' : "") + '><a class="q' + h.q + '" href="' + root + "items/" + h.slug + '/">' + ic(h.ic) + esc(h.name) +
          (h.it && h.it !== h.name ? ' <span class="it">' + esc(h.it) + "</span>" : "") + "</a></li>";
      }).join("");
      list.hidden = !hits.length;
      input.setAttribute("aria-expanded", hits.length ? "true" : "false");
      if (active >= 0) input.setAttribute("aria-activedescendant", "ps-" + active); else input.removeAttribute("aria-activedescendant");
    }
    function update() {
      var q = input.value.trim().toLowerCase();
      if (q.length < 2) { close(); return; }
      var turn = ++asked;
      loadIndex().then(function (idx) {
        if (turn !== asked) return;  // the box says something else by now
        var words = q.split(/\s+/), out = [];
        for (var i = 0; i < idx.length && out.length < 200; i++) {
          var it = idx[i], ok = true;
          for (var w = 0; w < words.length; w++) if (it.key.indexOf(words[w]) < 0) { ok = false; break; }
          if (ok) out.push(it);
        }
        out.sort(function (a, b) {
          var sa = a.key.indexOf(q) === 0 ? 0 : 1, sb = b.key.indexOf(q) === 0 ? 0 : 1;
          return sa - sb || a.name.length - b.name.length || (a.name < b.name ? -1 : 1);
        });
        hits = out.slice(0, 8); active = hits.length ? 0 : -1; render();
      }, function () {});
    }
    input.addEventListener("input", update);
    input.addEventListener("focus", function () { loadIndex().catch(function () {}); if (input.value) update(); });
    input.addEventListener("keydown", function (e) {
      if (e.key === "ArrowDown" && hits.length) { active = (active + 1) % hits.length; render(); e.preventDefault(); }
      else if (e.key === "ArrowUp" && hits.length) { active = (active - 1 + hits.length) % hits.length; render(); e.preventDefault(); }
      else if (e.key === "Enter" && hits[active]) { location.href = root + "items/" + hits[active].slug + "/"; e.preventDefault(); }
      else if (e.key === "Escape") close();
    });
    box.addEventListener("submit", function (e) { e.preventDefault(); if (hits[active]) location.href = root + "items/" + hits[active].slug + "/"; });
    document.addEventListener("click", function (e) { if (!box.contains(e.target)) close(); });
    var q = new URLSearchParams(location.search).get("q");
    if (q && box.hasAttribute("data-from-url")) { input.value = q; update(); }
  }

  // ------------------------------------------------------------ chart
  // The same drawing as build.py's chart_svg().
  function chart(points, last, first, d0) {
    var W = 720, H = 240, L = 12, R = 88, T = 16, B = 30;
    if (points.length < 2) return '<p class="chart-empty">' + esc(cfg.texts.noHistory) + "<br>" + esc(cfg.texts.historyStarts) + "</p>";
    var lo = Infinity, hi = -Infinity;
    points.forEach(function (p) { lo = Math.min(lo, p[1]); hi = Math.max(hi, p[1]); });
    var span = Math.max(hi - lo, hi * 0.04, 1);
    lo = Math.max(0, lo - span * 0.12); hi = hi + span * 0.12;
    var x0 = Math.min(first, points[0][0]);
    function x(d) { return L + (W - L - R) * (last === x0 ? 1 : (d - x0) / (last - x0)); }
    function y(v) { return T + (H - T - B) * (1 - (v - lo) / (hi - lo)); }
    var line = points.map(function (p, i) { return (i ? "L" : "M") + x(p[0]).toFixed(1) + " " + y(p[1]).toFixed(1); }).join(" ");
    var area = line + " L" + x(points[points.length - 1][0]).toFixed(1) + " " + (H - B) + " L" + x(points[0][0]).toFixed(1) + " " + (H - B) + " Z";
    var grid = "";
    for (var i = 0; i < 3; i++) {
      var v = lo + (hi - lo) * (i + 0.5) / 3, yy = y(v).toFixed(1);
      grid += '<line class="grid" x1="' + L + '" x2="' + (W - R) + '" y1="' + yy + '" y2="' + yy + '"/><text class="ylab" x="' + (W - R + 8) + '" y="' + (+yy + 4) + '">' + money(v).replace(/<[^>]+>/g, "") + "</text>";
    }
    function date(d) {
      var t = new Date(Date.parse(d0 + "T00:00:00Z") + d * 864e5);
      return t.getUTCDate() + " " + MONTHS[t.getUTCMonth()];
    }
    var lp = points[points.length - 1];
    return '<svg class="chart" viewBox="0 0 ' + W + " " + H + '" role="img" aria-label="' + esc(cfg.texts.chartLabel) + '">' + grid +
      '<path class="area" d="' + area + '"/><path class="line" d="' + line + '"/><circle class="dot" cx="' + x(lp[0]).toFixed(1) + '" cy="' + y(lp[1]).toFixed(1) + '" r="4"/>' +
      '<text class="xlab" x="' + L + '" y="' + (H - 8) + '">' + date(x0) + '</text><text class="xlab end" x="' + (W - R) + '" y="' + (H - 8) + '">' + date(last) + "</text></svg>";
  }

  // ------------------------------------------------------------ the hub
  function hub() {
    var cards = document.querySelectorAll("[data-card]");
    if (!cards.length) return;
    var salesNote = document.querySelector('[data-note="sales"]');
    var best = document.querySelector("[data-best]");
    function row(kind, r, names, key) {
      var n = names[r[0]];
      if (!n) return "";
      var a = '<a class="q' + n[2] + '" href="' + root + "items/" + n[1] + '/">' + ic(n[3]) + esc(n[0]) + "</a>", v;
      if (kind === "traded") v = esc(r[1]) + " · " + money(r[2]);
      else if (kind === "listed") v = r[1].toLocaleString("en-US") + " " + esc(cfg.texts.unitsOnSale) + " · " + money(r[2]);
      else if (kind === "risers" || kind === "fallers") v = '<b class="' + (r[1] >= 0 ? "up" : "down") + '">' + pct(r[1]) + "</b> · " + money(r[2]);
      else if (kind === "vendor") v = '<span class="vs">' + esc(cfg.texts.auction) + "</span> " + money(r[1]) + ' <span class="vs">' + esc(cfg.texts.vsMerchant) + "</span> " + money(r[2]) +
        ' <span class="vs">·</span> <b class="up">+' + money(r[1] * (1 - cut(key)) - r[2]) + "</b>";
      else if (kind === "under") v = '<span class="vs">' + esc(cfg.texts.buy) + "</span> " + money(r[1]) + ' <span class="vs">' + esc(cfg.texts.merchantPays) + "</span> " + money(r[2]) +
        ' <span class="vs">·</span> ' + roi(r[2] - r[1], r[1]);
      else v = '<span class="vs">' + esc(cfg.texts.buy) + "</span> " + money(r[1]) + ' <span class="vs">' + esc(cfg.texts.resell) + "</span> " + money(r[2]) +
        ' <span class="vs">·</span> <b class="up">+' + money(r[2] * (1 - cut(key)) - r[1]) + "</b>";
      return "<li>" + a + '<span class="val">' + v + "</span></li>";
    }
    // The page holds the default house's prices; the others are in a file. A
    // house's name and its prices change together, once both are here, and
    // only for the last house asked for.
    var data = null, wanted = cfg.def, on = cfg.def, sorry = document.querySelector("[data-house-sorry]");
    function show(key) {
      wanted = key;
      if (sorry) sorry.hidden = true;
      if (data) draw(key, data);
      else if (key !== on) file("prices/data.json").then(function (d) { data = d; if (wanted === key) draw(key, d); }, function () {
        if (wanted !== key) return;
        if (sorry) {
          sorry.textContent = cfg.texts.houseSorry.replace("{house}", label(key)).replace("{shown}", label(on));
          sorry.hidden = false;
        }
        pickers.forEach(function (fill) { fill(on); });
      });
    }
    function draw(key, d) {
      on = key;
      document.querySelectorAll("[data-house-label]").forEach(function (el) { el.textContent = label(key); });
      var L = d.lists[key] || {}, sales = (L.traded || []).length > 0;
      cards.forEach(function (card) {
        // Most traded, or most listed while sales a day are not measured.
        var kind = card.getAttribute("data-card"), shown = kind === "traded" && !sales ? "listed" : kind, items = L[shown] || [];
        if (kind === "traded") {
          card.querySelector("h3").textContent = sales ? cfg.texts.listTraded : cfg.texts.listListed;
          card.querySelector(".hint").textContent = sales ? cfg.texts.listTradedSub : cfg.texts.listListedSub;
        }
        card.querySelector("ol").innerHTML = items.map(function (r) { return row(shown, r, d.names, key); }).join("");
        card.hidden = !items.length;
      });
      if (salesNote) salesNote.hidden = sales;
      // The best flip: [item, lowest, market value, merchant price, units,
      // auctions, hours its listings have stood unchanged].
      if (best) {
        var b = L.best, n = b && d.names[b[0]];
        best.hidden = !n;
        if (n) {
          var T = cfg.texts;
          best.querySelector(".best-body").innerHTML = '<h2><a class="q' + n[2] + '" href="' + root + "items/" + n[1] + '/">' + ic(n[3]) + esc(n[0]) + "</a></h2>" +
            '<p class="best-line">' + T.bestLine.replace("{buy}", esc(T.buy.charAt(0).toUpperCase() + T.buy.slice(1))).replace("{low}", money(b[1]))
              .replace("{to}", esc(T.merchantPays)).replace("{v}", money(b[3])).replace("{gain}", '<b class="up">+' + money(b[3] - b[1]) + "</b>")
              .replace("{roi}", '<b class="up">' + pct((b[3] - b[1]) / b[1] * 100) + "</b>") + "</p>" +
            '<p class="hint">' + T.bestVolume.replace("{qty}", b[4].toLocaleString("en-US")).replace("{auctions}", b[5].toLocaleString("en-US")).replace("{market}", money(b[2])) + "</p>" +
            ((b[6] || 0) >= (T.bestNote || 2) ? '<p class="hint stale">' + T.bestStale.replace("{hours}", String(Math.floor(b[6]))) + "</p>" : "");
        }
      }
    }
    listeners.push(show);
    show(chosen());
  }

  // ------------------------------------------------------------ an item
  // build.py's pack_series(): "<first day>|<value>,<value>,,<value>", base 36.
  function unpack(packed) {
    if (!packed) return [];
    var parts = packed.split("|"), d = parseInt(parts[0], 36), out = [];
    parts[1].split(",").forEach(function (v, i) { if (v) out.push([d + i, parseInt(v, 36)]); });
    return out;
  }
  // "14 December 2026", for the sentence under an item's name (build.py's day()).
  function longDay(d0, d) {
    var t = new Date(Date.parse(d0 + "T00:00:00Z") + d * 864e5);
    return t.getUTCDate() + " " + cfg.months[t.getUTCMonth()] + " " + t.getUTCFullYear();
  }
  function item() {
    var el = document.getElementById("item-data");
    if (!el) return;
    var d = JSON.parse(el.textContent), T = cfg.texts;
    // The payload names a house by its place in the list (build.py's item_payload).
    var place = {};
    cfg.houses.forEach(function (h, n) { place[h[0]] = n; });
    // ", about 31,000 sold a day (28,000–32,000)" for the table's cell
    // "31,000 (28,000–32,000)"; the same as build.py's sold_line().
    function soldLine(cell) {
      var m = /^([\d,]+)( \(.+\))?$/.exec(cell);
      return m ? ", about " + m[1] + " sold a day" + (m[2] || "") : "";
    }
    // "How to make it": each material at the cheaper of its market value on
    // the house (on sale now) and a merchant's price; the same as build.py.
    function craft(key, r) {
      (d.craft || []).forEach(function (c, n) {
        var units = c[0], mats = c[1], prices = c[2][place[key]] || [], total = 0, missing = false;
        mats.forEach(function (m, j) {
          var opts = [prices[j], m[2]].filter(function (v) { return v > 0; }), each = opts.length ? Math.min.apply(null, opts) : 0;
          var e = document.querySelector('[data-craft="' + n + "-e-" + m[0] + '"]'), t = document.querySelector('[data-craft="' + n + "-c-" + m[0] + '"]');
          if (e) e.innerHTML = each ? money(each) : "—";
          if (t) t.innerHTML = each ? money(each * m[1]) : "—";
          if (each) total += each * m[1]; else missing = true;
        });
        var tot = document.querySelector('[data-craft="' + n + '-total"]'), res = document.querySelector('[data-craft="' + n + '-result"]');
        if (tot) tot.innerHTML = missing ? "—" : money(total);
        if (!res) return;
        if (missing) { res.textContent = d.ct.unpriced; return; }
        if (!r || r[6] >= 0) { res.innerHTML = ""; return; }
        var value = Math.round(r[0] * units * (1 - cut(key))), gain = value - Math.round(total);
        var what = units === 1 ? d.ct.one : d.ct.many.replace("{n}", String(units));
        res.innerHTML = d.ct.value.replace("{units}", esc(what)).replace("{value}", money(value)).replace("{cut}", Math.round(cut(key) * 100)) +
          '<br><strong class="' + (gain >= 0 ? "up" : "down") + '">' + esc(gain >= 0 ? d.ct.profit : d.ct.loss) + ": " + money(Math.abs(gain)) + "</strong>";
      });
    }
    function show(key) {
      // [market value, lowest, on sale, sold a day, median, 7-day change,
      // the day last seen when not on sale now (else -1 or absent), its own
      // line about sales (d.said)].
      var r = d.rows[place[key]];
      craft(key, r);
      document.querySelectorAll("tr[data-house]").forEach(function (tr) {
        var on = tr.getAttribute("data-house") === key;
        tr.classList.toggle("current", on);
        if (on) tr.setAttribute("aria-current", "true"); else tr.removeAttribute("aria-current");
      });
      document.querySelectorAll("[data-house-label]").forEach(function (x) { x.textContent = label(key); });
      var glance = document.getElementById("glance"), sum = document.getElementById("ip-summary"), verdict = document.getElementById("ip-verdict"), spread = document.getElementById("ip-spread");
      // The spread between a realm type's houses: the same for its three,
      // the one that never listed the item too.
      var sp = d.spread.filter(function (x) {
        var a = houses[cfg.houses[x[0]][0]], h = houses[key];
        return a.region === h.region && a.ruleset === h.ruleset;
      })[0];
      spread.hidden = !sp;
      if (sp) spread.innerHTML = T.spread.replace("{buy}", esc(label(cfg.houses[sp[0]][0]))).replace("{sell}", esc(label(cfg.houses[sp[1]][0]))).replace("{gain}", money(sp[2]));
      if (!r) {
        glance.innerHTML = '<p class="none">' + esc(T.notHere) + "</p>";
        sum.textContent = T.notHere; verdict.innerHTML = "";
        bars(key, []);
        return;
      }
      var market = r[0], low = r[1], qty = r[2], sales = r[3], median = r[4], ch = r[5], now = !(r[6] >= 0), seen = now ? "" : shortDay(d.d0, r[6]);
      var cells = now ? [[T.market, money(market)], [T.lowest, money(low)], [T.onSale, qty.toLocaleString("en-US")],
        [T.soldDay, sales === null ? '<span class="pending">' + esc(T.salesPending) + "</span>" : esc(sales)]]
        : [[T.market, '<span class="no-auc">' + esc(T.noAuctions) + '</span> <span class="pending">' + T.lastPrice.replace("{price}", money(market)).replace("{date}", esc(seen)) + "</span>"],
          [T.lowest, "—"], [T.onSale, "—"], [T.soldDay, "—"]];
      cells.push([T.change7, ch === null ? pendingOrDash(T.from7) : '<b class="' + (ch >= 0 ? "up" : "down") + '">' + pct(ch) + "</b>"],
        [T.median30, median === null ? pendingOrDash(T.fromMed) : money(median)]);
      glance.innerHTML = cells.map(function (c) { return "<div><dt>" + esc(c[0]) + "</dt><dd>" + c[1] + "</dd></div>"; }).join("");
      var s = T.sellsFor.replace("{price}", money(market).replace(/<[^>]+>/g, "")).replace("{house}", label(key));
      s += sales === null ? T.salesUnknown : r[7] >= 0 ? d.said[r[7]] : soldLine(sales);
      if (median) {
        var p = (market / median - 1) * 100;
        s += Math.abs(p) < 0.5 ? T.atMedian : T.vsMedian.replace("{pct}", Math.abs(p).toFixed(0)).replace("{dir}", p > 0 ? T.above : T.below);
      } else s += ".";
      if (!now) s = T.notNow.replace("{house}", label(key)).replace("{price}", money(market).replace(/<[^>]+>/g, "")).replace("{date}", longDay(d.d0, r[6]));
      sum.textContent = s;
      var net = market * (1 - cut(key));
      if (!d.v) verdict.innerHTML = "<strong>" + esc(T.vendorNone) + "</strong>";
      else if (!now) verdict.innerHTML = T.vendorNoAuctions.replace("{v}", money(d.v));
      else if (net > d.v) verdict.innerHTML = "<strong>" + esc(T.vendorAuction) + "</strong> " + T.vendorAuctionText.replace("{net}", money(net)).replace("{v}", money(d.v)).replace("{cut}", Math.round(cut(key) * 100));
      else verdict.innerHTML = "<strong>" + esc(T.vendorMerchant) + "</strong> " + T.vendorMerchantText.replace("{net}", money(net)).replace("{v}", money(d.v)).replace("{cut}", Math.round(cut(key) * 100));
      // Under two days of prices on this house: the bars of every house now
      // (drawn by build.py, the same for every house), this one highlighted.
      bars(key, unpack(d.series[place[key]]));
    }
    function bars(key, pts) {
      var card = document.querySelector(".chart-card"), on = pts.length < 2 && !!document.getElementById("ip-bars");
      if (card) card.classList.toggle("bars-mode", on);
      document.querySelectorAll(".bars .b").forEach(function (g) { g.classList.toggle("on", g.getAttribute("data-house") === key); });
      document.getElementById("ip-chart").innerHTML = on ? "" : pts.length ? chart(pts, d.last, d.first, d.d0)
        : '<p class="chart-empty">' + esc(T.noHistory) + "</p>";
    }
    function pendingOrDash(t) { return t ? '<span class="pending">' + esc(t) + "</span>" : "—"; }
    listeners.push(show);
    if (chosen() !== cfg.def) show(chosen());
  }

  // ------------------------------------------------------------ a profession
  // The most profitable recipes, worked out for every house by build.py:
  // {"r": {index: [recipe, item slug, quality]}, "h": {house: [[index, materials, value after the cut], …]}}.
  function profession() {
    var el = document.getElementById("prof-data");
    if (!el) return;
    var d = JSON.parse(el.textContent), body = document.getElementById("prof-rows"), none = document.getElementById("prof-none");
    function show(key) {
      document.querySelectorAll("[data-house-label]").forEach(function (x) { x.textContent = label(key); });
      var rows = d.h[key] || [];
      body.innerHTML = rows.map(function (x) {
        var r = d.r[x[0]], gain = x[2] - x[1];
        return '<tr><th scope="row"><a class="q' + r[2] + '" href="' + root + "items/" + r[1] + '/">' + ic(r[3]) + esc(r[0]) + "</a></th><td>" + money(x[1]) + "</td><td>" + money(x[2]) +
          '</td><td><b class="up">+' + money(gain) + '</b></td><td><b class="up">' + (x[1] ? pct(gain / x[1] * 100) : "—") + "</b></td></tr>";
      }).join("");
      none.hidden = rows.length > 0;
    }
    listeners.push(show);
    if (chosen() !== cfg.def) show(chosen());
  }

  // ------------------------------------------------------------ a guide
  // A guide has a page for each of the main houses: the house chosen (here
  // or on any price page) opens its page, or the closest one, said so.
  function guide() {
    if (cfg.page !== "guide" || !cfg.guide) return;
    var pages = cfg.guide, here = cfg.here;
    function nearest(key) {
      if (pages[key]) return key;
      var h = houses[key], best = null;
      if (!h) return null;
      Object.keys(pages).forEach(function (k) {
        var x = houses[k];
        if (!x) return;
        var score = (x.region === h.region ? 4 : 0) + (x.ruleset === h.ruleset ? 2 : 0) + (x.faction === h.faction ? 1 : 0);
        if (!best || score > best[0]) best = [score, k];
      });
      return best && best[1];
    }
    function go(key) {
      var k = nearest(key);
      if (k && k !== here) location.replace(pages[k] + location.hash);
    }
    var saved = null;
    try { saved = localStorage.getItem(STORE); } catch (e) {}
    if (saved && houses[saved]) {
      var k = nearest(saved);
      var note = document.querySelector(".guide-note");
      if (k === here && k !== saved && note) {
        note.textContent = note.getAttribute("data-text").replace("{house}", label(k));
        note.hidden = false;
      }
      go(saved);
    }
    listeners.push(go);
    document.querySelectorAll(".hchips a[data-house]").forEach(function (a) {
      a.addEventListener("click", function () {
        try { localStorage.setItem(STORE, a.getAttribute("data-house")); } catch (e) {}
      });
    });
  }

  // ------------------------------------------------------------ the prices' age
  // The page says when the prices were collected in UTC; the build puts the
  // time in data-collected. Here: the same time in the visitor's own clock,
  // how long ago (kept current while the page stays open), and a note once
  // the hourly collection is late (cfg.fresh.lateAfter seconds) or has
  // stopped (staleAfter): freshness.py's limits.
  function freshness() {
    var F = cfg.fresh, els = document.querySelectorAll("[data-collected]");
    if (!F || !els.length) return;
    function ago(s) {
      var m = Math.floor(s / 60), h = Math.floor(s / 3600);
      if (m < 1) return F.now;
      if (m < 60) return F.min.replace("{n}", m);
      if (h < 48) return h === 1 ? F.hour : F.hours.replace("{n}", h);
      return F.days.replace("{n}", Math.floor(s / 86400));
    }
    function when(t) {
      var d = new Date(t), now = new Date(), time = d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
      if (d.toDateString() === now.toDateString()) return F.at.replace("{time}", time);
      var date = d.getDate() + " " + cfg.months[d.getMonth()].slice(0, 3) + (d.getFullYear() !== now.getFullYear() ? " " + d.getFullYear() : "");
      return F.on.replace("{date}", date).replace("{time}", time);
    }
    function show() {
      els.forEach(function (el) {
        var t = Date.parse(el.getAttribute("data-collected"));
        if (isNaN(t)) return;
        // A clock a little ahead of the collector's: "just now", never a time to come.
        var s = Math.max(0, (Date.now() - t) / 1000);
        el.textContent = F.line.replace("{when}", when(t)).replace("{ago}", ago(s));
        if (s > F.lateAfter) {
          var note = document.createElement("span");
          note.className = "fresh-note" + (s > F.staleAfter ? " stopped" : "");
          note.textContent = s > F.staleAfter ? F.stale.replace("{hours}", Math.floor(s / 3600)) : F.late;
          el.appendChild(note);
        }
      });
    }
    show();
    setInterval(show, 60000);
  }

  // "Copy the text" of the weekly report: shown only where the browser can
  // copy (without it the text is there to select).
  function copying() {
    if (typeof navigator === "undefined" || !navigator.clipboard) return;
    document.querySelectorAll("[data-copy]").forEach(function (b) {
      var from = document.getElementById(b.getAttribute("data-copy")), label = b.textContent;
      if (!from) return;
      b.hidden = false;
      b.addEventListener("click", function () {
        navigator.clipboard.writeText(from.textContent).then(function () {
          b.textContent = b.getAttribute("data-copied");
          setTimeout(function () { b.textContent = label; }, 2000);
        }, function () {});
      });
    });
  }

  freshness();
  document.querySelectorAll(".house-picker").forEach(initPicker);
  guide();
  document.querySelectorAll(".price-search").forEach(initSearch);
  hub();
  item();
  profession();
  copying();
})();
