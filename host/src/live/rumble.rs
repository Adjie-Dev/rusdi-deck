//! Rumble lewat alamat Live Stream API pribadi milik pembuat siaran.

use super::{Job, Message};
use crate::{http, util};
use serde_json::Value;
use std::time::Duration;

const LIVE: Duration = Duration::from_secs(5);
const NOT_LIVE: Duration = Duration::from_secs(30);

fn read(url: &str) -> Result<Value, String> {
    let reply = http::get(url, &[])
        .map_err(|e| format!("rumble.com tidak bisa dibuka dari internet ini: {e}"))?;
    match reply.status {
        200 => reply.json(),
        status => Err(format!("Rumble menjawab {status}")),
    }
}

pub fn check(url: &str) -> Result<(), String> {
    let host = url.strip_prefix("https://").and_then(|rest| rest.split('/').next());
    if !host.is_some_and(|h| h == "rumble.com" || h.ends_with(".rumble.com")) {
        return Err("Salin alamat lengkapnya dari halaman Live Stream API di Rumble.".into());
    }
    let answer = read(url)?;
    if answer["livestreams"].is_array() {
        Ok(())
    } else {
        Err("Itu bukan alamat Live Stream API.".into())
    }
}

pub fn run(job: &Job, url: &str) {
    job.keep(|| Ok(show(job, &read(url)?)));
}

fn show(job: &Job, answer: &Value) -> Duration {
    let streams = answer["livestreams"].as_array().map(Vec::as_slice).unwrap_or_default();
    let stream = streams.iter().find(|s| s["is_live"] == true).unwrap_or(&Value::Null);
    let live = !stream.is_null();
    job.channel(|c| {
        c.live = live;
        c.viewers = stream["watching_now"].as_i64();
        c.title = stream["title"].as_str().unwrap_or_default().into();
        c.followers = answer["followers"]["num_followers_total"].as_i64();
    });
    let chat = &stream["chat"];
    for (list, kind) in [("recent_messages", "chat"), ("recent_rants", "money")] {
        chat[list].as_array().into_iter().flatten().for_each(|raw| job.say(message(raw, kind)));
    }
    if live { LIVE } else { NOT_LIVE }
}

fn message(raw: &Value, kind: &'static str) -> Message {
    let text = |name: &str| raw[name].as_str().unwrap_or_default().to_string();
    let has =
        |badge: &str| raw["badges"].as_array().is_some_and(|all| all.iter().any(|b| b == badge));
    let badge = [("admin", "owner"), ("moderator", "mod"), ("premium", "member")];
    Message {
        // Rumble tidak memberi nomor pesan.
        id: format!("{} {} {}", text("created_on"), text("username"), text("text")),
        kind,
        name: text("username"),
        badge: badge.into_iter().find_map(|(name, short)| has(name).then_some(short)),
        text: text("text"),
        amount: raw["amount_dollars"].as_f64().map(|dollars| format!("${dollars}")),
        at: util::unix_time(&text("created_on")).map_or_else(util::now_ms, |at| at * 1000),
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::live::tests::job;
    use serde_json::json;

    #[test]
    fn chat_dan_rant_rumble() {
        let rant = json!({ "username": "Bagas", "text": "traktir kopi", "amount_dollars": 5, "badges": ["premium"],
            "created_on": "2026-12-23T01:00:05+00:00" });
        let chat = json!({ "username": "Wulan", "text": "halo", "badges": ["admin"],
            "created_on": "2026-12-23T01:00:00+00:00" });
        let answer = json!({ "followers": { "num_followers_total": 362 }, "livestreams": [
            { "is_live": true, "title": "Masak malam", "watching_now": 19,
              "chat": { "recent_messages": [chat], "recent_rants": [rant] } } ] });
        let job = job("rumble");
        assert_eq!(show(&job, &answer), LIVE);
        // Dibaca berulang, tetapi pesan yang sama tidak muncul dua kali.
        show(&job, &answer);
        assert_eq!((job.state().viewers, job.state().followers), (Some(19), Some(362)));
        assert_eq!(job.seen().len(), 2);
        assert_eq!((job.message(0).name.as_str(), job.message(0).badge), ("Wulan", Some("owner")));
        assert_eq!(job.message(1).amount.as_deref(), Some("$5"));
        assert_eq!(show(&job, &json!({ "livestreams": [] })), NOT_LIVE);
        assert!(!job.state().live);
        for wrong in ["https://contoh.com/x", "https://rumble.com.contoh.com/x", "rumble"] {
            assert!(check(wrong).unwrap_err().starts_with("Salin"));
        }
    }
}
