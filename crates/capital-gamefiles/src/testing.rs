//! A fake game installation for tests: files stored as the game stores
//! them (index, archive, encoding and root tables, BLTE). Only for tests
//! (`cfg(test)` or the `testing` feature).

use std::path::Path;

use crate::blte;

const LOW_VIOLENCE_TEST: u32 = 0x80;
type EncEntry = ([u8; 16], [u8; 16], u64);

fn hex_string(k: &[u8]) -> String {
    k.iter().map(|b| format!("{b:02x}")).collect()
}

fn md5ish(seed: &[u8]) -> [u8; 16] {
    // Any 16 distinct bytes do: the storage never checks hashes.
    let mut k = [0u8; 16];
    for (i, b) in seed.iter().enumerate() {
        k[i % 16] = k[i % 16].wrapping_mul(31).wrapping_add(*b).wrapping_add(i as u8);
    }
    k
}

/// A fake installation in a temporary folder.
pub struct Fake {
    pub dir: tempfile::TempDir,
}

impl Fake {
    /// `files`: (FileDataID, content). `layout`: the root table's (0 before
    /// 8.2, 1 8.2, 2 10.1.7 on).
    pub fn new(files: &[(u32, Vec<u8>)], layout: u8) -> Fake {
        let dir = tempfile::tempdir().expect("temporary folder");
        write(dir.path(), files, layout);
        Fake { dir }
    }
}

/// Writes a fake installation of `files` into `root`.
pub fn write(root: &Path, files: &[(u32, Vec<u8>)], layout: u8) {
    std::fs::create_dir_all(root.join("Data/data")).unwrap();
    std::fs::create_dir_all(root.join("_forever_")).unwrap();
    std::fs::write(root.join("_forever_/.flavor.info"), "Product Flavor!STRING:0\nwowf\n").unwrap();

    // Every stored file: (ckey, ekey, blte bytes).
    let mut stored: Vec<([u8; 16], [u8; 16], Vec<u8>)> = Vec::new();
    let mut store = |content: &[u8], tag: &[u8]| -> ([u8; 16], [u8; 16]) {
        let ckey = md5ish(&[tag, content].concat());
        let ekey = md5ish(&[b"e".as_slice(), tag, content].concat());
        let half = content.len() / 2;
        stored.push((ckey, ekey, blte::encode(&[(false, &content[..half]), (true, &content[half..])])));
        (ckey, ekey)
    };
    let mut ckeys = Vec::new();
    for (fdid, content) in files {
        ckeys.push((*fdid, store(content, &fdid.to_le_bytes()).0));
    }
    // Root.
    let mut r = Vec::new();
    ckeys.sort_by_key(|(f, _)| *f);
    let n = ckeys.len() as u32;
    match layout {
        0 => {}
        1 => {
            r.extend_from_slice(b"TSFM");
            r.extend_from_slice(&n.to_le_bytes());
            r.extend_from_slice(&0u32.to_le_bytes());
        }
        _ => {
            r.extend_from_slice(b"TSFM");
            r.extend_from_slice(&24u32.to_le_bytes());
            r.extend_from_slice(&2u32.to_le_bytes());
            r.extend_from_slice(&n.to_le_bytes());
            r.extend_from_slice(&0u32.to_le_bytes());
            r.extend_from_slice(&0u32.to_le_bytes());
        }
    }
    // A low-violence block for the first file, then the real one:
    // the real one wins.
    let decoy = md5ish(b"decoy");
    let block = |r: &mut Vec<u8>, entries: &[(u32, [u8; 16])], content: u32, locale: u32| {
        r.extend_from_slice(&(entries.len() as u32).to_le_bytes());
        if layout >= 2 {
            r.extend_from_slice(&locale.to_le_bytes());
            r.extend_from_slice(&content.to_le_bytes());
            r.extend_from_slice(&0u32.to_le_bytes());
            r.push(0);
        } else {
            r.extend_from_slice(&content.to_le_bytes());
            r.extend_from_slice(&locale.to_le_bytes());
        }
        let mut prev: i64 = -1;
        for (f, _) in entries {
            r.extend_from_slice(&((*f as i64 - prev - 1) as i32).to_le_bytes());
            prev = *f as i64;
        }
        for (_, k) in entries {
            r.extend_from_slice(k);
            if layout == 0 {
                r.extend_from_slice(&[0u8; 8]);
            }
        }
    };
    if let Some((f, _)) = ckeys.first() {
        block(&mut r, &[(*f, decoy)], LOW_VIOLENCE_TEST | if layout >= 1 { 0x1000_0000 } else { 0 }, 0xFFFF_FFFF);
    }
    block(&mut r, &ckeys, if layout >= 1 { 0x1000_0000 } else { 0 }, 0xFFFF_FFFF);
    let (root_ckey, _) = store(&r, b"root");

    // Encoding: one page of 1 KB per 20 entries, sorted.
    let mut enc_entries: Vec<EncEntry> = stored.iter().map(|(c, e, b)| (*c, *e, b.len() as u64)).collect();
    enc_entries.sort_by_key(|e| e.0);
    let pages: Vec<&[EncEntry]> = enc_entries.chunks(20).collect();
    let mut enc = b"EN".to_vec();
    enc.extend_from_slice(&[1, 16, 16]);
    enc.extend_from_slice(&1u16.to_be_bytes());
    enc.extend_from_slice(&1u16.to_be_bytes());
    enc.extend_from_slice(&(pages.len() as u32).to_be_bytes());
    enc.extend_from_slice(&0u32.to_be_bytes());
    enc.push(0);
    enc.extend_from_slice(&3u32.to_be_bytes());
    enc.extend_from_slice(b"z\0\0");
    for p in &pages {
        enc.extend_from_slice(&p[0].0);
        enc.extend_from_slice(&[0u8; 16]);
    }
    for p in &pages {
        let mut page = Vec::new();
        for (c, e, size) in p.iter() {
            page.push(1);
            page.extend_from_slice(&size.to_be_bytes()[3..]);
            page.extend_from_slice(c);
            page.extend_from_slice(e);
        }
        page.resize(1024, 0);
        enc.extend_from_slice(&page);
    }
    let encoding_ekey = md5ish(b"encoding-ekey");
    let enc_blte = blte::encode(&[(true, &enc)]);

    // Archive and index.
    let mut archive = Vec::new();
    let mut index: Vec<([u8; 16], u64, u32)> = Vec::new();
    for (_, e, b) in stored.iter().map(|(c, e, b)| (c, *e, b)).chain(std::iter::once((&[0u8; 16], encoding_ekey, &enc_blte))) {
        let at = archive.len() as u64;
        let mut header = e.iter().rev().copied().collect::<Vec<u8>>();
        header.extend_from_slice(&((b.len() + 30) as u32).to_le_bytes());
        header.extend_from_slice(&[0u8; 10]);
        archive.extend_from_slice(&header);
        archive.extend_from_slice(b);
        index.push((e, at, (b.len() + 30) as u32));
    }
    std::fs::write(root.join("Data/data/data.000"), &archive).unwrap();
    // All keys in one bucket file is fine for the reader, which
    // looks in the others when a key is not in its own.
    let mut idx = vec![0u8; 40];
    idx[8..10].copy_from_slice(&7u16.to_le_bytes());
    idx[12] = 4;
    idx[13] = 5;
    idx[14] = 9;
    idx[15] = 30;
    let mut entries = Vec::new();
    for (e, at, size) in &index {
        entries.extend_from_slice(&e[..9]);
        entries.extend_from_slice(&at.to_be_bytes()[3..]);
        entries.extend_from_slice(&size.to_le_bytes());
    }
    idx[32..36].copy_from_slice(&(entries.len() as u32).to_le_bytes());
    idx.extend_from_slice(&entries);
    std::fs::write(root.join("Data/data/0300000002.idx"), &idx).unwrap();
    std::fs::write(root.join("Data/data/0300000001.idx"), b"older and broken").unwrap();

    // Build configuration and build info.
    let build_key = "0123456789abcdef0123456789abcdef";
    let cfg_dir = root.join("Data/config/01/23");
    std::fs::create_dir_all(&cfg_dir).unwrap();
    std::fs::write(
        cfg_dir.join(build_key),
        format!("# Build Configuration\n\nroot = {}\nencoding = {} {}\n", hex_string(&root_ckey), hex_string(&md5ish(b"encoding-ckey")), hex_string(&encoding_ekey)),
    )
    .unwrap();
    std::fs::write(
        root.join(".build.info"),
        format!(
            "Branch!STRING:0|Active!DEC:1|Build Key!HEX:16|CDN Key!HEX:16|Version!STRING:0|Product!STRING:0\n\
             eu|1|ffffffffffffffffffffffffffffffff|00|11.0.0.1|wow\n\
             eu|1|{build_key}|00|1.60.1.70888|wowf\n"
        ),
    )
    .unwrap();
}

/// A BLP2 texture of one colour (tests): `w` × `h`, plain BGRA.
pub fn texture(w: u32, h: u32, rgba: [u8; 4]) -> Vec<u8> {
    let mut pixels = Vec::with_capacity((w * h * 4) as usize);
    for _ in 0..w * h {
        pixels.extend_from_slice(&[rgba[2], rgba[1], rgba[0], rgba[3]]);
    }
    crate::blp::encode(w, h, 3, &pixels, &[])
}
