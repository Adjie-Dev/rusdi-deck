//! Penonton dan judul di Kick. API resminya hanya mengirim isi chat ke alamat publik di internet,
//! jadi chat Kick tidak bisa dibaca dari PC ini.

use super::Job;
use crate::{http, util};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{sync::Mutex, time::Duration};

const ID: &str = "https://id.kick.com";
const API: &str = "https://api.kick.com/public/v1";
const LOOK: Duration = Duration::from_secs(20);

#[derive(Serialize, Deserialize, Clone, Default, PartialEq)]
#[serde(default)]
pub struct Setup {
    pub channel: String,
    pub client: String,
    pub secret: String,
}

pub fn channel(text: &str) -> String {
    let name = text.trim().trim_end_matches('/').rsplit('/').next().unwrap_or_default();
    name.trim_start_matches('@').to_lowercase()
}

pub fn check(setup: &Setup) -> Result<(), String> {
    ask(setup, &Mutex::default(), ID, API).map(|_| ())
}

pub fn run(job: &Job, setup: &Setup) {
    let token = Mutex::default();
    job.keep(|| {
        let found = ask(setup, &token, ID, API)?;
        show(job, &found);
        Ok(LOOK)
    });
}

fn show(job: &Job, found: &Value) {
    job.channel(|c| {
        c.live = found["stream"]["is_live"] == true;
        c.viewers = found["stream"]["viewer_count"].as_i64().filter(|_| c.live);
        c.title = found["stream_title"].as_str().unwrap_or_default().into();
    });
}

type Token = Mutex<Option<(String, i64)>>;

fn ask(setup: &Setup, token: &Token, id: &str, api: &str) -> Result<Value, String> {
    let mut token = token.lock().unwrap();
    if token.as_ref().is_none_or(|(_, until)| util::now() >= *until) {
        let fields = [
            ("grant_type", "client_credentials"),
            ("client_id", &setup.client),
            ("client_secret", &setup.secret),
        ];
        let answer = http::post_form(&format!("{id}/oauth/token"), &fields)?.json()?;
        let new = answer["access_token"].as_str().ok_or("Client ID atau secret Kick ditolak.")?;
        // Masa berlakunya kadang dikirim sebagai teks.
        let lasts = &answer["expires_in"];
        let lasts = lasts.as_i64().or_else(|| lasts.as_str()?.parse().ok()).unwrap_or(3600);
        *token = Some((new.into(), util::now() + lasts - 60));
    }
    let bearer = format!("Bearer {}", token.as_ref().map(|t| t.0.as_str()).unwrap_or_default());
    let url = format!("{api}/channels?slug={}", http::encode(&setup.channel));
    let reply = http::get(&url, &[("Authorization", &bearer)])?;
    match reply.status {
        200 => {
            let found = reply.json()?["data"].get(0).cloned();
            found.ok_or_else(|| format!("channel {} tidak ada di Kick", setup.channel))
        }
        status => {
            *token = None;
            Err(format!("Kick menjawab {status}"))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::tests::serve, live::tests::job};
    use serde_json::json;

    #[test]
    fn penonton_kick_terbaca() {
        let live = json!({ "data": [{ "slug": "warung", "stream_title": "Ngobrol",
            "stream": { "is_live": true, "viewer_count": 67 } }] });
        let (url, server) = serve(vec![
            (200, json!({ "access_token": "k", "expires_in": "5184000" }).to_string()),
            (200, live.to_string()),
            (200, json!({ "data": [] }).to_string()),
        ]);
        let setup = Setup {
            channel: channel("https://kick.com/Warung"),
            client: "a".into(),
            secret: "b".into(),
        };
        let (token, job) = (Mutex::default(), job("kick"));
        show(&job, &ask(&setup, &token, &url, &url).unwrap());
        assert_eq!((job.state().live, job.state().viewers), (true, Some(67)));
        assert_eq!(job.state().title, "Ngobrol");
        // Kunci yang masih berlaku dipakai lagi.
        assert!(ask(&setup, &token, &url, &url).unwrap_err().contains("tidak ada di Kick"));
        let seen = server.join().unwrap();
        assert!(seen[0].contains("grant_type=client_credentials"));
        assert!(seen[1].starts_with("GET /channels?slug=warung") && seen[1].contains("Bearer k"));
    }
}
