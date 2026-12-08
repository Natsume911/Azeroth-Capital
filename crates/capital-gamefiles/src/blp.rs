//! BLP2, the game's texture format: a header, then the image as palette
//! indices, DXT1/3/5 blocks or plain BGRA. Only the full-size image (the
//! first mip level) is read, to RGBA.

use crate::{format_error, u32_le, Result};

/// An RGBA image, rows top to bottom.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Image {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

impl Image {
    pub fn new(width: u32, height: u32) -> Image {
        Image { width, height, rgba: vec![0; width as usize * height as usize * 4] }
    }

    pub fn pixel(&self, x: u32, y: u32) -> [u8; 4] {
        let i = (y as usize * self.width as usize + x as usize) * 4;
        [self.rgba[i], self.rgba[i + 1], self.rgba[i + 2], self.rgba[i + 3]]
    }
}

/// The largest side a texture may have (the game's map tiles are 256).
pub const MAX_SIDE: u32 = 4096;

const HEADER: usize = 148;
const PALETTE: usize = 1024;

pub fn decode(data: &[u8]) -> Result<Image> {
    if data.len() < HEADER || &data[..4] != b"BLP2" {
        return Err(format_error("BLP: not a BLP2 texture"));
    }
    if u32_le(data, 4) != Some(1) {
        return Err(format_error("BLP: JPEG textures are not read"));
    }
    let (compression, alpha_depth, alpha_type) = (data[8], data[9], data[10]);
    let width = u32_le(data, 12).unwrap_or(0);
    let height = u32_le(data, 16).unwrap_or(0);
    if width == 0 || height == 0 || width > MAX_SIDE || height > MAX_SIDE {
        return Err(format_error("BLP: size out of range"));
    }
    let offset = u32_le(data, 20).unwrap_or(0) as usize;
    let size = u32_le(data, 84).unwrap_or(0) as usize;
    let mip = offset.checked_add(size).and_then(|end| data.get(offset..end)).ok_or_else(|| format_error("BLP: image past the end"))?;
    let (w, h) = (width as usize, height as usize);
    let mut out = Image::new(width, height);
    match compression {
        1 => {
            let palette = data.get(HEADER..HEADER + PALETTE).ok_or_else(|| format_error("BLP: palette missing"))?;
            let pixels = w * h;
            let alpha_bytes = (pixels * alpha_depth as usize).div_ceil(8);
            if mip.len() < pixels + alpha_bytes || !matches!(alpha_depth, 0 | 1 | 4 | 8) {
                return Err(format_error("BLP: palette image too short"));
            }
            let alpha = &mip[pixels..];
            for p in 0..pixels {
                let c = mip[p] as usize * 4;
                let a = match alpha_depth {
                    0 => 255,
                    1 => ((alpha[p / 8] >> (p % 8)) & 1) * 255,
                    4 => ((alpha[p / 2] >> ((p % 2) * 4)) & 0x0f) * 17,
                    _ => alpha[p],
                };
                out.rgba[p * 4..p * 4 + 4].copy_from_slice(&[palette[c + 2], palette[c + 1], palette[c], a]);
            }
        }
        2 => {
            let kind = if alpha_type == 7 {
                Dxt::Five
            } else if alpha_depth > 1 {
                Dxt::Three
            } else {
                Dxt::One
            };
            dxt(mip, &mut out, kind)?;
        }
        3 => {
            if mip.len() < w * h * 4 {
                return Err(format_error("BLP: image too short"));
            }
            for p in 0..w * h {
                let b = &mip[p * 4..p * 4 + 4];
                out.rgba[p * 4..p * 4 + 4].copy_from_slice(&[b[2], b[1], b[0], b[3]]);
            }
        }
        other => return Err(crate::Error::Format(format!("BLP: unknown compression {other}"))),
    }
    Ok(out)
}

#[derive(Clone, Copy, PartialEq)]
enum Dxt {
    One,
    Three,
    Five,
}

fn rgb565(c: u16) -> [u8; 3] {
    let (r, g, b) = ((c >> 11) & 0x1f, (c >> 5) & 0x3f, c & 0x1f);
    [((r << 3) | (r >> 2)) as u8, ((g << 2) | (g >> 4)) as u8, ((b << 3) | (b >> 2)) as u8]
}

fn mix(a: [u8; 3], b: [u8; 3], wa: u16, wb: u16) -> [u8; 3] {
    let f = |x: u8, y: u8| ((x as u16 * wa + y as u16 * wb) / (wa + wb)) as u8;
    [f(a[0], b[0]), f(a[1], b[1]), f(a[2], b[2])]
}

fn dxt(data: &[u8], out: &mut Image, kind: Dxt) -> Result<()> {
    let (w, h) = (out.width as usize, out.height as usize);
    let (bw, bh) = (w.div_ceil(4), h.div_ceil(4));
    let block = if kind == Dxt::One { 8 } else { 16 };
    if data.len() < bw * bh * block {
        return Err(format_error("BLP: compressed image too short"));
    }
    for by in 0..bh {
        for bx in 0..bw {
            let b = &data[(by * bw + bx) * block..(by * bw + bx + 1) * block];
            let mut alpha = [255u8; 16];
            let colour = match kind {
                Dxt::One => b,
                Dxt::Three => {
                    for (i, a) in alpha.iter_mut().enumerate() {
                        *a = ((b[i / 2] >> ((i % 2) * 4)) & 0x0f) * 17;
                    }
                    &b[8..]
                }
                Dxt::Five => {
                    let (a0, a1) = (b[0] as u16, b[1] as u16);
                    let mut table = [a0, a1, 0, 0, 0, 0, 0, 255];
                    if a0 > a1 {
                        for i in 1..7u16 {
                            table[i as usize + 1] = ((7 - i) * a0 + i * a1) / 7;
                        }
                    } else {
                        for i in 1..5u16 {
                            table[i as usize + 1] = ((5 - i) * a0 + i * a1) / 5;
                        }
                    }
                    let bits = b[2..8].iter().rev().fold(0u64, |acc, x| (acc << 8) | *x as u64);
                    for (i, a) in alpha.iter_mut().enumerate() {
                        *a = table[((bits >> (3 * i)) & 7) as usize] as u8;
                    }
                    &b[8..]
                }
            };
            let c0 = u16::from_le_bytes([colour[0], colour[1]]);
            let c1 = u16::from_le_bytes([colour[2], colour[3]]);
            let (p0, p1) = (rgb565(c0), rgb565(c1));
            let four = kind != Dxt::One || c0 > c1;
            let palette: [[u8; 4]; 4] = if four {
                let (p2, p3) = (mix(p0, p1, 2, 1), mix(p0, p1, 1, 2));
                [[p0[0], p0[1], p0[2], 255], [p1[0], p1[1], p1[2], 255], [p2[0], p2[1], p2[2], 255], [p3[0], p3[1], p3[2], 255]]
            } else {
                let p2 = mix(p0, p1, 1, 1);
                [[p0[0], p0[1], p0[2], 255], [p1[0], p1[1], p1[2], 255], [p2[0], p2[1], p2[2], 255], [0, 0, 0, 0]]
            };
            let indices = u32::from_le_bytes([colour[4], colour[5], colour[6], colour[7]]);
            for i in 0..16 {
                let (x, y) = (bx * 4 + i % 4, by * 4 + i / 4);
                if x >= w || y >= h {
                    continue;
                }
                let mut px = palette[((indices >> (2 * i)) & 3) as usize];
                if kind != Dxt::One {
                    px[3] = alpha[i];
                }
                let at = (y * w + x) * 4;
                out.rgba[at..at + 4].copy_from_slice(&px);
            }
        }
    }
    Ok(())
}

/// Builds a BLP2 texture (tests): `compression` 1 (palette, 8-bit alpha),
/// 2 (DXT1 blocks given as is) or 3 (BGRA).
#[cfg(any(test, feature = "testing"))]
pub fn encode(width: u32, height: u32, compression: u8, image: &[u8], palette: &[[u8; 4]]) -> Vec<u8> {
    let mut out = b"BLP2".to_vec();
    out.extend_from_slice(&1u32.to_le_bytes());
    out.extend_from_slice(&[compression, if compression == 1 { 8 } else { 0 }, 0, 0]);
    out.extend_from_slice(&width.to_le_bytes());
    out.extend_from_slice(&height.to_le_bytes());
    let offset = (HEADER + PALETTE) as u32;
    let mut offsets = [0u32; 16];
    let mut sizes = [0u32; 16];
    offsets[0] = offset;
    sizes[0] = image.len() as u32;
    for o in offsets {
        out.extend_from_slice(&o.to_le_bytes());
    }
    for s in sizes {
        out.extend_from_slice(&s.to_le_bytes());
    }
    for i in 0..256 {
        out.extend_from_slice(palette.get(i).unwrap_or(&[0, 0, 0, 0]));
    }
    out.extend_from_slice(image);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn palette_with_alpha() {
        // Two pixels: palette entries are BGRA.
        let palette = [[0, 0, 255, 0], [255, 0, 0, 0]];
        let blp = encode(2, 1, 1, &[0, 1, 200, 50], &palette);
        let img = decode(&blp).unwrap();
        assert_eq!((img.width, img.height), (2, 1));
        assert_eq!(img.pixel(0, 0), [255, 0, 0, 200], "red, alpha from the alpha plane");
        assert_eq!(img.pixel(1, 0), [0, 0, 255, 50]);
    }

    #[test]
    fn plain_bgra() {
        let blp = encode(1, 1, 3, &[10, 20, 30, 40], &[]);
        assert_eq!(decode(&blp).unwrap().pixel(0, 0), [30, 20, 10, 40]);
    }

    #[test]
    fn dxt1_block() {
        // c0 = pure red (0xF800) > c1 = pure blue (0x001F): four colours.
        // Indices: pixel 0 → 0 (red), pixel 1 → 1 (blue), pixel 2 → 2, rest 0.
        let mut block = vec![0x00, 0xF8, 0x1F, 0x00];
        block.extend_from_slice(&(0b10_01_00u32).to_le_bytes());
        let blp = encode(4, 4, 2, &block, &[]);
        let img = decode(&blp).unwrap();
        assert_eq!(img.pixel(0, 0), [255, 0, 0, 255]);
        assert_eq!(img.pixel(1, 0), [0, 0, 255, 255]);
        assert_eq!(img.pixel(2, 0), [170, 0, 85, 255], "two thirds red, one third blue");
        // c0 <= c1: three colours and transparent.
        let mut block = vec![0x1F, 0x00, 0x00, 0xF8];
        block.extend_from_slice(&(0b11u32).to_le_bytes());
        let img = decode(&encode(4, 4, 2, &block, &[])).unwrap();
        assert_eq!(img.pixel(0, 0)[3], 0, "index 3 is transparent in the three-colour mode");
    }

    #[test]
    fn hostile_textures_are_refused_without_panicking() {
        assert!(decode(b"BLP2").is_err());
        let huge = {
            let mut b = encode(1, 1, 3, &[0; 4], &[]);
            b[12..16].copy_from_slice(&100_000u32.to_le_bytes());
            b
        };
        assert!(decode(&huge).is_err(), "sides are bounded");
        let mut past = encode(2, 2, 3, &[0; 16], &[]);
        past[84..88].copy_from_slice(&u32::MAX.to_le_bytes());
        assert!(decode(&past).is_err(), "an image past the end");
        let good = encode(4, 4, 2, &[0; 8], &[]);
        for cut in 0..good.len() {
            let _ = decode(&good[..cut]);
        }
    }
}
