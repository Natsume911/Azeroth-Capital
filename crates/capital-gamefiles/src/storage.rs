//! The game's local storage under `World of Warcraft/Data`, read only.

use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

use crate::{blte, format_error, u16_be, u16_le, u32_be, u32_le, Error, Result};

/// Largest stored file read at once (the encoding and root tables are the
/// big ones: tens of megabytes).
const MAX_FILE: usize = 512 << 20;
/// Largest text file read (`.build.info`, a build configuration).
const MAX_TEXT: u64 = 1 << 20;
/// Largest index file read.
const MAX_INDEX: u64 = 256 << 20;

#[derive(Clone, Copy, Debug)]
struct Entry {
    key: [u8; 9],
    archive: u32,
    offset: u64,
    size: u32,
}

pub struct Storage {
    data: PathBuf,
    product: String,
    version: String,
    /// The newest index file of each of the sixteen buckets.
    index_files: Vec<Option<PathBuf>>,
    buckets: Vec<Option<Vec<Entry>>>,
    encoding: Encoding,
    root_ckey: [u8; 16],
}

impl std::fmt::Debug for Storage {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Storage").field("product", &self.product).field("version", &self.version).finish()
    }
}

fn io(what: &str, path: &Path, e: std::io::Error) -> Error {
    Error::Io(format!("{what} ({}): {e}", path.display()))
}

fn read_capped(path: &Path, cap: u64, what: &str) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    File::open(path).and_then(|f| f.take(cap + 1).read_to_end(&mut out)).map_err(|e| io(what, path, e))?;
    if out.len() as u64 > cap {
        return Err(Error::Format(format!("{what}: larger than expected")));
    }
    Ok(out)
}

fn hex(s: &str) -> Option<Vec<u8>> {
    let s = s.trim();
    if s.len() % 2 != 0 || !s.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).ok()).collect()
}

fn key16(s: &str) -> Option<[u8; 16]> {
    hex(s).and_then(|v| <[u8; 16]>::try_from(v).ok())
}

/// The game's pipe-separated tables (`.build.info`, `.flavor.info`): the
/// header names each column `Name!TYPE:size`.
pub(crate) fn bpsv(text: &str) -> Vec<HashMap<String, String>> {
    let mut lines = text.lines().map(str::trim_end).filter(|l| !l.is_empty() && !l.starts_with("##"));
    let Some(head) = lines.next() else { return Vec::new() };
    let names: Vec<String> = head.split('|').map(|c| c.split('!').next().unwrap_or("").trim().to_string()).collect();
    lines.map(|l| names.iter().cloned().zip(l.split('|').map(|v| v.trim().to_string())).collect()).collect()
}

/// `key = value` lines of a build configuration.
fn config(text: &str) -> HashMap<String, String> {
    text.lines()
        .filter(|l| !l.trim_start().starts_with('#'))
        .filter_map(|l| l.split_once('='))
        .map(|(k, v)| (k.trim().to_string(), v.trim().to_string()))
        .collect()
}

/// The bucket an encoded key's index entry is kept in.
fn bucket_of(key: &[u8]) -> usize {
    let x = key.iter().take(9).fold(0u8, |a, b| a ^ b);
    ((x & 0x0f) ^ (x >> 4)) as usize
}

impl Storage {
    /// Opens the storage of the game installed at `game_root` (the folder
    /// that holds `.build.info`, `Data` and `_forever_`), for the product
    /// of the flavour folder `flavour` (`_forever_`).
    pub fn open(game_root: &Path, flavour: &str) -> Result<Storage> {
        let (product, version, build_key) = Self::build(game_root, flavour)?;
        let data = game_root.join("Data");
        let cfg_path = data.join("config").join(&build_key[0..2]).join(&build_key[2..4]).join(&build_key);
        let cfg = config(&String::from_utf8_lossy(&read_capped(&cfg_path, MAX_TEXT, "build configuration")?));
        let root_ckey = cfg.get("root").and_then(|v| key16(v.split_whitespace().next().unwrap_or(""))).ok_or_else(|| format_error("build configuration: no root"))?;
        let encoding_ekey = cfg
            .get("encoding")
            .and_then(|v| v.split_whitespace().nth(1))
            .and_then(key16)
            .ok_or_else(|| format_error("build configuration: no encoding key"))?;

        let mut storage = Storage {
            data: data.join("data"),
            product,
            version,
            index_files: vec![None; 16],
            buckets: vec![None; 16],
            encoding: Encoding::default(),
            root_ckey,
        };
        storage.find_index_files()?;
        let encoding = storage.read_ekey(&encoding_ekey).map_err(|e| Error::Format(format!("encoding table: {e}")))?;
        storage.encoding = Encoding::parse(encoding)?;
        Ok(storage)
    }

    /// The product, version and build key of the flavour's build, from
    /// `.build.info` alone (cheap: a cache keyed by version needs no more).
    pub fn build(game_root: &Path, flavour: &str) -> Result<(String, String, String)> {
        let info_path = game_root.join(".build.info");
        if !info_path.is_file() {
            return Err(Error::NotFound(format!("{} has no .build.info: choose the World of Warcraft folder", game_root.display())));
        }
        let rows = bpsv(&String::from_utf8_lossy(&read_capped(&info_path, MAX_TEXT, ".build.info")?));
        // The flavour folder names its product (`.flavor.info`).
        let wanted = std::fs::read(game_root.join(flavour).join(".flavor.info"))
            .ok()
            .and_then(|t| bpsv(&String::from_utf8_lossy(&t)).into_iter().next())
            .and_then(|row| row.into_values().next())
            .filter(|p| !p.is_empty());
        let products: Vec<&str> = rows.iter().filter_map(|r| r.get("Product").map(String::as_str)).collect();
        let row = match &wanted {
            Some(p) => rows.iter().find(|r| r.get("Product") == Some(p)),
            None => None,
        }
        .or_else(|| (rows.len() == 1).then(|| &rows[0]))
        .or_else(|| {
            let mut f = rows.iter().filter(|r| r.get("Product").is_some_and(|p| p.starts_with("wowf")));
            match (f.next(), f.next()) {
                (Some(r), None) => Some(r),
                _ => None,
            }
        })
        .ok_or_else(|| Error::NotFound(format!("no build for {} in .build.info (products: {})", wanted.as_deref().unwrap_or(flavour), products.join(", "))))?;
        let product = row.get("Product").cloned().unwrap_or_default();
        let version = row.get("Version").cloned().unwrap_or_default();
        let build_key = row.get("Build Key").map(String::as_str).filter(|k| k.len() == 32 && hex(k).is_some()).ok_or_else(|| format_error(".build.info: no build key"))?.to_ascii_lowercase();
        Ok((product, version, build_key))
    }

    pub fn product(&self) -> &str {
        &self.product
    }

    /// The build's version (`1.60.1.70888`): a cache of images made from
    /// this storage is good until it changes.
    pub fn version(&self) -> &str {
        &self.version
    }

    fn find_index_files(&mut self) -> Result<()> {
        let dir = std::fs::read_dir(&self.data).map_err(|e| io("index folder", &self.data, e))?;
        let mut best: Vec<Option<(u32, PathBuf)>> = vec![None; 16];
        for entry in dir.flatten() {
            let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
            let Some(stem) = name.strip_suffix(".idx") else { continue };
            if stem.len() != 10 || !stem.bytes().all(|b| b.is_ascii_hexdigit()) {
                continue;
            }
            let (Ok(bucket), Ok(version)) = (usize::from_str_radix(&stem[..2], 16), u32::from_str_radix(&stem[2..], 16)) else { continue };
            if bucket < 16 && best[bucket].as_ref().map_or(true, |(v, _)| version > *v) {
                best[bucket] = Some((version, entry.path()));
            }
        }
        if best.iter().all(Option::is_none) {
            return Err(Error::NotFound(format!("no index files in {}", self.data.display())));
        }
        self.index_files = best.into_iter().map(|b| b.map(|(_, p)| p)).collect();
        Ok(())
    }

    fn bucket(&mut self, b: usize) -> Result<&[Entry]> {
        if self.buckets[b].is_none() {
            let entries = match &self.index_files[b] {
                Some(path) => parse_index(&read_capped(path, MAX_INDEX, "index file")?)?,
                None => Vec::new(),
            };
            self.buckets[b] = Some(entries);
        }
        Ok(self.buckets[b].as_deref().unwrap_or(&[]))
    }

    fn find(&mut self, ekey: &[u8; 16]) -> Result<Entry> {
        let mut key = [0u8; 9];
        key.copy_from_slice(&ekey[..9]);
        let first = bucket_of(&key);
        // The bucket the key belongs to, then the others (a storage written
        // by another rule would still be read).
        for b in std::iter::once(first).chain((0..16).filter(|b| *b != first)) {
            let entries = self.bucket(b)?;
            if let Ok(i) = entries.binary_search_by(|e| e.key.cmp(&key)) {
                return Ok(entries[i]);
            }
        }
        Err(Error::NotFound(format!("file {} is not in this installation", hex_string(ekey))))
    }

    /// The decoded bytes of the file with this encoded key.
    fn read_ekey(&mut self, ekey: &[u8; 16]) -> Result<Vec<u8>> {
        let e = self.find(ekey)?;
        let path = self.data.join(format!("data.{:03}", e.archive));
        let size = e.size as usize;
        if !(30..=MAX_FILE).contains(&size) {
            return Err(format_error("stored file size out of range"));
        }
        let mut f = File::open(&path).map_err(|err| io("archive", &path, err))?;
        f.seek(SeekFrom::Start(e.offset)).map_err(|err| io("archive", &path, err))?;
        let mut buf = vec![0u8; size];
        f.read_exact(&mut buf).map_err(|err| io("archive", &path, err))?;
        // Each stored file has a 30-byte header before its BLTE data.
        let body = if buf.get(30..34) == Some(b"BLTE") {
            &buf[30..]
        } else if buf.get(..4) == Some(b"BLTE") {
            &buf[..]
        } else {
            return Err(format_error("stored file is not BLTE"));
        };
        blte::decode(body, MAX_FILE)
    }

    /// The content keys of `fdids`, from the build's root table (one pass).
    pub fn resolve(&mut self, fdids: &[u32]) -> Result<HashMap<u32, [u8; 16]>> {
        let wanted: HashSet<u32> = fdids.iter().copied().collect();
        if wanted.is_empty() {
            return Ok(HashMap::new());
        }
        let root_ekey = self.encoding.ekey_for(&self.root_ckey).ok_or_else(|| format_error("encoding table: the root table is not in it"))?;
        let root = self.read_ekey(&root_ekey).map_err(|e| Error::Format(format!("root table: {e}")))?;
        root::resolve(&root, &wanted)
    }

    /// The decoded bytes of the file with this content key.
    pub fn read_ckey(&mut self, ckey: &[u8; 16]) -> Result<Vec<u8>> {
        let ekey = self.encoding.ekey_for(ckey).ok_or_else(|| Error::NotFound(format!("content {} is not in the encoding table", hex_string(ckey))))?;
        self.read_ekey(&ekey)
    }
}

fn hex_string(k: &[u8]) -> String {
    k.iter().map(|b| format!("{b:02x}")).collect()
}

/// An index file (version 7): a header, then sorted entries of an encoded
/// key's first 9 bytes, a 5-byte big-endian place (archive number in the
/// high bits, offset in the low `bits`) and a 4-byte little-endian size.
fn parse_index(d: &[u8]) -> Result<Vec<Entry>> {
    if d.len() < 40 || u16_le(d, 8) != Some(7) {
        return Err(format_error("index file: unknown version"));
    }
    let (size_len, place_len, key_len, bits) = (d[12] as usize, d[13] as usize, d[14] as usize, d[15] as u32);
    if size_len != 4 || place_len != 5 || key_len != 9 || !(1..=39).contains(&bits) {
        return Err(format_error("index file: unknown layout"));
    }
    let block = u32_le(d, 32).unwrap_or(0) as usize;
    let entries = d.get(40..40usize.saturating_add(block).min(d.len())).unwrap_or(&[]);
    let mask = (1u64 << bits) - 1;
    let mut out: Vec<Entry> = entries
        .chunks_exact(18)
        .map(|c| {
            let mut key = [0u8; 9];
            key.copy_from_slice(&c[..9]);
            let place = c[9..14].iter().fold(0u64, |a, b| (a << 8) | *b as u64);
            Entry { key, archive: (place >> bits) as u32, offset: place & mask, size: u32::from_le_bytes([c[14], c[15], c[16], c[17]]) }
        })
        .filter(|e| e.size > 0)
        .collect();
    out.sort_by_key(|e| e.key);
    out.dedup_by(|a, b| a.key == b.key);
    Ok(out)
}

/// The encoding table: content key → encoded key, in sorted pages.
#[derive(Default)]
struct Encoding {
    data: Vec<u8>,
    ckey_size: usize,
    ekey_size: usize,
    page_size: usize,
    pages: usize,
    index_at: usize,
    pages_at: usize,
}

impl Encoding {
    fn parse(data: Vec<u8>) -> Result<Encoding> {
        if data.len() < 22 || &data[..2] != b"EN" || data[2] != 1 {
            return Err(format_error("encoding table: unknown version"));
        }
        let (ckey_size, ekey_size) = (data[3] as usize, data[4] as usize);
        let page_size = u16_be(&data, 5).unwrap_or(0) as usize * 1024;
        let pages = u32_be(&data, 9).unwrap_or(0) as usize;
        let espec = u32_be(&data, 18).unwrap_or(0) as usize;
        if ckey_size != 16 || ekey_size != 16 || page_size == 0 {
            return Err(format_error("encoding table: unknown layout"));
        }
        let index_at = 22usize.checked_add(espec).ok_or_else(|| format_error("encoding table: out of range"))?;
        let pages_at = index_at.checked_add(pages.saturating_mul(ckey_size + 16)).ok_or_else(|| format_error("encoding table: out of range"))?;
        if pages_at.saturating_add(pages.saturating_mul(page_size)) > data.len() {
            return Err(format_error("encoding table: shorter than its header says"));
        }
        Ok(Encoding { data, ckey_size, ekey_size, page_size, pages, index_at, pages_at })
    }

    fn page_first(&self, p: usize) -> &[u8] {
        let at = self.index_at + p * (self.ckey_size + 16);
        &self.data[at..at + self.ckey_size]
    }

    fn ekey_for(&self, ckey: &[u8; 16]) -> Option<[u8; 16]> {
        if self.pages == 0 {
            return None;
        }
        // The last page whose first key is not after this one.
        let (mut lo, mut hi) = (0usize, self.pages);
        while hi - lo > 1 {
            let mid = (lo + hi) / 2;
            if self.page_first(mid) <= &ckey[..] {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        let page = &self.data[self.pages_at + lo * self.page_size..self.pages_at + (lo + 1) * self.page_size];
        let mut pos = 0;
        while pos + 6 + self.ckey_size <= page.len() {
            let count = page[pos] as usize;
            if count == 0 {
                break;
            }
            let key = &page[pos + 6..pos + 6 + self.ckey_size];
            let first = pos + 6 + self.ckey_size;
            if key == &ckey[..] {
                return page.get(first..first + self.ekey_size).and_then(|k| <[u8; 16]>::try_from(k).ok());
            }
            pos = first + count * self.ekey_size;
        }
        None
    }
}

/// The root table: file numbers to content keys, in blocks that share
/// locale and content flags. Three layouts exist (before 8.2, 8.2 and
/// 10.1.7 on); the one that reads the whole table consistently is used.
pub(crate) mod root {
    use super::*;

    const ENUS: u32 = 0x2;
    const LOW_VIOLENCE: u32 = 0x80;
    const NO_NAMES: u32 = 0x1000_0000;

    #[derive(Clone, Copy, PartialEq)]
    enum Layout {
        Old,
        Manifest { header: usize, v2: bool, named: bool, all_named: bool },
    }

    pub fn resolve(root: &[u8], wanted: &HashSet<u32>) -> Result<HashMap<u32, [u8; 16]>> {
        let mut layouts = Vec::new();
        if root.get(..4) == Some(b"TSFM") {
            let (a, b) = (u32_le(root, 4).unwrap_or(0), u32_le(root, 8).unwrap_or(0));
            // 10.1.7 on: header size, version, total, named.
            if (20..=64).contains(&a) && (1..=3).contains(&b) {
                let (total, named) = (u32_le(root, 12).unwrap_or(0), u32_le(root, 16).unwrap_or(0));
                layouts.push(Layout::Manifest { header: a as usize, v2: b >= 2, named: named > 0, all_named: named == total });
                layouts.push(Layout::Manifest { header: a as usize, v2: b < 2, named: named > 0, all_named: named == total });
            }
            // 8.2: total, named.
            layouts.push(Layout::Manifest { header: 12, v2: false, named: b > 0, all_named: a == b });
        } else {
            layouts.push(Layout::Old);
        }
        let mut last = None;
        for layout in layouts {
            match read(root, layout, wanted) {
                Ok(found) => return Ok(found),
                Err(e) => last = Some(e),
            }
        }
        Err(last.unwrap_or_else(|| format_error("root table: unknown layout")))
    }

    fn read(root: &[u8], layout: Layout, wanted: &HashSet<u32>) -> Result<HashMap<u32, [u8; 16]>> {
        let bad = || format_error("root table: blocks do not add up");
        let mut best: HashMap<u32, (u8, [u8; 16])> = HashMap::new();
        let mut pos = match layout {
            Layout::Old => 0,
            Layout::Manifest { header, .. } => header,
        };
        while pos < root.len() {
            let n = u32_le(root, pos).ok_or_else(bad)? as usize;
            let (content, locale, head) = match layout {
                Layout::Manifest { v2: true, .. } => {
                    let locale = u32_le(root, pos + 4).ok_or_else(bad)?;
                    let (f1, f2) = (u32_le(root, pos + 8).ok_or_else(bad)?, u32_le(root, pos + 12).ok_or_else(bad)?);
                    let f3 = *root.get(pos + 16).ok_or_else(bad)? as u32;
                    (f1 | f2 | (f3 << 17), locale, 17)
                }
                _ => (u32_le(root, pos + 4).ok_or_else(bad)?, u32_le(root, pos + 8).ok_or_else(bad)?, 12),
            };
            if n == 0 || n > root.len() / 4 {
                return Err(bad());
            }
            let deltas_at = pos + head;
            let keys_at = deltas_at + n * 4;
            let (record, end) = match layout {
                Layout::Old => (24, keys_at + n * 24),
                Layout::Manifest { named, all_named, .. } => {
                    let names = if all_named { true } else { named && content & NO_NAMES == 0 };
                    (16, keys_at + n * 16 + if names { n * 8 } else { 0 })
                }
            };
            if end > root.len() {
                return Err(bad());
            }
            let score = (locale & ENUS != 0) as u8 * 2 + (content & LOW_VIOLENCE == 0) as u8;
            let mut fdid: i64 = -1;
            for i in 0..n {
                let delta = u32_le(root, deltas_at + i * 4).ok_or_else(bad)? as i32;
                fdid += 1 + delta as i64;
                if !(0..=u32::MAX as i64).contains(&fdid) {
                    return Err(bad());
                }
                if wanted.contains(&(fdid as u32)) {
                    let at = keys_at + i * record;
                    let mut key = [0u8; 16];
                    key.copy_from_slice(&root[at..at + 16]);
                    let slot = best.entry(fdid as u32).or_insert((0, key));
                    if score > slot.0 {
                        *slot = (score, key);
                    }
                }
            }
            pos = end;
        }
        Ok(best.into_iter().map(|(k, (_, v))| (k, v)).collect())
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::testing::Fake;


    #[test]
    fn reads_files_by_number_in_every_root_layout() {
        for layout in 0..=2 {
            let files = vec![(100u32, b"first file".to_vec()), (205, vec![7u8; 3000]), (4_000_000, b"far".to_vec())];
            let fake = Fake::new(&files, layout);
            let mut s = Storage::open(fake.dir.path(), "_forever_").unwrap_or_else(|e| panic!("layout {layout}: {e}"));
            assert_eq!((s.product(), s.version()), ("wowf", "1.60.1.70888"), "the flavour's product, not retail's");
            let keys = s.resolve(&[100, 205, 4_000_000, 999]).unwrap();
            assert_eq!(keys.len(), 3, "layout {layout}: a number not in the table is simply absent");
            for (fdid, content) in &files {
                assert_eq!(&s.read_ckey(&keys[fdid]).unwrap(), content, "layout {layout}, file {fdid}");
            }
        }
    }

    #[test]
    fn says_what_is_missing() {
        let dir = tempfile::tempdir().unwrap();
        let e = Storage::open(dir.path(), "_forever_").unwrap_err().to_string();
        assert!(e.contains(".build.info"), "{e}");
        let fake = Fake::new(&[(1, b"x".to_vec())], 2);
        // A flavour this installation has no build of, and no other single
        // candidate: the error names what there is.
        std::fs::write(fake.dir.path().join("_forever_/.flavor.info"), "Product Flavor!STRING:0\nnope\n").unwrap();
        let info = std::fs::read_to_string(fake.dir.path().join(".build.info")).unwrap().replace("|wowf", "|wow_classic");
        std::fs::write(fake.dir.path().join(".build.info"), info).unwrap();
        let e = Storage::open(fake.dir.path(), "_forever_").unwrap_err().to_string();
        assert!(e.contains("nope") && e.contains("wow_classic"), "{e}");
    }

    #[test]
    fn tables_that_lie_are_refused_without_panicking() {
        assert!(parse_index(b"short").is_err());
        let mut bad = vec![0u8; 60];
        bad[8] = 7;
        bad[12..16].copy_from_slice(&[4, 5, 9, 30]);
        bad[32..36].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(parse_index(&bad).unwrap().len() <= 1, "a block size past the end reads what is there");
        assert!(Encoding::parse(b"EN\x01\x10\x10\xff\xff\x00\x01\xff\xff\xff\xff\0\0\0\0\0\0\0\0\0".to_vec()).is_err());
        let wanted: HashSet<u32> = [1].into_iter().collect();
        assert!(root::resolve(b"TSFM\x18\0\0\0\x02\0\0\0\xff\xff\xff\xff", &wanted).is_ok_and(|m| m.is_empty()) || root::resolve(b"TSFM\x18\0\0\0\x02\0\0\0\xff\xff\xff\xff", &wanted).is_err());
        let fake = Fake::new(&[(1, b"x".to_vec())], 1);
        let data = std::fs::read(fake.dir.path().join("Data/data/data.000")).unwrap();
        for cut in [0, 10, 31, data.len() / 2] {
            std::fs::write(fake.dir.path().join("Data/data/data.000"), &data[..cut]).unwrap();
            let _ = Storage::open(fake.dir.path(), "_forever_").and_then(|mut s| s.resolve(&[1]));
        }
    }
}
