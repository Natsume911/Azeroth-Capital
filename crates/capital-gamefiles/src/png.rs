//! A plain PNG writer for the maps put together here (RGBA, 8 bits).

use std::io::Write;

use crate::blp::Image;

fn crc32(data: &[&[u8]]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for part in data {
        for b in part.iter() {
            crc ^= *b as u32;
            for _ in 0..8 {
                crc = if crc & 1 != 0 { 0xEDB8_8320 ^ (crc >> 1) } else { crc >> 1 };
            }
        }
    }
    !crc
}

fn chunk(out: &mut Vec<u8>, kind: &[u8; 4], data: &[u8]) {
    out.extend_from_slice(&(data.len() as u32).to_be_bytes());
    out.extend_from_slice(kind);
    out.extend_from_slice(data);
    out.extend_from_slice(&crc32(&[kind, data]).to_be_bytes());
}

pub fn encode(img: &Image) -> Vec<u8> {
    let mut out = b"\x89PNG\r\n\x1a\n".to_vec();
    let mut head = Vec::with_capacity(13);
    head.extend_from_slice(&img.width.to_be_bytes());
    head.extend_from_slice(&img.height.to_be_bytes());
    head.extend_from_slice(&[8, 6, 0, 0, 0]);
    chunk(&mut out, b"IHDR", &head);
    let row = img.width as usize * 4;
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::default());
    for y in 0..img.height as usize {
        // Filter 0 (none) before each row.
        let _ = z.write_all(&[0]);
        let _ = z.write_all(&img.rgba[y * row..(y + 1) * row]);
    }
    chunk(&mut out, b"IDAT", &z.finish().unwrap_or_default());
    chunk(&mut out, b"IEND", &[]);
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Read;

    #[test]
    fn writes_a_valid_png() {
        let mut img = Image::new(2, 1);
        img.rgba.copy_from_slice(&[255, 0, 0, 255, 0, 0, 255, 128]);
        let png = encode(&img);
        assert_eq!(&png[..8], b"\x89PNG\r\n\x1a\n");
        assert_eq!(&png[12..16], b"IHDR");
        assert_eq!(crc32(&[b"IEND"]), 0xAE42_6082, "the PNG checksum of an empty IEND");
        // The image data inflates back to the rows, each after its filter byte.
        let len = u32::from_be_bytes(png[33..37].try_into().unwrap()) as usize;
        assert_eq!(&png[37..41], b"IDAT");
        let mut raw = Vec::new();
        flate2::read::ZlibDecoder::new(&png[41..41 + len]).read_to_end(&mut raw).unwrap();
        assert_eq!(raw, vec![0, 255, 0, 0, 255, 0, 0, 255, 128]);
    }
}
