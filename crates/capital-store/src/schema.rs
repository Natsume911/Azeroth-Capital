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
];
