//! Chat dan penonton siaran YouTube milik akun yang login.

use super::{Job, Message};
use crate::{google::Login, http, util};
use serde_json::Value;
use std::time::{Duration, Instant};

pub const SCOPE: &str = "https://www.googleapis.com/auth/youtube.readonly";
const API: &str = "https://youtube.googleapis.com/youtube/v3";
const NOT_LIVE: Duration = Duration::from_secs(60);
const VIEWERS: Duration = Duration::from_secs(30);
/// Google menutup alirannya sendiri setelah kira-kira sepuluh detik.
const QUIET: Duration = Duration::from_secs(35);

pub fn run(job: &Job) {
    job.keep(|| follow(job, &job.live.youtube, API));
}

fn follow(job: &Job, login: &Login, api: &str) -> Result<Duration, String> {
    let ask = |path: &str| login.ask(&format!("{api}/{path}"), util::now());
    let found = ask("liveBroadcasts?part=snippet&broadcastStatus=active&broadcastType=all")?;
    let video = &found["items"][0];
    let text = |of: &Value| of.as_str().unwrap_or_default().to_string();
    let (id, chat) = (text(&video["id"]), text(&video["snippet"]["liveChatId"]));
    job.channel(|c| {
        c.live = !id.is_empty();
        c.title = text(&video["snippet"]["title"]);
        c.viewers = None;
    });
    if id.is_empty() {
        return Ok(NOT_LIVE);
    }
    let mut page = String::new();
    let mut counted: Option<Instant> = None;
    loop {
        if counted.is_none_or(|at| at.elapsed() >= VIEWERS) {
            let details =
                ask(&format!("videos?part=liveStreamingDetails&id={}", http::encode(&id)))?;
            let viewers = &details["items"][0]["liveStreamingDetails"]["concurrentViewers"];
            job.channel(|c| c.viewers = viewers.as_str().and_then(|v| v.parse().ok()));
            counted = Some(Instant::now());
        }
        if chat.is_empty() {
            // Chat siaran ini dimatikan.
            if !job.wait(VIEWERS) {
                return Ok(Duration::ZERO);
            }
            continue;
        }
        let before = Instant::now();
        let bearer = format!("Bearer {}", login.access(util::now())?);
        let mut url = format!(
            "{api}/liveChat/messages/stream?part=id,snippet,authorDetails&liveChatId={}",
            http::encode(&chat)
        );
        if !page.is_empty() {
            url += &format!("&pageToken={}", http::encode(&page));
        }
        let (mut waiting, mut over) = (Vec::new(), false);
        let status = http::stream(&url, &[("Authorization", &bearer)], QUIET, |part| {
            waiting.extend_from_slice(part);
            for answer in whole(&mut waiting) {
                if let Some(next) = answer["nextPageToken"].as_str() {
                    page = next.into();
                }
                over |= answer["offlineAt"].is_string();
                answer["items"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(message)
                    .for_each(|m| job.say(m));
            }
            !job.over()
        })?;
        match status {
            200 if !over => {}
            // Siarannya selesai.
            200 | 403 | 404 => return Ok(NOT_LIVE),
            status => return Err(login.refused(status)),
        }
        // Jatah harian Google cukup untuk satu sambungan tiap sepuluh detik.
        if !job.wait(Duration::from_secs(9).saturating_sub(before.elapsed())) {
            return Ok(Duration::ZERO);
        }
    }
}

/// Jawaban yang sudah lengkap di dalam larik yang masih dikirim: `[{...}, {...`.
fn whole(waiting: &mut Vec<u8>) -> Vec<Value> {
    let mut all = Vec::new();
    loop {
        let blank = |b: &u8| b.is_ascii_whitespace() || b"[],".contains(b);
        let start = waiting.iter().take_while(|b| blank(b)).count();
        waiting.drain(..start);
        let mut values = serde_json::Deserializer::from_slice(waiting).into_iter::<Value>();
        let Some(Ok(value)) = values.next() else { return all };
        let used = values.byte_offset();
        waiting.drain(..used);
        all.push(value);
    }
}

fn message(raw: &Value) -> Option<Message> {
    let (about, author) = (&raw["snippet"], &raw["authorDetails"]);
    let text = |of: &Value| of.as_str().unwrap_or_default().to_string();
    let kind = match about["type"].as_str()? {
        "textMessageEvent" => "chat",
        "superChatEvent" | "superStickerEvent" | "giftEvent" => "money",
        "newSponsorEvent" | "memberMilestoneChatEvent" | "membershipGiftingEvent" => "member",
        _ => return None,
    };
    let paid = [&about["superChatDetails"], &about["superStickerDetails"]];
    let badge = [("isChatOwner", "owner"), ("isChatModerator", "mod"), ("isChatSponsor", "member")];
    Some(Message {
        id: text(&raw["id"]),
        kind,
        name: text(&author["displayName"]).trim_start_matches('@').into(),
        badge: badge.into_iter().find_map(|(key, short)| (author[key] == true).then_some(short)),
        text: match about["superChatDetails"]["userComment"].as_str() {
            Some(comment) => comment.into(),
            None => text(&about["displayMessage"]),
        },
        amount: paid.iter().find_map(|p| p["amountDisplayString"].as_str()).map(Into::into),
        at: about["publishedAt"]
            .as_str()
            .and_then(util::unix_time)
            .map_or_else(util::now_ms, |t| t * 1000),
        ..Default::default()
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        google::{Service, tests::connected},
        http::tests::serve,
        live::tests::job,
    };
    use serde_json::json;

    #[test]
    fn jawaban_yang_terpotong_disambung() {
        let mut waiting = br#"[{"a":1}"#.to_vec();
        assert_eq!(whole(&mut waiting), [json!({ "a": 1 })]);
        waiting.extend_from_slice(b",\n{\"b\":\"]");
        assert!(whole(&mut waiting).is_empty());
        waiting.extend_from_slice(b"}\"}\n]");
        assert_eq!(whole(&mut waiting), [json!({ "b": "]}" })]);
        assert!(whole(&mut waiting).is_empty() && waiting.is_empty());
    }

    #[test]
    fn siaran_yang_sedang_jalan_dibaca() {
        let said = |id: &str, kind: &str, more: Value| {
            let mut one = json!({ "id": id,
                "snippet": { "type": kind, "displayMessage": "gas terus", "publishedAt": "2026-12-23T01:00:00Z" },
                "authorDetails": { "displayName": "@rina", "isChatModerator": true } });
            one["snippet"].as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
            one
        };
        let paid = json!({ "superChatDetails": { "amountDisplayString": "Rp20.000", "userComment": "semangat" } });
        let chat = json!([
            { "nextPageToken": "p1", "items": [said("1", "textMessageEvent", json!({}))] },
            { "nextPageToken": "p2", "offlineAt": "2026-12-23T02:00:00Z",
              "items": [said("2", "superChatEvent", paid), said("3", "tombstone", json!({}))] },
        ]);
        let (url, server) = serve(vec![
            (200, json!({ "access_token": "t", "expires_in": 3600 }).to_string()),
            (200, json!({ "items": [{ "id": "vid", "snippet": { "title": "Santai", "liveChatId": "c/1" } }] }).to_string()),
            (200, json!({ "items": [{ "liveStreamingDetails": { "concurrentViewers": "7" } }] }).to_string()),
            (200, chat.to_string()),
        ]);
        let login = connected(&url, Service::new("YouTube", SCOPE, "youtube.json"));
        let job = job("youtube");
        assert_eq!(follow(&job, &login, &url), Ok(NOT_LIVE));
        assert_eq!((job.state().live, job.state().viewers), (true, Some(7)));
        assert_eq!((job.message(0).name.as_str(), job.message(0).badge), ("rina", Some("mod")));
        let paid = job.message(1);
        assert_eq!(
            (paid.kind, paid.text.as_str(), paid.amount.as_deref()),
            ("money", "semangat", Some("Rp20.000"))
        );
        assert_eq!(job.seen().len(), 2);
        assert!(server.join().unwrap()[3].contains("liveChatId=c%2F1"));
    }
}
