//! Lirik lagu yang sedang diputar, dari lrclib.net. Mati sampai dinyalakan pengguna,
//! karena judul dan nama artisnya dikirim ke sana.

use crate::{http, hub::Hub, music};
use serde_json::{Value, json};
use std::{collections::VecDeque, sync::Arc, time::Duration};
use tokio::sync::Notify;

pub const KIND: &str = "lyrics";
const SITE: &str = "https://lrclib.net/api";
const LOOK: Duration = Duration::from_secs(3);
/// Lagu yang diputar berulang tidak dicari lagi.
const REMEMBER: usize = 30;
/// Selisih panjang lagu yang masih dianggap rekaman yang sama, dalam detik.
const SAME: f64 = 4.0;

#[derive(Default)]
pub struct Lyrics {
    wake: Notify,
}

impl Lyrics {
    pub fn look(&self) {
        self.wake.notify_one();
    }
}

#[derive(Clone, Debug, PartialEq)]
struct Song {
    title: String,
    artist: String,
    seconds: f64,
}

pub async fn watch(hub: Arc<Hub>) -> std::io::Result<()> {
    let mut known: VecDeque<(Song, Value)> = VecDeque::new();
    loop {
        let _ = tokio::time::timeout(LOOK, hub.lyrics.wake.notified()).await;
        if !hub.feeds.wanted(KIND) {
            continue;
        }
        if !hub.lyrics_on() {
            hub.feed(KIND, json!({ "off": true }));
            continue;
        }
        let Some(song) = song_of(&hub.feeds.get(music::KIND)) else {
            hub.feed(KIND, json!({}));
            continue;
        };
        if let Some((_, found)) = known.iter().find(|(s, _)| *s == song) {
            hub.feed(KIND, found.clone());
            continue;
        }
        hub.feed(KIND, json!({ "searching": true }));
        let wanted = song.clone();
        let found = tokio::task::spawn_blocking(move || find(SITE, &wanted))
            .await
            .map_err(|e| e.to_string())
            .and_then(|a| a);
        match found {
            Ok(found) => {
                known.push_front((song, found.clone()));
                known.truncate(REMEMBER);
                hub.feed(KIND, found);
            }
            Err(e) => {
                crate::log!("lirik: {e}");
                hub.feed(KIND, json!({ "problem": e }));
                tokio::time::sleep(Duration::from_secs(20)).await;
            }
        }
    }
}

fn song_of(music: &Value) -> Option<Song> {
    let text = |key: &str| music[key].as_str().unwrap_or("").trim().to_string();
    let (title, artist) = tidy(&text("title"), &text("artist"));
    if title.is_empty() {
        return None;
    }
    let seconds = music["length"].as_f64().unwrap_or(0.0) / 1000.0;
    Some(Song { title, artist, seconds: seconds.round() })
}

/// Judul video sering memuat nama artis dan tambahan seperti "(Official Video)".
fn tidy(title: &str, artist: &str) -> (String, String) {
    const EXTRA: [&str; 11] = [
        "official",
        "video",
        "lyric",
        "lirik",
        "audio",
        "visualizer",
        "remaster",
        "hd",
        "4k",
        "m/v",
        "mv",
    ];
    let mut clean = String::new();
    let mut rest = title;
    while let Some(open) = rest.find(['(', '[']) {
        let close = if rest[open..].starts_with('(') { ')' } else { ']' };
        let Some(end) = rest[open..].find(close).map(|at| open + at) else { break };
        let inside = rest[open..end].to_lowercase();
        let extra = EXTRA.iter().any(|word| inside.contains(word));
        clean.push_str(&rest[..if extra { open } else { end + 1 }]);
        rest = &rest[end + 1..];
    }
    clean.push_str(rest);
    let clean = clean.split_whitespace().collect::<Vec<_>>().join(" ");
    let artist = artist.strip_suffix(" - Topic").unwrap_or(artist).to_string();
    match clean.split_once(" - ") {
        Some((first, second)) if !first.is_empty() && !second.is_empty() => {
            let same = |a: &str, b: &str| {
                let plain = |s: &str| {
                    s.chars().filter(|c| c.is_alphanumeric()).collect::<String>().to_lowercase()
                };
                let (a, b) = (plain(a), plain(b));
                !a.is_empty() && !b.is_empty() && (a.contains(&b) || b.contains(&a))
            };
            // "Judul - Live at ..." dari aplikasi musik tidak ikut terbelah.
            if artist.is_empty() || same(first, &artist) {
                (second.into(), first.into())
            } else {
                (clean, artist)
            }
        }
        _ => (clean, artist),
    }
}

fn find(site: &str, song: &Song) -> Result<Value, String> {
    let mut fields = vec![("track_name", song.title.as_str()), ("artist_name", &song.artist)];
    let seconds = format!("{}", song.seconds);
    let search = format!("{site}/search?{}", http::query(&fields));
    if song.seconds > 0.0 && !song.artist.is_empty() {
        fields.push(("duration", &seconds));
        let reply = http::get(&format!("{site}/get?{}", http::query(&fields)), &[])?;
        if reply.status == 200 {
            return Ok(shape(&reply.json()?));
        }
        if reply.status != 404 {
            return Err(format!("lrclib.net menjawab {}", reply.status));
        }
    }
    let reply = http::get(&search, &[])?;
    if reply.status != 200 {
        return Err(format!("lrclib.net menjawab {}", reply.status));
    }
    let found = reply.json()?;
    let all = found.as_array().map(Vec::as_slice).unwrap_or_default();
    Ok(best(all, song.seconds).map_or_else(|| json!({ "none": true }), shape))
}

/// Lirik berwaktu dari rekaman yang panjangnya sama didahulukan.
/// Waktu dari rekaman yang panjangnya lain pasti meleset, jadi hanya teksnya yang dipakai.
fn best(all: &[Value], seconds: f64) -> Option<&Value> {
    let near = |v: &&Value| {
        seconds <= 0.0 || (v["duration"].as_f64().unwrap_or(0.0) - seconds).abs() <= SAME
    };
    let timed = |v: &&Value| v["syncedLyrics"].is_string();
    all.iter()
        .filter(near)
        .find(timed)
        .or_else(|| all.iter().find(near))
        .or_else(|| all.iter().find(|v| !timed(v) && v["plainLyrics"].is_string()))
}

fn shape(found: &Value) -> Value {
    if found["instrumental"] == true {
        return json!({ "instrumental": true });
    }
    let lines = found["syncedLyrics"].as_str().map(timed_lines).unwrap_or_default();
    if !lines.is_empty() {
        return json!({ "lines": lines });
    }
    match found["plainLyrics"].as_str().filter(|text| !text.trim().is_empty()) {
        Some(text) => json!({ "plain": text.lines().map(str::trim).collect::<Vec<_>>() }),
        None => json!({ "none": true }),
    }
}

/// `[01:02.50] teks` menjadi `(62500, "teks")`. Satu baris boleh punya beberapa waktu.
fn timed_lines(text: &str) -> Vec<(i64, String)> {
    let mut lines = Vec::new();
    for line in text.lines() {
        let mut rest = line.trim();
        let mut times = Vec::new();
        while let Some((time, after)) = rest.strip_prefix('[').and_then(|r| r.split_once(']')) {
            let Some((minutes, seconds)) = time.split_once(':') else { break };
            let (Ok(minutes), Ok(seconds)) = (minutes.parse::<i64>(), seconds.parse::<f64>())
            else {
                break;
            };
            times.push(minutes * 60_000 + (seconds * 1000.0).round() as i64);
            rest = after.trim_start();
        }
        lines.extend(times.into_iter().map(|at| (at, rest.to_string())));
    }
    lines.sort_by_key(|(at, _)| *at);
    lines
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn baris_lirik_berwaktu() {
        let text = "[ar:Queen]\n[00:01.50] Is this the real life?\n[01:02.25][00:10.00] Mama\n[00:20.00]\n";
        assert_eq!(
            timed_lines(text),
            [
                (1500, "Is this the real life?".to_string()),
                (10_000, "Mama".into()),
                (20_000, String::new()),
                (62_250, "Mama".into()),
            ]
        );
    }

    #[test]
    fn judul_video_dirapikan() {
        for (title, artist, want) in [
            ("Dewa 19 - Kangen (Official Music Video)", "Dewa 19", ("Kangen", "Dewa 19")),
            ("Dewa 19 - Kangen [HD]", "", ("Kangen", "Dewa 19")),
            ("Kangen", "Dewa 19 - Topic", ("Kangen", "Dewa 19")),
            ("Kangen - Live in Japan", "Dewa 19", ("Kangen - Live in Japan", "Dewa 19")),
            ("Hujan (feat. Rani)", "Tulus", ("Hujan (feat. Rani)", "Tulus")),
            ("Belum (ditutup", "Tulus", ("Belum (ditutup", "Tulus")),
        ] {
            let (t, a) = tidy(title, artist);
            assert_eq!((t.as_str(), a.as_str()), want, "{title}");
        }
        assert_eq!(song_of(&json!({})), None);
    }

    #[test]
    fn waktu_dari_rekaman_lain_tidak_dipakai() {
        let all = [
            json!({ "duration": 200, "syncedLyrics": "[00:01.00] a", "plainLyrics": "a" }),
            json!({ "duration": 355, "plainLyrics": "b" }),
            json!({ "duration": 356, "syncedLyrics": "[00:02.00] c" }),
        ];
        assert_eq!(best(&all, 355.0), Some(&all[2]));
        assert_eq!(best(&all[..2], 355.0), Some(&all[1]));
        assert_eq!(best(&all[..1], 355.0), None);
        assert_eq!(best(&all[..1], 0.0), Some(&all[0]));
    }

    #[test]
    fn dicari_ulang_kalau_tidak_ada_yang_persis() {
        let song = Song { title: "Kangen".into(), artist: "Dewa 19".into(), seconds: 300.0 };
        let (site, asked) = http::tests::serve(vec![
            (404, r#"{"name":"TrackNotFound"}"#.into()),
            (200, r#"[{"duration":301,"syncedLyrics":"[00:05.00] Kuterima suratmu"}]"#.into()),
        ]);
        let found = find(&site, &song).unwrap();
        assert_eq!(found, json!({ "lines": [[5000, "Kuterima suratmu"]] }));
        let asked = asked.join().unwrap();
        assert!(asked[0].contains("/get?") && asked[0].contains("duration=300"), "{asked:?}");
        assert!(asked[1].contains("/search?") && !asked[1].contains("duration"), "{asked:?}");
    }
}
