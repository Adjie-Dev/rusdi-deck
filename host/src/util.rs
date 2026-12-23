use ring::{digest, rand::SecureRandom};

pub fn sha256(data: &[u8]) -> [u8; 32] {
    let mut out = [0; 32];
    out.copy_from_slice(digest::digest(&digest::SHA256, data).as_ref());
    out
}

pub fn random<const N: usize>() -> [u8; N] {
    let mut out = [0; N];
    ring::rand::SystemRandom::new().fill(&mut out).expect("sumber acak Windows tidak tersedia");
    out
}

pub fn to_hex(data: &[u8]) -> String {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(data.len() * 2);
    for b in data {
        out.push(DIGITS[(b >> 4) as usize] as char);
        out.push(DIGITS[(b & 15) as usize] as char);
    }
    out
}

pub fn from_hex(text: &str) -> Option<Vec<u8>> {
    let bytes = text.as_bytes();
    if !bytes.len().is_multiple_of(2) {
        return None;
    }
    bytes
        .chunks_exact(2)
        .map(|pair| {
            let hi = (pair[0] as char).to_digit(16)?;
            let lo = (pair[1] as char).to_digit(16)?;
            Some((hi * 16 + lo) as u8)
        })
        .collect()
}

/// Waktu banding tidak bergantung pada isi, supaya token tidak bisa ditebak dari lamanya respons.
pub fn same_bytes(a: &[u8], b: &[u8]) -> bool {
    a.len() == b.len() && a.iter().zip(b).fold(0, |acc, (x, y)| acc | (x ^ y)) == 0
}

pub fn base64(data: &[u8]) -> String {
    const DIGITS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for part in data.chunks(3) {
        let bits =
            part.iter().fold(0u32, |all, b| all << 8 | u32::from(*b)) << (8 * (3 - part.len()));
        for i in 0..4 {
            let digit = DIGITS[(bits >> (18 - 6 * i)) as usize & 63] as char;
            out.push(if i <= part.len() { digit } else { '=' });
        }
    }
    out
}

pub fn from_base64(text: &str) -> Option<Vec<u8>> {
    let text = text.trim_end_matches('=').as_bytes();
    let mut out = Vec::with_capacity(text.len() * 3 / 4);
    for part in text.chunks(4) {
        let mut bits = 0u32;
        for c in part {
            let digit = match c {
                b'A'..=b'Z' => c - b'A',
                b'a'..=b'z' => c - b'a' + 26,
                b'0'..=b'9' => c - b'0' + 52,
                b'+' => 62,
                b'/' => 63,
                _ => return None,
            };
            bits = bits << 6 | u32::from(digit);
        }
        let bytes = (bits << (6 * (4 - part.len()))).to_be_bytes();
        out.extend(bytes.get(1..part.len())?);
    }
    Some(out)
}

/// Detik sejak 1970 dari waktu seperti `2026-12-23T03:30:00+08:00`.
pub fn unix_time(text: &str) -> Option<i64> {
    let part = |from: usize, to: usize| text.get(from..to)?.parse::<i64>().ok();
    let (year, month, day) = (part(0, 4)?, part(5, 7)?, part(8, 10)?);
    let (hour, minute, second) = (part(11, 13)?, part(14, 16)?, part(17, 19)?);
    // Hitungan hari kalender Gregorian, tahun dimulai dari Maret supaya hari kabisat di akhir.
    let (y, m) = if month > 2 { (year, month - 3) } else { (year - 1, month + 9) };
    let days =
        365 * y + y.div_euclid(4) - y.div_euclid(100) + y.div_euclid(400) + (153 * m + 2) / 5 + day
            - 1
            - 719_468;
    let zone = text.get(19..)?.trim_start_matches(|c: char| c == '.' || c.is_ascii_digit());
    let shift = match zone.as_bytes() {
        [b'Z' | b'z'] => 0,
        [sign @ (b'+' | b'-'), ..] => {
            let minutes =
                zone.get(1..3)?.parse::<i64>().ok()? * 60 + zone.get(4..6)?.parse::<i64>().ok()?;
            if *sign == b'-' { -minutes } else { minutes }
        }
        _ => return None,
    };
    Some(days * 86_400 + hour * 3600 + minute * 60 + second - shift * 60)
}

/// Sisa waktu yang enak dibaca, misalnya `3 jam 9 mnt`.
pub fn time_left(seconds: i64) -> String {
    let minutes = (seconds.max(0) + 59) / 60;
    match (minutes / 1440, minutes / 60 % 24, minutes % 60) {
        (0, 0, m) => format!("{m} mnt"),
        (0, h, m) => format!("{h} jam {m} mnt"),
        (d, h, _) => format!("{d} hari {h} jam"),
    }
}

/// Kebalikan dari `unix_time`, dalam UTC: `2026-12-22T19:30:00Z`.
pub fn utc_text(seconds: i64) -> String {
    let (days, rest) = (seconds.div_euclid(86_400) + 719_468, seconds.rem_euclid(86_400));
    let era = days.div_euclid(146_097);
    let day_of_era = days.rem_euclid(146_097);
    let year_of_era =
        (day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let part = (5 * day_of_year + 2) / 153;
    let day = day_of_year - (153 * part + 2) / 5 + 1;
    let month = if part < 10 { part + 3 } else { part - 9 };
    let year = era * 400 + year_of_era + i64::from(month <= 2);
    let (hour, minute, second) = (rest / 3600, rest / 60 % 60, rest % 60);
    format!("{year:04}-{month:02}-{day:02}T{hour:02}:{minute:02}:{second:02}Z")
}

/// Tanggal dan jam menurut zona waktu PC, bisa dipakai sebagai nama berkas: `2026-12-23 14.30`.
pub fn local_stamp() -> String {
    let t = unsafe { windows::Win32::System::SystemInformation::GetLocalTime() };
    format!("{:04}-{:02}-{:02} {:02}.{:02}", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute)
}

/// Hari (Senin = 1) dan jam menurut zona waktu PC, misalnya `(3, "07:30")`.
pub fn local_clock() -> (u8, String) {
    let time = unsafe { windows::Win32::System::SystemInformation::GetLocalTime() };
    let day = if time.wDayOfWeek == 0 { 7 } else { time.wDayOfWeek as u8 };
    (day, format!("{:02}:{:02}", time.wHour, time.wMinute))
}

pub fn now_ms() -> i64 {
    std::time::UNIX_EPOCH.elapsed().map_or(0, |t| t.as_millis() as i64)
}

pub fn now() -> i64 {
    std::time::UNIX_EPOCH.elapsed().map_or(0, |t| t.as_secs() as i64)
}

pub fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

#[cfg(test)]
mod tests {
    #[test]
    fn sisa_waktu_dibaca_orang() {
        assert_eq!(
            [super::time_left(-5), super::time_left(61), super::time_left(3 * 3600 + 540)],
            ["0 mnt", "2 mnt", "3 jam 9 mnt"]
        );
        assert_eq!(super::time_left(3 * 86_400 + 4 * 3600), "3 hari 4 jam");
    }

    #[test]
    fn waktu_utc_bolak_balik() {
        for text in ["1970-01-01T00:00:00Z", "2024-02-29T23:59:59Z", "2026-12-31T04:05:06Z"] {
            assert_eq!(super::utc_text(super::unix_time(text).unwrap()), text);
        }
    }

    #[test]
    fn base64_dan_waktu() {
        use super::{base64, from_base64, unix_time};
        for (raw, text) in [("", ""), ("a", "YQ=="), ("ab", "YWI="), ("abc", "YWJj")] {
            assert_eq!(base64(raw.as_bytes()), text);
            assert_eq!(from_base64(text).unwrap(), raw.as_bytes());
        }
        assert_eq!(unix_time("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(unix_time("2026-12-23T03:30:00+08:00"), Some(1_797_967_800));
        assert_eq!(unix_time("2026-12-22T19:30:00.482+00:00"), Some(1_797_967_800));
        assert_eq!(unix_time("2024-02-29T12:00:00-05:30"), Some(1_709_227_800));
        assert_eq!(unix_time("besok"), None);
    }

    use super::*;

    #[test]
    fn hex_bolak_balik() {
        assert_eq!(to_hex(&[0, 15, 255]), "000fff");
        assert_eq!(from_hex("000fff"), Some(vec![0, 15, 255]));
        assert_eq!(from_hex("0"), None);
        assert_eq!(from_hex("zz"), None);
        assert_eq!(from_hex("é"), None);
    }

    #[test]
    fn banding_bytes() {
        assert!(same_bytes(b"abc", b"abc"));
        assert!(!same_bytes(b"abc", b"abd"));
        assert!(!same_bytes(b"abc", b"ab"));
    }
}
