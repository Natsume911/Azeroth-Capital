//! Money in copper, with formatting and parsing in the `12g 34s 56c` notation.

/// An amount of money in copper (1 gold = 100 silver = 10 000 copper).
/// Signed so that costs, losses and ledger debits can be represented.
pub type Copper = i64;

pub const COPPER_PER_SILVER: Copper = 100;
pub const COPPER_PER_GOLD: Copper = 10_000;

/// Formats copper as `12g 34s 56c`, omitting leading zero units
/// (`34s 5c`, `7c`) and using a leading `-` for negative amounts.
pub fn format_money(amount: Copper) -> String {
    let sign = if amount < 0 { "-" } else { "" };
    let a = amount.unsigned_abs();
    let g = a / COPPER_PER_GOLD as u64;
    let s = (a / COPPER_PER_SILVER as u64) % 100;
    let c = a % 100;
    if g > 0 {
        format!("{sign}{}g {s:02}s {c:02}c", group_thousands(g))
    } else if s > 0 {
        format!("{sign}{s}s {c:02}c")
    } else {
        format!("{sign}{c}c")
    }
}

/// Copper as the game writes amounts and the addon says them (`ns.Coins`):
/// `35c`, `50s`, `19s 11c`, `1g 20s` (no copper beside gold), never signed.
pub fn format_coins(amount: Copper) -> String {
    let a = amount.unsigned_abs();
    let (g, s, c) = (a / 10_000, (a / 100) % 100, a % 100);
    match (g, s) {
        (0, 0) => format!("{c}c"),
        (0, s) if c == 0 => format!("{s}s"),
        (0, s) => format!("{s}s {c}c"),
        (g, 0) => format!("{g}g"),
        (g, s) => format!("{g}g {s}s"),
    }
}

/// Formats copper as gold with two decimals (`1 234.56g`), the compact form
/// used in tables and charts.
pub fn format_gold_compact(amount: Copper) -> String {
    let sign = if amount < 0 { "-" } else { "" };
    let a = amount.unsigned_abs();
    let g = a / COPPER_PER_GOLD as u64;
    let frac = (a % COPPER_PER_GOLD as u64) / 100;
    format!("{sign}{}.{frac:02}g", group_thousands(g))
}

fn group_thousands(n: u64) -> String {
    let digits = n.to_string();
    let mut out = String::with_capacity(digits.len() + digits.len() / 3);
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push('\u{202F}'); // narrow no-break space, locale neutral
        }
        out.push(ch);
    }
    out
}

/// Parses user input into copper.
///
/// Accepted forms: `12g 34s 56c`, `12g`, `34s`, `5c`, `12.5g` (decimal gold),
/// `12,5g` (Italian decimal comma) and a number with no coin, which is gold:
/// a player who types `250` means 250g. What the apps write reads back: spaces of any kind between digits group
/// them, and so does a separator followed by exactly three digits
/// (`1,234g` and `1.234g` are 1 234 gold).
/// Returns `None` for anything ambiguous, negative or overflowing. The
/// window reads the same (desktop/src/format.ts `parseMoney`): the table
/// both are checked on is fixtures/money.tsv.
pub fn parse_money(input: &str) -> Option<Copper> {
    let s: String = input.to_lowercase().chars().filter(|c| !c.is_whitespace()).collect();
    if s.chars().all(|c| c.is_ascii_digit() || matches!(c, '.' | ',')) {
        return parse_units(&s, COPPER_PER_GOLD);
    }
    let mut total: Copper = 0;
    let mut number = String::new();
    let mut seen_unit = [false; 3];
    for ch in s.chars() {
        let (idx, factor) = match ch {
            '0'..='9' | '.' | ',' => {
                number.push(ch);
                continue;
            }
            'g' => (0, COPPER_PER_GOLD),
            's' => (1, COPPER_PER_SILVER),
            'c' => (2, 1),
            _ => return None,
        };
        if std::mem::replace(&mut seen_unit[idx], true) {
            return None;
        }
        total = total.checked_add(parse_units(&number, factor)?)?;
        number.clear();
    }
    // (Digits left without a unit: `12g 5`.)
    (number.is_empty() && seen_unit.contains(&true)).then_some(total)
}

/// A typed number of units worth `factor` copper each. The last separator is
/// the decimal point when it differs from the others or no three digits
/// follow it; every other one groups thousands. (`0.125` is not a grouped
/// number: none begins with a zero.)
fn parse_units(number: &str, factor: Copper) -> Option<Copper> {
    let mut groups: Vec<&str> = number.split(['.', ',']).collect();
    let separators: Vec<char> = number.chars().filter(|c| !c.is_ascii_digit()).collect();
    let last = groups.last().copied().unwrap_or("");
    let point = match separators.as_slice() {
        [] => false,
        [_] => last.len() != 3 || matches!(groups[0], "" | "0"),
        [first, .., end] => first != end,
    };
    let decimals = if point { groups.pop().unwrap_or("") } else { "" };
    if point && decimals.is_empty() {
        return None;
    }
    let grouped = &separators[..groups.len() - 1];
    let thousands = grouped.is_empty() || ((1..=3).contains(&groups[0].len()) && !groups[0].starts_with('0') && groups[1..].iter().all(|g| g.len() == 3) && grouped.iter().all(|c| *c == grouped[0]));
    if !thousands {
        return None;
    }
    let whole = groups.concat();
    let whole: Copper = if whole.is_empty() && point { 0 } else { whole.parse().ok()? };
    let part = if point { (format!("0.{decimals}").parse::<f64>().ok()? * factor as f64).round() as Copper } else { 0 };
    whole.checked_mul(factor)?.checked_add(part)
}

/// `amount × bps / 10 000`, rounded down. Used for auction house cuts and
/// deposits, which the game truncates to whole copper. Held within the
/// range of copper (a deposit rate over 100 % of a huge amount wrapped
/// around to a negative deposit).
pub fn apply_bps(amount: Copper, bps: u32) -> Copper {
    ((amount as i128 * bps as i128) / 10_000).clamp(Copper::MIN as i128, Copper::MAX as i128) as Copper
}

/// Multiplies a unit price by a quantity, saturating instead of overflowing.
pub fn times(unit: Copper, quantity: u64) -> Copper {
    let q = Copper::try_from(quantity).unwrap_or(Copper::MAX);
    unit.saturating_mul(q)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_money() {
        assert_eq!(format_money(123_456), "12g 34s 56c");
        assert_eq!(format_money(3_405), "34s 05c");
        assert_eq!(format_money(7), "7c");
        assert_eq!(format_money(0), "0c");
        assert_eq!(format_money(-31), "-31c");
        assert_eq!(format_money(12_345_670_000), "1\u{202F}234\u{202F}567g 00s 00c");
    }

    #[test]
    fn formats_coins_as_the_addon() {
        assert_eq!(format_coins(1_911), "19s 11c");
        assert_eq!(format_coins(29), "29c");
        assert_eq!(format_coins(5_000), "50s");
        assert_eq!(format_coins(12_045), "1g 20s");
        assert_eq!(format_coins(30_099), "3g");
        assert_eq!(format_coins(0), "0c");
    }

    #[test]
    fn formats_compact() {
        assert_eq!(format_gold_compact(123_456), "12.34g");
        assert_eq!(format_gold_compact(-5_000), "-0.50g");
    }

    #[test]
    fn parses_money() {
        assert_eq!(parse_money("12g 34s 56c"), Some(123_456));
        assert_eq!(parse_money("12G"), Some(120_000));
        assert_eq!(parse_money("1.5g"), Some(15_000));
        assert_eq!(parse_money("1,5g"), Some(15_000));
        assert_eq!(parse_money("34s5c"), Some(3_405));
        assert_eq!(parse_money("250"), Some(2_500_000));
        assert_eq!(parse_money("1,5"), Some(15_000));
        assert_eq!(parse_money(""), None);
        assert_eq!(parse_money("12x"), None);
        assert_eq!(parse_money("1g 2g"), None);
        assert_eq!(parse_money("12"), Some(120_000));
        assert_eq!(parse_money("g"), None);
        assert_eq!(parse_money("-5g"), None);
    }

    /// The same table as the window's `parseMoney` (desktop-start-check.ts).
    #[test]
    fn parses_the_table_shared_with_the_window() {
        let mut lines = 0;
        for line in include_str!("../../../fixtures/money.tsv").lines().filter(|l| !l.starts_with('#')) {
            let (typed, copper) = line.split_once('\t').expect("an amount, a tab, its copper");
            let typed = typed.replace('~', "\u{A0}").replace('·', "\u{202F}");
            assert_eq!(parse_money(&typed), copper.parse().ok(), "{typed:?}");
            lines += 1;
        }
        assert!(lines > 40);
    }

    #[test]
    fn applies_basis_points() {
        assert_eq!(apply_bps(10_000, 500), 500);
        assert_eq!(apply_bps(199, 500), 9);
        assert_eq!(apply_bps(10_000, 1_500), 1_500);
        assert_eq!(times(5, u64::MAX), Copper::MAX);
        // A rate over 100 % of the largest amount stays the largest amount.
        assert_eq!(apply_bps(Copper::MAX, 30_000), Copper::MAX);
        assert_eq!(apply_bps(Copper::MIN, 30_000), Copper::MIN);
    }
}
