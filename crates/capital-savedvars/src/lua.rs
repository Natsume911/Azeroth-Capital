//! A small, strict parser for the subset of Lua that World of Warcraft
//! writes into SavedVariables files:
//!
//! ```lua
//! AzerothCapitalDB = {
//!     ["schema"] = 2,
//!     ["characters"] = {
//!         ["Player-1-0001"] = { ["name"] = "Liraen", ["money"] = 30000 },
//!     },
//!     "positional", -- [1]
//! }
//! ```
//!
//! The file is **never executed**: only literals (nil, booleans, numbers,
//! strings, table constructors) and top-level `name = value` assignments
//! are accepted. Anything else — function calls, operators, references to
//! other variables — is a parse error. Nesting depth and input size are
//! bounded, so a malicious or corrupted file cannot exhaust memory or the
//! stack.

use std::collections::BTreeMap;
use std::fmt;

/// Maximum accepted input, in bytes.
pub const MAX_INPUT: usize = 64 * 1024 * 1024;
/// Maximum table nesting depth.
pub const MAX_DEPTH: usize = 64;

#[derive(Clone, Debug, PartialEq)]
pub enum LuaValue {
    Nil,
    Bool(bool),
    Number(f64),
    String(String),
    Table(LuaTable),
}

#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum LuaKey {
    Int(i64),
    Str(String),
    Bool(bool),
}

impl fmt::Display for LuaKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            LuaKey::Int(i) => write!(f, "{i}"),
            LuaKey::Str(s) => f.write_str(s),
            LuaKey::Bool(b) => write!(f, "{b}"),
        }
    }
}

/// A Lua table. Entries are kept in key order; nil values are dropped, as
/// Lua does.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct LuaTable {
    pub entries: BTreeMap<LuaKey, LuaValue>,
}

impl LuaTable {
    pub fn get(&self, key: &str) -> Option<&LuaValue> {
        self.entries.get(&LuaKey::Str(key.to_string()))
    }

    pub fn get_index(&self, i: i64) -> Option<&LuaValue> {
        self.entries.get(&LuaKey::Int(i))
    }

    /// True when the keys are exactly 1..=n.
    pub fn is_sequence(&self) -> bool {
        self.entries.keys().enumerate().all(|(i, k)| *k == LuaKey::Int(i as i64 + 1))
    }

    pub fn len(&self) -> usize {
        self.entries.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

impl LuaValue {
    pub fn as_str(&self) -> Option<&str> {
        match self {
            LuaValue::String(s) => Some(s),
            _ => None,
        }
    }

    pub fn as_f64(&self) -> Option<f64> {
        match self {
            LuaValue::Number(n) => Some(*n),
            LuaValue::String(s) => s.trim().parse().ok(),
            _ => None,
        }
    }

    /// Integer value, if the number is integral and fits in i64.
    pub fn as_i64(&self) -> Option<i64> {
        let n = self.as_f64()?;
        (n.is_finite() && n.fract() == 0.0 && n.abs() < 9.0e15).then_some(n as i64)
    }

    pub fn as_bool(&self) -> Option<bool> {
        match self {
            LuaValue::Bool(b) => Some(*b),
            LuaValue::Number(n) => Some(*n != 0.0),
            _ => None,
        }
    }

    pub fn as_table(&self) -> Option<&LuaTable> {
        match self {
            LuaValue::Table(t) => Some(t),
            _ => None,
        }
    }

    /// Converts to JSON: sequences become arrays, other tables objects with
    /// string keys. Non-finite numbers become `null`.
    pub fn to_json(&self) -> serde_json::Value {
        use serde_json::Value;
        match self {
            LuaValue::Nil => Value::Null,
            LuaValue::Bool(b) => Value::Bool(*b),
            LuaValue::Number(n) => {
                if n.fract() == 0.0 && n.abs() < 9.0e15 {
                    Value::from(*n as i64)
                } else {
                    serde_json::Number::from_f64(*n).map(Value::Number).unwrap_or(Value::Null)
                }
            }
            LuaValue::String(s) => Value::String(s.clone()),
            LuaValue::Table(t) => {
                if !t.is_empty() && t.is_sequence() {
                    Value::Array(t.entries.values().map(|v| v.to_json()).collect())
                } else {
                    Value::Object(t.entries.iter().map(|(k, v)| (k.to_string(), v.to_json())).collect())
                }
            }
        }
    }
}

#[derive(Debug, thiserror::Error, PartialEq)]
#[error("SavedVariables parse error at line {line}, column {column}: {message}")]
pub struct ParseError {
    pub line: usize,
    pub column: usize,
    pub message: String,
}

/// Parses a whole SavedVariables file into its top-level assignments.
pub fn parse_file(input: &str) -> Result<BTreeMap<String, LuaValue>, ParseError> {
    if input.len() > MAX_INPUT {
        return Err(ParseError { line: 1, column: 1, message: format!("file larger than {MAX_INPUT} bytes") });
    }
    let mut p = Parser { src: input.as_bytes(), pos: 0, depth: 0 };
    let mut vars = BTreeMap::new();
    loop {
        p.skip_ws()?;
        if p.eof() {
            break;
        }
        let name = p.identifier()?;
        p.skip_ws()?;
        p.expect(b'=')?;
        let value = p.value()?;
        if value != LuaValue::Nil {
            vars.insert(name, value);
        } else {
            vars.remove(&name);
        }
        p.skip_ws()?;
        if p.peek() == Some(b';') {
            p.pos += 1;
        }
    }
    Ok(vars)
}

/// Parses a single Lua value literal.
pub fn parse_value(input: &str) -> Result<LuaValue, ParseError> {
    let mut p = Parser { src: input.as_bytes(), pos: 0, depth: 0 };
    let v = p.value()?;
    p.skip_ws()?;
    if !p.eof() {
        return Err(p.error("unexpected trailing input"));
    }
    Ok(v)
}

struct Parser<'a> {
    src: &'a [u8],
    pos: usize,
    depth: usize,
}

impl<'a> Parser<'a> {
    fn eof(&self) -> bool {
        self.pos >= self.src.len()
    }

    fn peek(&self) -> Option<u8> {
        self.src.get(self.pos).copied()
    }

    fn peek_at(&self, offset: usize) -> Option<u8> {
        self.src.get(self.pos + offset).copied()
    }

    fn error(&self, message: impl Into<String>) -> ParseError {
        let consumed = &self.src[..self.pos.min(self.src.len())];
        let line = consumed.iter().filter(|b| **b == b'\n').count() + 1;
        let column = consumed.iter().rev().take_while(|b| **b != b'\n').count() + 1;
        // (What was found is quoted: a word or number may be of any length.)
        ParseError { line, column, message: message.into().chars().take(200).collect() }
    }

    fn expect(&mut self, b: u8) -> Result<(), ParseError> {
        if self.peek() == Some(b) {
            self.pos += 1;
            Ok(())
        } else {
            Err(self.error(format!("expected `{}`", b as char)))
        }
    }

    fn skip_ws(&mut self) -> Result<(), ParseError> {
        loop {
            match self.peek() {
                Some(b' ' | b'\t' | b'\r' | b'\n') => self.pos += 1,
                Some(0xEF) if self.pos == 0 && self.src.starts_with(&[0xEF, 0xBB, 0xBF]) => self.pos += 3,
                Some(b'-') if self.peek_at(1) == Some(b'-') => {
                    self.pos += 2;
                    if self.peek() == Some(b'[') {
                        if let Some(level) = self.long_bracket_level() {
                            self.long_string_body(level)?;
                            continue;
                        }
                    }
                    while let Some(c) = self.peek() {
                        if c == b'\n' {
                            break;
                        }
                        self.pos += 1;
                    }
                }
                _ => return Ok(()),
            }
        }
    }

    fn identifier(&mut self) -> Result<String, ParseError> {
        let start = self.pos;
        match self.peek() {
            Some(c) if c.is_ascii_alphabetic() || c == b'_' => self.pos += 1,
            _ => return Err(self.error("expected a variable name")),
        }
        while let Some(c) = self.peek() {
            if c.is_ascii_alphanumeric() || c == b'_' {
                self.pos += 1;
            } else {
                break;
            }
        }
        Ok(String::from_utf8_lossy(&self.src[start..self.pos]).into_owned())
    }

    fn value(&mut self) -> Result<LuaValue, ParseError> {
        self.skip_ws()?;
        match self.peek() {
            None => Err(self.error("unexpected end of file")),
            Some(b'{') => self.table(),
            Some(b'"' | b'\'') => Ok(LuaValue::String(self.quoted_string()?)),
            Some(b'[') => {
                let level = self.long_bracket_level().ok_or_else(|| self.error("unexpected `[`"))?;
                Ok(LuaValue::String(self.long_string_body(level)?))
            }
            Some(b'-' | b'.' | b'0'..=b'9') => Ok(LuaValue::Number(self.number()?)),
            Some(c) if c.is_ascii_alphabetic() || c == b'_' => {
                let start = self.pos;
                let word = self.identifier()?;
                match word.as_str() {
                    "nil" => Ok(LuaValue::Nil),
                    "true" => Ok(LuaValue::Bool(true)),
                    "false" => Ok(LuaValue::Bool(false)),
                    _ => {
                        self.pos = start;
                        Err(self.error(format!("only literals are allowed, found `{word}`")))
                    }
                }
            }
            Some(c) => Err(self.error(format!("unexpected character `{}`", c as char))),
        }
    }

    fn table(&mut self) -> Result<LuaValue, ParseError> {
        self.expect(b'{')?;
        self.depth += 1;
        if self.depth > MAX_DEPTH {
            return Err(self.error("tables nested too deeply"));
        }
        let mut table = LuaTable::default();
        let mut next_index: i64 = 1;
        loop {
            self.skip_ws()?;
            match self.peek() {
                None => return Err(self.error("unterminated table")),
                Some(b'}') => {
                    self.pos += 1;
                    break;
                }
                Some(b'[') if !matches!(self.peek_at(1), Some(b'[' | b'=')) => {
                    self.pos += 1;
                    let key = self.value()?;
                    self.skip_ws()?;
                    self.expect(b']')?;
                    self.skip_ws()?;
                    self.expect(b'=')?;
                    let v = self.value()?;
                    let key = match key {
                        LuaValue::String(s) => LuaKey::Str(s),
                        LuaValue::Bool(b) => LuaKey::Bool(b),
                        LuaValue::Number(n) if n.fract() == 0.0 && n.abs() < 9.0e15 => LuaKey::Int(n as i64),
                        LuaValue::Number(n) => LuaKey::Str(n.to_string()),
                        _ => return Err(self.error("invalid table key")),
                    };
                    if v != LuaValue::Nil {
                        table.entries.insert(key, v);
                    }
                }
                Some(c) if (c.is_ascii_alphabetic() || c == b'_') && self.is_name_assignment() => {
                    let name = self.identifier()?;
                    self.skip_ws()?;
                    self.expect(b'=')?;
                    let v = self.value()?;
                    if v != LuaValue::Nil {
                        table.entries.insert(LuaKey::Str(name), v);
                    }
                }
                Some(_) => {
                    let v = self.value()?;
                    if v != LuaValue::Nil {
                        table.entries.insert(LuaKey::Int(next_index), v);
                    }
                    next_index += 1;
                }
            }
            self.skip_ws()?;
            match self.peek() {
                Some(b',' | b';') => self.pos += 1,
                Some(b'}') => {}
                None => return Err(self.error("unterminated table")),
                Some(c) => return Err(self.error(format!("expected `,` or `}}`, found `{}`", c as char))),
            }
        }
        self.depth -= 1;
        Ok(LuaValue::Table(table))
    }

    /// Looks ahead for `name =` (but not `name ==`).
    fn is_name_assignment(&self) -> bool {
        let mut i = self.pos;
        while i < self.src.len() && (self.src[i].is_ascii_alphanumeric() || self.src[i] == b'_') {
            i += 1;
        }
        while i < self.src.len() && matches!(self.src[i], b' ' | b'\t' | b'\r' | b'\n') {
            i += 1;
        }
        i < self.src.len() && self.src[i] == b'=' && self.src.get(i + 1) != Some(&b'=')
    }

    fn number(&mut self) -> Result<f64, ParseError> {
        let start = self.pos;
        let negative = if self.peek() == Some(b'-') {
            self.pos += 1;
            true
        } else {
            false
        };
        if self.peek() == Some(b'0') && matches!(self.peek_at(1), Some(b'x' | b'X')) {
            self.pos += 2;
            let hs = self.pos;
            while matches!(self.peek(), Some(c) if c.is_ascii_hexdigit()) {
                self.pos += 1;
            }
            let digits = std::str::from_utf8(&self.src[hs..self.pos]).unwrap_or("");
            let v = u64::from_str_radix(digits, 16).map_err(|_| self.error("invalid hexadecimal number"))? as f64;
            return Ok(if negative { -v } else { v });
        }
        while let Some(c) = self.peek() {
            let exp_sign = (c == b'+' || c == b'-') && matches!(self.src.get(self.pos - 1), Some(b'e' | b'E'));
            if c.is_ascii_digit() || c == b'.' || c == b'e' || c == b'E' || exp_sign {
                self.pos += 1;
            } else {
                break;
            }
        }
        let text = std::str::from_utf8(&self.src[start..self.pos]).unwrap_or("");
        text.parse::<f64>().map_err(|_| self.error(format!("invalid number `{text}`")))
    }

    fn quoted_string(&mut self) -> Result<String, ParseError> {
        let quote = self.peek().expect("caller checked");
        self.pos += 1;
        let mut out: Vec<u8> = Vec::new();
        loop {
            let Some(c) = self.peek() else { return Err(self.error("unterminated string")) };
            self.pos += 1;
            match c {
                b'\\' => {
                    let Some(e) = self.peek() else { return Err(self.error("unterminated escape")) };
                    self.pos += 1;
                    match e {
                        b'n' => out.push(b'\n'),
                        b't' => out.push(b'\t'),
                        b'r' => out.push(b'\r'),
                        b'a' => out.push(7),
                        b'b' => out.push(8),
                        b'f' => out.push(12),
                        b'v' => out.push(11),
                        b'\\' | b'"' | b'\'' => out.push(e),
                        b'\n' => out.push(b'\n'),
                        b'0'..=b'9' => {
                            let mut v: u32 = (e - b'0') as u32;
                            for _ in 0..2 {
                                match self.peek() {
                                    Some(d @ b'0'..=b'9') => {
                                        v = v * 10 + (d - b'0') as u32;
                                        self.pos += 1;
                                    }
                                    _ => break,
                                }
                            }
                            if v > 255 {
                                return Err(self.error("decimal escape out of range"));
                            }
                            out.push(v as u8);
                        }
                        other => return Err(self.error(format!("invalid escape `\\{}`", other as char))),
                    }
                }
                b'\n' => return Err(self.error("newline in string")),
                c if c == quote => break,
                c => out.push(c),
            }
        }
        Ok(String::from_utf8_lossy(&out).into_owned())
    }

    /// At `[`, returns the level of a long bracket (`[[` = 0, `[==[` = 2).
    fn long_bracket_level(&self) -> Option<usize> {
        if self.peek() != Some(b'[') {
            return None;
        }
        let mut i = 1;
        while self.peek_at(i) == Some(b'=') {
            i += 1;
        }
        (self.peek_at(i) == Some(b'[')).then_some(i - 1)
    }

    fn long_string_body(&mut self, level: usize) -> Result<String, ParseError> {
        self.pos += level + 2;
        if self.peek() == Some(b'\r') {
            self.pos += 1;
        }
        if self.peek() == Some(b'\n') {
            self.pos += 1;
        }
        let start = self.pos;
        while self.pos < self.src.len() {
            if self.src[self.pos] == b']' {
                let mut j = 1;
                while self.peek_at(j) == Some(b'=') {
                    j += 1;
                }
                if j - 1 == level && self.peek_at(j) == Some(b']') {
                    let s = String::from_utf8_lossy(&self.src[start..self.pos]).into_owned();
                    self.pos += j + 1;
                    return Ok(s);
                }
            }
            self.pos += 1;
        }
        Err(self.error("unterminated long string"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_wow_style_file() {
        let src = r#"
AzerothCapitalDB = {
	["schema"] = 2,
	["money"] = 1234567,
	["ratio"] = 0.25,
	["big"] = 1.5e+15,
	["neg"] = -42,
	["flag"] = true,
	["none"] = nil,
	["name"] = "Vael\"thira\\",
	["list"] = {
		"a", -- [1]
		"b", -- [2]
	},
	[12360] = {
		count = 3,
	},
}
OtherVar = nil
Third = "x";
"#;
        let vars = parse_file(src).unwrap();
        assert_eq!(vars.len(), 2);
        let db = vars["AzerothCapitalDB"].as_table().unwrap();
        assert_eq!(db.get("schema").unwrap().as_i64(), Some(2));
        assert_eq!(db.get("ratio").unwrap().as_f64(), Some(0.25));
        assert_eq!(db.get("big").unwrap().as_i64(), Some(1_500_000_000_000_000));
        assert_eq!(db.get("neg").unwrap().as_i64(), Some(-42));
        assert_eq!(db.get("flag").unwrap().as_bool(), Some(true));
        assert!(db.get("none").is_none());
        assert_eq!(db.get("name").unwrap().as_str(), Some("Vael\"thira\\"));
        let list = db.get("list").unwrap().as_table().unwrap();
        assert!(list.is_sequence());
        assert_eq!(list.get_index(2).unwrap().as_str(), Some("b"));
        let inner = db.get_index(12360).unwrap().as_table().unwrap();
        assert_eq!(inner.get("count").unwrap().as_i64(), Some(3));
    }

    #[test]
    fn rejects_code() {
        assert!(parse_file("X = os.execute('rm -rf /')").is_err());
        assert!(parse_file("X = { y = z }").is_err());
        assert!(parse_file("X = 1 + 2").is_err());
        assert!(parse_file("X = {").is_err());
        assert!(parse_file("X = \"unterminated").is_err());
        assert!(parse_file("function f() end").is_err());
    }

    #[test]
    fn depth_is_bounded() {
        let deep = format!("X = {}{}", "{".repeat(MAX_DEPTH + 5), "}".repeat(MAX_DEPTH + 5));
        let err = parse_file(&deep).unwrap_err();
        assert!(err.message.contains("deeply"));
    }

    #[test]
    fn strings_and_comments() {
        let v = parse_value(r#"{ 'single', [[long
string]], [==[with ]] inside]==], "\65\066\n" --[[ block
comment ]] }"#)
        .unwrap();
        let t = v.as_table().unwrap();
        assert_eq!(t.get_index(1).unwrap().as_str(), Some("single"));
        assert_eq!(t.get_index(2).unwrap().as_str(), Some("long\nstring"));
        assert_eq!(t.get_index(3).unwrap().as_str(), Some("with ]] inside"));
        assert_eq!(t.get_index(4).unwrap().as_str(), Some("AB\n"));
    }

    #[test]
    fn json_conversion() {
        let v = parse_value(r#"{ a = { 1, 2, 3 }, b = { [1] = "x", [3] = "y" }, c = {} }"#).unwrap();
        let j = v.to_json();
        assert_eq!(j["a"], serde_json::json!([1, 2, 3]));
        assert_eq!(j["b"], serde_json::json!({"1": "x", "3": "y"}));
        assert_eq!(j["c"], serde_json::json!({}));
    }

    #[test]
    fn error_positions() {
        let err = parse_file("A = 1\nB = @").unwrap_err();
        assert_eq!(err.line, 2);
        assert_eq!(err.column, 5);
        // What was found is quoted, cut: the message is shown whole.
        for text in ["a".repeat(100_000), format!("1{}", "e".repeat(100_000))] {
            let err = parse_file(&format!("A = {text}")).unwrap_err();
            assert!(err.message.chars().count() <= 200, "{} characters", err.message.len());
        }
    }
}
