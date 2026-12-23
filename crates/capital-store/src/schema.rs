//! Schema migrations, applied in order and tracked with
//! `PRAGMA user_version`. Never edit a migration that has shipped: append a
//! new one.

pub const MIGRATIONS: &[&str] = &[
    // 1 — initial schema
    r#"
CREATE TABLE settings (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE items (
    id             INTEGER PRIMARY KEY,
    name           TEXT    NOT NULL,
    quality        INTEGER,
    icon           TEXT,
    vendor_sell    INTEGER,
    vendor_buy     INTEGER,
    sold_by_vendor INTEGER NOT NULL DEFAULT 0,
    max_stack      INTEGER,
    binding        TEXT,
    item_level     INTEGER,
    required_level INTEGER,
    class_name     TEXT,
    subclass_name  TEXT,
    updated_at     INTEGER NOT NULL
);
CREATE INDEX items_name ON items(name COLLATE NOCASE);

-- Recipes are keyed by source and id: the addon reports spell ids, other
-- catalogues their own recipe ids, and the two must never overwrite each
-- other.
CREATE TABLE recipes (
    key            TEXT PRIMARY KEY,
    spell_id       INTEGER NOT NULL,
    name           TEXT    NOT NULL,
    profession     TEXT    NOT NULL,
    product_id     INTEGER NOT NULL,
    yield_min      INTEGER NOT NULL,
    yield_max      INTEGER NOT NULL,
    recipe_item_id INTEGER,
    taught_by      TEXT    NOT NULL DEFAULT '[]',
    skill_required INTEGER,
    cooldown_secs  INTEGER,
    source         TEXT    NOT NULL,
    updated_at     INTEGER NOT NULL
);
CREATE INDEX recipes_product ON recipes(product_id);

CREATE TABLE recipe_reagents (
    recipe_key TEXT    NOT NULL REFERENCES recipes(key) ON DELETE CASCADE,
    item_id    INTEGER NOT NULL,
    quantity   INTEGER NOT NULL,
    PRIMARY KEY (recipe_key, item_id)
) WITHOUT ROWID;

CREATE TABLE snapshots (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    market      TEXT    NOT NULL,
    source      TEXT    NOT NULL,
    taken_at    INTEGER NOT NULL,
    fetched_at  INTEGER NOT NULL,
    quote_count INTEGER NOT NULL,
    UNIQUE (market, source, taken_at)
);

CREATE TABLE quotes (
    snapshot_id  INTEGER NOT NULL REFERENCES snapshots(id) ON DELETE CASCADE,
    item_id      INTEGER NOT NULL,
    variant      TEXT    NOT NULL DEFAULT '',
    min_buyout   INTEGER NOT NULL,
    market_value INTEGER NOT NULL,
    median       INTEGER NOT NULL,
    quantity     INTEGER NOT NULL,
    auctions     INTEGER NOT NULL,
    sold_per_day REAL,
    change_24h   REAL,
    depth        TEXT,
    PRIMARY KEY (snapshot_id, item_id, variant)
) WITHOUT ROWID;

-- Compact long-term history: one row per market, item and observation.
-- `source` matters for retention: data obtained from the Blizzard API must
-- not be kept longer than 30 days (Blizzard Developer API Terms).
CREATE TABLE price_history (
    market       TEXT    NOT NULL,
    item_id      INTEGER NOT NULL,
    at           INTEGER NOT NULL,
    min_buyout   INTEGER NOT NULL,
    market_value INTEGER NOT NULL,
    quantity     INTEGER NOT NULL,
    source       TEXT    NOT NULL,
    PRIMARY KEY (market, item_id, at)
) WITHOUT ROWID;
CREATE INDEX price_history_source_at ON price_history(source, at);

-- The previous raw scan of each house, kept to infer sales by diffing.
CREATE TABLE last_scan (
    market     TEXT    NOT NULL,
    auction_id INTEGER NOT NULL,
    item_id    INTEGER NOT NULL,
    variant    TEXT    NOT NULL,
    quantity   INTEGER NOT NULL,
    unit_price INTEGER NOT NULL,
    time_left  TEXT    NOT NULL,
    PRIMARY KEY (market, auction_id)
) WITHOUT ROWID;

-- Inferred sales per scan interval (derived from Blizzard data: 30-day TTL).
CREATE TABLE sales (
    market   TEXT    NOT NULL,
    item_id  INTEGER NOT NULL,
    at       INTEGER NOT NULL,
    units    INTEGER NOT NULL,
    value    INTEGER NOT NULL,
    PRIMARY KEY (market, item_id, at)
) WITHOUT ROWID;

-- Scan intervals that were usable for inference, per market.
CREATE TABLE sales_intervals (
    market   TEXT    NOT NULL,
    at       INTEGER NOT NULL,
    seconds  INTEGER NOT NULL,
    PRIMARY KEY (market, at)
) WITHOUT ROWID;

CREATE TABLE characters (
    id         TEXT PRIMARY KEY,
    data       TEXT    NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE TABLE ledger (
    id           TEXT PRIMARY KEY,
    at           INTEGER NOT NULL,
    character_id TEXT    NOT NULL,
    kind         TEXT    NOT NULL,
    item_id      INTEGER,
    item_name    TEXT    NOT NULL,
    quantity     INTEGER NOT NULL,
    amount       INTEGER NOT NULL,
    fee          INTEGER NOT NULL DEFAULT 0,
    counterparty TEXT,
    note         TEXT
);
CREATE INDEX ledger_at ON ledger(at);

CREATE TABLE points (
    id           TEXT PRIMARY KEY,
    zone         TEXT    NOT NULL,
    map_id       INTEGER,
    x            REAL    NOT NULL,
    y            REAL    NOT NULL,
    name         TEXT    NOT NULL,
    kind         TEXT    NOT NULL,
    at           INTEGER NOT NULL,
    character_id TEXT,
    source       TEXT    NOT NULL
);

CREATE TABLE watchlist (
    market       TEXT    NOT NULL,
    item_id      INTEGER NOT NULL,
    alert_below  INTEGER,
    alert_above  INTEGER,
    note         TEXT,
    created_at   INTEGER NOT NULL,
    PRIMARY KEY (market, item_id)
) WITHOUT ROWID;

-- Bookkeeping for polite polling: last attempt/success and HTTP validators.
CREATE TABLE fetch_log (
    source        TEXT NOT NULL,
    key           TEXT NOT NULL,
    last_attempt  INTEGER,
    last_success  INTEGER,
    last_modified TEXT,
    etag          TEXT,
    last_error    TEXT,
    PRIMARY KEY (source, key)
) WITHOUT ROWID;
"#,
    // 2 — demand profiles: units sold per day by required-level bracket and
    // armor type, aggregated from each market snapshot (no raw data).
    r#"
CREATE TABLE demand_profile (
    market TEXT    NOT NULL,
    at     INTEGER NOT NULL,
    key    TEXT    NOT NULL,
    units  REAL    NOT NULL,
    PRIMARY KEY (market, at, key)
) WITHOUT ROWID;
"#,
    // 3 — merchant inventories seen in game (gold prices, Merchant's Favor).
    r#"
CREATE TABLE merchant_offers (
    npc_id    INTEGER NOT NULL,
    item_id   INTEGER NOT NULL,
    merchant  TEXT    NOT NULL,
    faction   TEXT,
    price     INTEGER,
    stack     INTEGER NOT NULL,
    available INTEGER,
    favor     INTEGER,
    seen_at   INTEGER NOT NULL,
    PRIMARY KEY (npc_id, item_id)
) WITHOUT ROWID;
"#,
    // 4 — the equipment slot of an item (INVTYPE_HEAD …), from the client.
    r#"
ALTER TABLE items ADD COLUMN equip_slot TEXT;
"#,
    // The leveling path's catalogue: every recipe with its skill
    // thresholds, enchantments (which make no item) included.
    r#"
CREATE TABLE skill_recipes (
    spell_id      INTEGER PRIMARY KEY,
    recipe_id     INTEGER,
    name          TEXT    NOT NULL,
    profession    TEXT    NOT NULL,
    product_id    INTEGER NOT NULL DEFAULT 0,
    yield_min     INTEGER NOT NULL DEFAULT 1,
    yield_max     INTEGER NOT NULL DEFAULT 1,
    reagents      TEXT    NOT NULL DEFAULT '[]',
    taught_by     TEXT    NOT NULL DEFAULT '[]',
    learn         INTEGER,
    yellow        INTEGER NOT NULL,
    grey          INTEGER NOT NULL,
    cooldown_secs INTEGER,
    updated_at    INTEGER NOT NULL
);
CREATE INDEX skill_recipes_profession ON skill_recipes(profession);
"#,
    // What profession trainers' windows listed in game: the skill a
    // trainer asks for a recipe is in no file of the game.
    r#"
CREATE TABLE trainer_lines (
    profession TEXT    NOT NULL,
    name       TEXT    NOT NULL,
    skill      INTEGER NOT NULL,
    cost       INTEGER,
    product_id INTEGER,
    level      INTEGER,
    seen_at    INTEGER NOT NULL,
    PRIMARY KEY (profession, name)
) WITHOUT ROWID;
"#,
    // What each zone's map is made of, as the addon read it from the game:
    // the app draws the real map from the game's own files with it.
    r#"
CREATE TABLE map_art (
    map_id     INTEGER PRIMARY KEY,
    art        TEXT    NOT NULL,
    updated_at INTEGER NOT NULL
);
"#,
    // The places the addon noted as their windows opened: trainers,
    // merchants, auction houses, banks and mailboxes, where they stand.
    r#"
CREATE TABLE places (
    key    TEXT    PRIMARY KEY,
    map_id INTEGER NOT NULL,
    data   TEXT    NOT NULL,
    at     INTEGER NOT NULL
) WITHOUT ROWID;
CREATE INDEX places_map ON places(map_id);
"#,
    // What the app expected of each batch of crafts when the addon reported
    // it (per craft, at that moment's prices), to set beside what it made.
    r#"
CREATE TABLE craft_expectations (
    batch        TEXT    PRIMARY KEY,
    spell_id     INTEGER NOT NULL,
    character_id TEXT    NOT NULL,
    at           INTEGER NOT NULL,
    crafts       INTEGER NOT NULL,
    data         TEXT    NOT NULL
) WITHOUT ROWID;
"#,
    // What the price feed passes through of the region's sales: the share
    // of listings that sell and the average price paid.
    r#"
ALTER TABLE quotes ADD COLUMN sale_rate REAL;
ALTER TABLE quotes ADD COLUMN avg_sale INTEGER;
"#,
    // The record of the player's own results: every auction posted and how
    // it ended, the advice the app gave with what it forecast, the weekly
    // scores, the calibration of the estimates, the liquidity of the
    // houses, the value of the day's plan and the time played. And no name
    // of another player kept: the buyers and sellers the addon used to save
    // with each invoice are forgotten (the invoice ids no longer carry them
    // either: `Store::migrate` keys them again first).
    r#"
CREATE TABLE own_auction (
    id           TEXT    PRIMARY KEY,
    character_id TEXT    NOT NULL,
    market       TEXT    NOT NULL,
    auction_id   INTEGER,
    item_id      INTEGER NOT NULL,
    quantity     INTEGER NOT NULL,
    unit_price   INTEGER NOT NULL,
    duration     INTEGER NOT NULL,
    deposit      INTEGER NOT NULL DEFAULT 0,
    ahead        INTEGER,
    lowest       INTEGER,
    posted_at    INTEGER NOT NULL,
    outcome      TEXT,
    ended_at     INTEGER,
    sold         INTEGER NOT NULL DEFAULT 0,
    source       TEXT,
    advice_id    INTEGER,
    previous     TEXT
) WITHOUT ROWID;
CREATE INDEX own_auction_posted ON own_auction(posted_at);

CREATE TABLE advice (
    id           INTEGER PRIMARY KEY AUTOINCREMENT,
    made_at      INTEGER NOT NULL,
    day          INTEGER NOT NULL,
    market       TEXT    NOT NULL,
    character_id TEXT    NOT NULL,
    kind         TEXT    NOT NULL,
    item_id      INTEGER NOT NULL DEFAULT 0,
    spell_id     INTEGER NOT NULL DEFAULT 0,
    quantity     REAL    NOT NULL,
    price        INTEGER,
    duration     INTEGER,
    gold         INTEGER,
    forecast     TEXT    NOT NULL,
    basis        TEXT,
    state        TEXT    NOT NULL DEFAULT 'open',
    UNIQUE (day, character_id, kind, item_id, spell_id)
);
CREATE INDEX advice_made ON advice(made_at);

CREATE TABLE advice_outcome (
    advice_id      INTEGER PRIMARY KEY REFERENCES advice(id) ON DELETE CASCADE,
    done           REAL    NOT NULL DEFAULT 0,
    posted         INTEGER NOT NULL DEFAULT 0,
    sold           INTEGER NOT NULL DEFAULT 0,
    expired        INTEGER NOT NULL DEFAULT 0,
    cancelled      INTEGER NOT NULL DEFAULT 0,
    proceeds       INTEGER NOT NULL DEFAULT 0,
    deposits_lost  INTEGER NOT NULL DEFAULT 0,
    first_sold_out INTEGER,
    hours_to_sell  REAL,
    closed_at      INTEGER,
    updated_at     INTEGER NOT NULL
);

CREATE TABLE track_week (
    week     INTEGER NOT NULL,
    kind     TEXT    NOT NULL,
    data     TEXT    NOT NULL,
    PRIMARY KEY (week, kind)
) WITHOUT ROWID;

CREATE TABLE calibration (
    key   TEXT    NOT NULL,
    at    INTEGER NOT NULL,
    value REAL    NOT NULL,
    cases INTEGER NOT NULL,
    note  TEXT,
    PRIMARY KEY (key, at)
) WITHOUT ROWID;

CREATE TABLE front_stats (
    market   TEXT    NOT NULL,
    item_id  INTEGER NOT NULL,
    at       INTEGER NOT NULL,
    hours    INTEGER NOT NULL DEFAULT 0,
    curve    TEXT,
    undercut REAL,
    pairs    INTEGER,
    falls    INTEGER,
    PRIMARY KEY (market, item_id)
) WITHOUT ROWID;

CREATE TABLE plan_value (
    day          INTEGER NOT NULL,
    character_id TEXT    NOT NULL,
    market       TEXT    NOT NULL,
    expected     INTEGER NOT NULL,
    low          INTEGER,
    high         INTEGER,
    gold         INTEGER NOT NULL,
    minutes      REAL,
    PRIMARY KEY (day, character_id, market)
) WITHOUT ROWID;

CREATE TABLE play_time (
    character_id TEXT    NOT NULL,
    day          INTEGER NOT NULL,
    seconds      INTEGER NOT NULL,
    auction      INTEGER NOT NULL DEFAULT 0,
    mail         INTEGER NOT NULL DEFAULT 0,
    craft        INTEGER NOT NULL DEFAULT 0,
    posts        INTEGER NOT NULL DEFAULT 0,
    buys         INTEGER NOT NULL DEFAULT 0,
    crafts       INTEGER NOT NULL DEFAULT 0,
    cancels      INTEGER NOT NULL DEFAULT 0,
    hours        INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (character_id, day)
) WITHOUT ROWID;

UPDATE ledger SET counterparty = NULL;
"#,
    // 12 — the gold goal's odds as said each day, and what came of the goal
    // at its deadline (a memory for the player, kept until 30 days after
    // the deadline); the profit an advice realised once closed, with what
    // was left counted at the merchant's price.
    r#"
CREATE TABLE goal_log (
    day        INTEGER NOT NULL,
    goal       INTEGER NOT NULL,
    deadline   INTEGER NOT NULL,
    gold       INTEGER NOT NULL,
    tenths     INTEGER,
    needed     INTEGER,
    plan       INTEGER,
    reached    INTEGER,
    final_gold INTEGER,
    PRIMARY KEY (day, goal, deadline)
) WITHOUT ROWID;

ALTER TABLE advice_outcome ADD COLUMN realised INTEGER;
ALTER TABLE advice_outcome ADD COLUMN left_units INTEGER NOT NULL DEFAULT 0;
ALTER TABLE advice_outcome ADD COLUMN left_value INTEGER NOT NULL DEFAULT 0;
"#,
    // 13 — the lives of a house's auctions, scan after scan of the official
    // feed (with the player's own keys): when each was first and last seen,
    // where it stood then, and how it went (gone early, gone late, still
    // open, or cut where the scans broke off). Derived from Blizzard data:
    // the raw lives are kept 7 days, what they add up to (the chance of
    // being gone early by cell, the hours of the day they went in, the daily
    // scores of those chances on auctions held out of their fit) 30 days.
    // A house is a small number here (`life_house`), so that the raw lives
    // stay compact; only the market's id and numbers are kept, never a
    // seller. And, on the player's own auctions, what the scans saw of each
    // (the auction it is in the feed, matched by id or by price; when it was
    // last seen and its units then; when it went, early or late; whether the
    // game's id agreed with the feed's), forgotten after 30 days.
    r#"
CREATE TABLE life_house (
    id     INTEGER PRIMARY KEY,
    market TEXT    NOT NULL UNIQUE
);

CREATE TABLE auction_life (
    house      INTEGER NOT NULL,
    auction_id INTEGER NOT NULL,
    item_id    INTEGER NOT NULL,
    quantity   INTEGER NOT NULL,
    left_units INTEGER NOT NULL,
    unit_price INTEGER NOT NULL,
    first_seen INTEGER NOT NULL,
    last_seen  INTEGER NOT NULL,
    tl_first   INTEGER NOT NULL,
    tl_last    INTEGER NOT NULL,
    rel        INTEGER NOT NULL,
    ahead      INTEGER NOT NULL,
    sales10    INTEGER,
    ended      INTEGER NOT NULL DEFAULT 0,
    ended_at   INTEGER,
    PRIMARY KEY (house, auction_id)
) WITHOUT ROWID;

CREATE TABLE life_curve (
    house   INTEGER NOT NULL,
    day     INTEGER NOT NULL,
    horizon INTEGER NOT NULL,
    cell    INTEGER NOT NULL,
    cases   INTEGER NOT NULL,
    gone    INTEGER NOT NULL,
    PRIMARY KEY (house, day, horizon, cell)
) WITHOUT ROWID;

CREATE TABLE life_hours (
    house   INTEGER NOT NULL,
    day     INTEGER NOT NULL,
    hour    INTEGER NOT NULL,
    seconds INTEGER NOT NULL,
    units   INTEGER NOT NULL,
    PRIMARY KEY (house, day, hour)
) WITHOUT ROWID;

CREATE TABLE life_score (
    house          INTEGER NOT NULL,
    day            INTEGER NOT NULL,
    horizon        INTEGER NOT NULL,
    cases          INTEGER NOT NULL,
    curves         REAL    NOT NULL,
    curves_quarter REAL    NOT NULL,
    recon          REAL    NOT NULL,
    recon_hours    REAL    NOT NULL,
    diff_sq        REAL    NOT NULL DEFAULT 0,
    hours_diff_sq  REAL    NOT NULL DEFAULT 0,
    PRIMARY KEY (house, day, horizon)
) WITHOUT ROWID;

ALTER TABLE own_auction ADD COLUMN scan_id INTEGER;
ALTER TABLE own_auction ADD COLUMN scan_match TEXT;
ALTER TABLE own_auction ADD COLUMN scan_seen INTEGER;
ALTER TABLE own_auction ADD COLUMN scan_left INTEGER;
ALTER TABLE own_auction ADD COLUMN scan_gone TEXT;
ALTER TABLE own_auction ADD COLUMN scan_after INTEGER;
ALTER TABLE own_auction ADD COLUMN scan_gone_at INTEGER;
ALTER TABLE own_auction ADD COLUMN id_check INTEGER;
"#,
    // 14 — sales by source: those the house's own scans infer (`blizzard`)
    // and those measured per house by auctionhouse.tk.gg (`tk`) side by
    // side, never added together (both derive from Blizzard's data: 30
    // days). That source's daily candles of the items that matter (kept as
    // long as the history setting says) and what was downloaded of each.
    r#"
CREATE TABLE sales_new (
    market   TEXT    NOT NULL,
    source   TEXT    NOT NULL,
    item_id  INTEGER NOT NULL,
    at       INTEGER NOT NULL,
    units    INTEGER NOT NULL,
    value    INTEGER NOT NULL,
    PRIMARY KEY (market, source, item_id, at)
) WITHOUT ROWID;
INSERT INTO sales_new(market, source, item_id, at, units, value) SELECT market, 'blizzard', item_id, at, units, value FROM sales;
DROP TABLE sales;
ALTER TABLE sales_new RENAME TO sales;

CREATE TABLE sales_intervals_new (
    market   TEXT    NOT NULL,
    source   TEXT    NOT NULL,
    at       INTEGER NOT NULL,
    seconds  INTEGER NOT NULL,
    PRIMARY KEY (market, source, at)
) WITHOUT ROWID;
INSERT INTO sales_intervals_new(market, source, at, seconds) SELECT market, 'blizzard', at, seconds FROM sales_intervals;
DROP TABLE sales_intervals;
ALTER TABLE sales_intervals_new RENAME TO sales_intervals;

CREATE TABLE tk_daily (
    market   TEXT    NOT NULL,
    item_id  INTEGER NOT NULL,
    day      INTEGER NOT NULL,
    open     INTEGER,
    high     INTEGER,
    low      INTEGER,
    close    INTEGER,
    vol      INTEGER,
    value    INTEGER,
    listed   INTEGER,
    hours    INTEGER NOT NULL,
    sure     INTEGER,
    PRIMARY KEY (market, item_id, day)
) WITHOUT ROWID;

CREATE TABLE tk_items (
    market     TEXT    NOT NULL,
    item_id    INTEGER NOT NULL,
    history_at INTEGER,
    daily_at   INTEGER,
    daily_due  INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (market, item_id)
) WITHOUT ROWID;
"#,
    // 15 — the player's own disenchants as the addon recorded them: each
    // band's count and the units of each result that came out in all (the
    // addon's running totals, `results` a JSON list of [item, units]), and
    // its last disenchants one by one (when, the item, its quality and
    // level, its band, what came out). Quantities and times only, never
    // gold: the player's own observations, kept as long as the player's
    // own record and valued at the prices of the day. And the recipes a
    // character knows that make no item (enchantments), with their
    // materials (`reagents`, a JSON list of [item, quantity]).
    r#"
CREATE TABLE disenchant_band (
    band     TEXT    NOT NULL PRIMARY KEY,
    n        INTEGER NOT NULL,
    results  TEXT    NOT NULL,
    seen_at  INTEGER NOT NULL
) WITHOUT ROWID;

CREATE TABLE disenchant_log (
    at       INTEGER NOT NULL,
    item_id  INTEGER NOT NULL,
    band     TEXT    NOT NULL,
    quality  INTEGER,
    level    INTEGER,
    results  TEXT    NOT NULL,
    PRIMARY KEY (at, item_id, band)
) WITHOUT ROWID;

CREATE TABLE known_effect (
    character_id TEXT    NOT NULL,
    spell_id     INTEGER NOT NULL,
    name         TEXT    NOT NULL,
    profession   TEXT,
    reagents     TEXT    NOT NULL,
    seen_at      INTEGER NOT NULL,
    PRIMARY KEY (character_id, spell_id)
) WITHOUT ROWID;
"#,
    // 16 — a merchant's offers keep the client build they were seen under
    // (an older build's price is no longer used: hotfixes change them) and
    // the character who saw them (`seen_by`, its id; '' when not known):
    // a character keeps its own price (reputation discounts) beside the
    // latest visitor's.
    r#"
CREATE TABLE merchant_offers_seen (
    npc_id    INTEGER NOT NULL,
    item_id   INTEGER NOT NULL,
    seen_by   TEXT    NOT NULL DEFAULT '',
    merchant  TEXT    NOT NULL,
    faction   TEXT,
    price     INTEGER,
    stack     INTEGER NOT NULL,
    available INTEGER,
    favor     INTEGER,
    seen_at   INTEGER NOT NULL,
    build     TEXT,
    PRIMARY KEY (npc_id, item_id, seen_by)
) WITHOUT ROWID;
INSERT INTO merchant_offers_seen(npc_id, item_id, seen_by, merchant, faction, price, stack, available, favor, seen_at, build)
    SELECT npc_id, item_id, '', merchant, faction, price, stack, available, favor, seen_at, NULL FROM merchant_offers;
DROP TABLE merchant_offers;
ALTER TABLE merchant_offers_seen RENAME TO merchant_offers;
"#,
    // 17 — the world catalogue: Efficient Games' EG Link data set (CC BY
    // 4.0), third-party reference data, not Blizzard's API. What was kept
    // of each build's files (`world_file`, trimmed JSON, replaced when the
    // file changes), and their merge across builds (replaced whole after
    // each download): merchants and their offers by standing (`costs`, a
    // JSON list of [standing, copper]), sources of loot with their counts
    // and positions (a JSON list of [map, x, y]), the items they drop,
    // creatures, objects' names, trainers and what they teach.
    r#"
CREATE TABLE world_file (
    build      TEXT    NOT NULL,
    dataset    TEXT    NOT NULL,
    records    INTEGER NOT NULL,
    collected  TEXT,
    fetched_at INTEGER NOT NULL,
    body       TEXT    NOT NULL,
    PRIMARY KEY (build, dataset)
) WITHOUT ROWID;

CREATE TABLE world_merchant (
    npc_id  INTEGER PRIMARY KEY,
    name    TEXT    NOT NULL,
    side    TEXT,
    map_id  INTEGER,
    x       REAL,
    y       REAL,
    repairs INTEGER NOT NULL DEFAULT 0,
    build   TEXT    NOT NULL
);

CREATE TABLE world_offer (
    npc_id  INTEGER NOT NULL,
    item_id INTEGER NOT NULL,
    costs   TEXT    NOT NULL,
    stack   INTEGER NOT NULL,
    stock   INTEGER,
    build   TEXT    NOT NULL,
    PRIMARY KEY (npc_id, item_id)
) WITHOUT ROWID;
CREATE INDEX world_offer_item ON world_offer(item_id);

CREATE TABLE world_source (
    key            TEXT    PRIMARY KEY,
    kind           TEXT    NOT NULL,
    id             INTEGER NOT NULL,
    spell          INTEGER,
    windows        INTEGER NOT NULL,
    looked         INTEGER NOT NULL DEFAULT 0,
    empty          INTEGER NOT NULL DEFAULT 0,
    coins          INTEGER NOT NULL DEFAULT 0,
    copper         INTEGER NOT NULL DEFAULT 0,
    copper_windows INTEGER NOT NULL DEFAULT 0,
    level_min      INTEGER,
    level_max      INTEGER,
    positions      TEXT    NOT NULL DEFAULT '[]',
    build          TEXT    NOT NULL
) WITHOUT ROWID;

CREATE TABLE world_drop (
    source   TEXT    NOT NULL,
    item_id  INTEGER NOT NULL,
    drops    INTEGER NOT NULL,
    quantity INTEGER NOT NULL,
    windows  INTEGER NOT NULL,
    quest    INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (source, item_id)
) WITHOUT ROWID;
CREATE INDEX world_drop_item ON world_drop(item_id);

CREATE TABLE world_creature (
    npc_id         INTEGER PRIMARY KEY,
    name           TEXT    NOT NULL,
    level_min      INTEGER,
    level_max      INTEGER,
    classification INTEGER
);

CREATE TABLE world_object (
    object_id INTEGER PRIMARY KEY,
    name      TEXT    NOT NULL
);

CREATE TABLE world_trainer (
    npc_id INTEGER PRIMARY KEY,
    name   TEXT    NOT NULL,
    side   TEXT,
    map_id INTEGER,
    x      REAL,
    y      REAL,
    kind   INTEGER,
    build  TEXT    NOT NULL
);

CREATE TABLE world_training (
    npc_id   INTEGER NOT NULL,
    spell_id INTEGER NOT NULL,
    level    INTEGER,
    skill    INTEGER,
    cost     INTEGER,
    PRIMARY KEY (npc_id, spell_id)
) WITHOUT ROWID;
CREATE INDEX world_training_spell ON world_training(spell_id);
"#,
    // 18 — the player's farming sessions, as the addon measured them (or
    // the Yield addon's sessions, `origin` 'yield'): the zone, the active
    // seconds, kills, coins, XP, the repair after it and each source's
    // count, coins and items (`sources`, a JSON list of [key, count, coins,
    // [[item, units], …]]); and each source's running totals the addon
    // keeps beyond its last 200 sessions. Quantities and times only, kept
    // as long as the player's own record (the totals for good).
    r#"
CREATE TABLE farm_session (
    character_id TEXT    NOT NULL,
    started_at   INTEGER NOT NULL,
    ended_at     INTEGER NOT NULL,
    map_id       INTEGER NOT NULL,
    active       INTEGER NOT NULL,
    kills        INTEGER NOT NULL,
    coins        INTEGER NOT NULL,
    xp           INTEGER NOT NULL DEFAULT 0,
    repairs      INTEGER,
    sources      TEXT    NOT NULL,
    origin       TEXT    NOT NULL DEFAULT 'addon',
    PRIMARY KEY (character_id, started_at)
) WITHOUT ROWID;

CREATE TABLE farm_source (
    character_id TEXT    NOT NULL,
    key          TEXT    NOT NULL,
    count        INTEGER NOT NULL,
    active       INTEGER NOT NULL,
    sessions     INTEGER NOT NULL,
    coins        INTEGER NOT NULL,
    seen_at      INTEGER NOT NULL,
    items        TEXT    NOT NULL,
    PRIMARY KEY (character_id, key)
) WITHOUT ROWID;
"#,
    // 19 — enchanting services, as the addon logged them: the player's own
    // record, kept as long as the rest of it, one row a character and the
    // addon's id of the service (`<at>-<spell or 0>`: a later save that says
    // more of it, the payment after or the player's correction, updates the
    // row), never the other player's name: the enchant's spell, 0 when the
    // addon could not tell it; the money received; the materials the client
    // handed over, `received` a JSON list of [item, units]; whose materials
    // one cast used, `client`, `own`, `mixed` or ''; what the player's own
    // were worth then and what the player paid for them, when known; the
    // tip; the items given as a tip, `tip_items` [item, units], and their
    // value; when a later trade or the correction last changed it, and
    // whether the player corrected it. (Changed in place in 0.12.1:
    // Store::migrate rebuilds the table 0.12.0 made.) And the listening
    // for enchanting requests, an hour or a week a row (`span` 'h' or 'w'):
    // the seconds listened, the generic asks, the lines not read, the asks
    // for enchants the character knows (`known`, a JSON list of [spell,
    // asks]) and for those it does not (`unknown`, [key, asks]), and what
    // came of them (replies prepared, replies sent, trades opened, services
    // completed). Counts of public chat, no text and no name: the hours
    // kept like market data, the weeks as long as the player's record.
    r#"
CREATE TABLE service (
    character_id TEXT    NOT NULL,
    id           TEXT    NOT NULL,
    at           INTEGER NOT NULL,
    spell_id     INTEGER NOT NULL,
    money        INTEGER NOT NULL,
    enchant      TEXT,
    received     TEXT    NOT NULL,
    mats         TEXT    NOT NULL,
    own_value    INTEGER,
    own_cost     INTEGER,
    tip          INTEGER,
    tip_items    TEXT    NOT NULL DEFAULT '[]',
    items_value  INTEGER,
    updated      INTEGER,
    fixed        INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (character_id, id)
) WITHOUT ROWID;

CREATE TABLE demand_bucket (
    character_id TEXT    NOT NULL,
    span         TEXT    NOT NULL,
    start        INTEGER NOT NULL,
    listen       INTEGER NOT NULL,
    generic      INTEGER NOT NULL,
    unread       INTEGER NOT NULL,
    known        TEXT    NOT NULL,
    unknown      TEXT    NOT NULL,
    prepared     INTEGER NOT NULL DEFAULT 0,
    sent         INTEGER NOT NULL DEFAULT 0,
    opened       INTEGER NOT NULL DEFAULT 0,
    completed    INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (character_id, span, start)
) WITHOUT ROWID;
"#,
    // 20 — vendor flipping, as the addon recorded it: what a scan found
    // under the merchant's price (`d`), what went or was withdrawn when
    // checked (`x`, `why`), what was bought to sell to a merchant (`b`,
    // `found_at` when it was found) and what a merchant paid (`s`, the
    // money in `revenue`, the units' cost in `cost`; each also a
    // `vendor_sale` line of the ledger). The player's own record: no other
    // player, kept as long as the rest of it. `character_id` is '' when
    // the addon could not tell it.
    r#"
CREATE TABLE flip_event (
    character_id TEXT    NOT NULL DEFAULT '',
    at           INTEGER NOT NULL,
    kind         TEXT    NOT NULL,
    item_id      INTEGER NOT NULL,
    variant      TEXT    NOT NULL DEFAULT '',
    units        INTEGER NOT NULL,
    cost         INTEGER NOT NULL,
    profit       INTEGER NOT NULL,
    revenue      INTEGER,
    found_at     INTEGER,
    market       TEXT,
    why          TEXT,
    PRIMARY KEY (character_id, at, kind, item_id, variant)
) WITHOUT ROWID;
"#,
    // 21 — what the game client itself said of an item, as the addon read
    // it in game: one row a fact, `fact` 'binding' (`value` the client's
    // bindType: 0 none, 1 when picked up, 2 when equipped, 3 when used,
    // 4 a quest item), 'stack' (how many make a stack) or 'disenchant'
    // (0: its tooltip says it cannot be disenchanted; 1: a later client's
    // says it can be), with the client build number it was read under
    // (NULL: not known) and when it came. Read over the catalogues' word
    // (`Store::items`); a fact of an older build never replaces a newer one.
    r#"
CREATE TABLE game_fact (
    item_id INTEGER NOT NULL,
    fact    TEXT    NOT NULL,
    value   INTEGER NOT NULL,
    build   INTEGER,
    seen_at INTEGER NOT NULL,
    PRIMARY KEY (item_id, fact)
) WITHOUT ROWID;
"#,
    // 22 — the items' names in the player's language: Italian, German,
    // French and Spanish (`lang` it, de, fr, es), from the published market
    // data's index (docs/MARKET-DATA.md). English stays in `items.name`;
    // an item with no row in a language is shown and searched in English.
    r#"
CREATE TABLE item_name (
    item_id    INTEGER NOT NULL,
    lang       TEXT    NOT NULL,
    name       TEXT    NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (item_id, lang)
) WITHOUT ROWID;
"#,
    // The character's level when a farming session began and whether it was
    // in a group (NULL: a session of before the addon noted them).
    r#"
ALTER TABLE farm_session ADD COLUMN level INTEGER;
ALTER TABLE farm_session ADD COLUMN in_group INTEGER;
"#,
];

/// The migration (1-based) after which no name of another player is kept:
/// before its SQL runs, the invoices keyed with those names get ids
/// without them ([`crate::Store`]'s migration does it).
pub const NO_NAMES: usize = 11;

/// The migration (1-based) that made the `service` table. It changed in
/// place in 0.12.1 (the service's id, the items given as a tip): a
/// database 0.12.0 made with the earlier table gets the table rebuilt
/// when it opens ([`crate::Store`]'s migration does it).
pub const SERVICES: usize = 19;

/// The `service` table's statement, as migration [`SERVICES`] makes it.
pub fn service_table_sql() -> &'static str {
    let sql = MIGRATIONS[SERVICES - 1];
    let start = sql.find("CREATE TABLE service (").expect("migration 19 makes the service table");
    let end = start + sql[start..].find(") WITHOUT ROWID;").expect("the service table ends") + ") WITHOUT ROWID;".len();
    &sql[start..end]
}
