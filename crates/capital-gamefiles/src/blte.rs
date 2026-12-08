//! BLTE, the game's container for a stored file: a header with a table of
//! chunks, each stored raw (`N`), compressed with zlib (`Z`), or itself a
//! BLTE container (`F`). Encrypted chunks (`E`) are refused: map art is not
//! encrypted, and the keys are not ours to have.

use std::io::Read;

use crate::{format_error, u32_be, Error, Result};

/// Decodes a BLTE blob, refusing to produce more than `limit` bytes.
pub fn decode(data: &[u8], limit: usize) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    decode_into(data, limit, &mut out, 0)?;
    Ok(out)
}

fn decode_into(data: &[u8], limit: usize, out: &mut Vec<u8>, depth: u8) -> Result<()> {
    if depth > 2 {
        return Err(format_error("BLTE: containers nested too deep"));
    }
    if data.len() < 8 || &data[..4] != b"BLTE" {
        return Err(format_error("BLTE: not a stored file"));
    }
    let header = u32_be(data, 4).unwrap_or(0) as usize;
    if header == 0 {
        // One chunk, the rest of the blob.
        return chunk(&data[8..], limit, out, depth);
    }
    if header < 12 || header > data.len() {
        return Err(format_error("BLTE: header size out of range"));
    }
    let count = u32::from_be_bytes([0, data[9], data[10], data[11]]) as usize;
    if count == 0 || 12 + count.saturating_mul(24) > header {
        return Err(format_error("BLTE: chunk table out of range"));
    }
    let mut pos = header;
    for i in 0..count {
        let at = 12 + i * 24;
        let stored = u32_be(data, at).unwrap_or(0) as usize;
        let size = u32_be(data, at + 4).unwrap_or(0) as usize;
        let end = pos.checked_add(stored).filter(|e| *e <= data.len()).ok_or_else(|| format_error("BLTE: chunk past the end"))?;
        if out.len().saturating_add(size) > limit {
            return Err(format_error("BLTE: file larger than allowed"));
        }
        let before = out.len();
        chunk(&data[pos..end], limit, out, depth)?;
        if out.len() - before != size {
            return Err(format_error("BLTE: chunk size does not match its table"));
        }
        pos = end;
    }
    Ok(())
}

fn chunk(c: &[u8], limit: usize, out: &mut Vec<u8>, depth: u8) -> Result<()> {
    let (&mode, body) = c.split_first().ok_or_else(|| format_error("BLTE: empty chunk"))?;
    match mode {
        b'N' => {
            if out.len().saturating_add(body.len()) > limit {
                return Err(format_error("BLTE: file larger than allowed"));
            }
            out.extend_from_slice(body);
        }
        b'Z' => {
            let room = limit.saturating_sub(out.len()) as u64;
            // One byte over the room tells a file too large from one that fits.
            let mut z = flate2::read::ZlibDecoder::new(body).take(room + 1);
            z.read_to_end(out).map_err(|e| Error::Format(format!("BLTE: zlib: {e}")))?;
            if out.len() > limit {
                return Err(format_error("BLTE: file larger than allowed"));
            }
        }
        b'F' => decode_into(body, limit, out, depth + 1)?,
        b'E' => return Err(format_error("BLTE: encrypted file")),
        other => return Err(Error::Format(format!("BLTE: unknown chunk kind {other:#04x}"))),
    }
    Ok(())
}

/// Builds a BLTE blob (tests): each chunk is `(compress, bytes)`.
#[cfg(any(test, feature = "testing"))]
pub fn encode(chunks: &[(bool, &[u8])]) -> Vec<u8> {
    use std::io::Write;
    let bodies: Vec<Vec<u8>> = chunks
        .iter()
        .map(|(z, data)| {
            if *z {
                let mut e = flate2::write::ZlibEncoder::new(vec![b'Z'], flate2::Compression::default());
                e.write_all(data).unwrap();
                e.finish().unwrap()
            } else {
                let mut v = vec![b'N'];
                v.extend_from_slice(data);
                v
            }
        })
        .collect();
    let header = 12 + 24 * chunks.len();
    let mut out = b"BLTE".to_vec();
    out.extend_from_slice(&(header as u32).to_be_bytes());
    out.push(0x0F);
    out.extend_from_slice(&(chunks.len() as u32).to_be_bytes()[1..]);
    for (body, (_, data)) in bodies.iter().zip(chunks) {
        out.extend_from_slice(&(body.len() as u32).to_be_bytes());
        out.extend_from_slice(&(data.len() as u32).to_be_bytes());
        out.extend_from_slice(&[0u8; 16]);
    }
    for body in bodies {
        out.extend_from_slice(&body);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn raw_and_compressed_chunks() {
        let blob = encode(&[(false, b"hello "), (true, b"world, world, world")]);
        assert_eq!(decode(&blob, 1 << 20).unwrap(), b"hello world, world, world");
        // One chunk with no table.
        let mut single = b"BLTE\0\0\0\0N".to_vec();
        single.extend_from_slice(b"abc");
        assert_eq!(decode(&single, 10).unwrap(), b"abc");
    }

    #[test]
    fn hostile_blobs_are_refused_without_panicking() {
        let big = vec![0u8; 100_000];
        let blob = encode(&[(true, &big)]);
        assert!(decode(&blob, 1_000).is_err(), "a zlib bomb stops at the limit");
        assert!(decode(b"BLTE", 10).is_err());
        assert!(decode(b"NOPE\0\0\0\0Nabc", 10).is_err());
        assert!(decode(b"BLTE\0\0\0\x0c\x0f\xff\xff\xff", 10).is_err(), "a chunk count past the header");
        assert!(decode(b"BLTE\0\0\0\0Eabc", 10).is_err(), "encrypted");
        let mut lying = encode(&[(false, b"abcd")]);
        lying[12 + 7] = 9; // the table says 9 bytes, the chunk holds 4
        assert!(decode(&lying, 100).is_err());
        let mut nested = b"BLTE\0\0\0\0F".to_vec();
        nested.extend_from_slice(b"BLTE\0\0\0\0F");
        nested.extend_from_slice(b"BLTE\0\0\0\0F");
        nested.extend_from_slice(b"BLTE\0\0\0\0Nx");
        assert!(decode(&nested, 100).is_err(), "nesting is bounded");
        for cut in 0..blob.len() {
            let _ = decode(&blob[..cut], 1 << 20);
        }
    }
}
