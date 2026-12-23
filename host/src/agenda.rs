//! Acara Google Calendar, hanya dibaca.

use crate::{
    google::{Login, Service},
    helper, http,
    hub::Hub,
    store::Store,
    util,
};
use serde_json::{Value, json};
use std::{
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};
use tokio::sync::Notify;

pub const KIND: &str = "agenda";
const FILE: &str = "google.json";
const SCOPE: &str = "https://www.googleapis.com/auth/calendar.readonly";
const FRESH: i64 = 300;
const LONGEST_PAUSE: i64 = 1800;
const LOOK: Duration = Duration::from_secs(10);
const DAY: i64 = 86_400;
/// Cukup untuk kotak bulan ini beserta sisa minggu sebelumnya, dan bulan depan.
const BACK: i64 = 38 * DAY;
const AHEAD: i64 = 62 * DAY;
const API: &str = "https://www.googleapis.com/calendar/v3";

/// Tautan meeting dari acara yang terakhir dibaca.
#[derive(Default)]
struct Meetings {
    read: i64,
    all: Vec<Meeting>,
}

struct Meeting {
    id: String,
    start: i64,
    end: i64,
    link: String,
}

pub struct Agenda {
    login: Login,
    api: String,
    wake: Notify,
    forced: AtomicBool,
    meetings: Mutex<Meetings>,
}

impl Agenda {
    pub fn open(store: &Store) -> Self {
        Self::new(Login::open(store, Service::new("Google Calendar", SCOPE, FILE)), API.into())
    }

    fn new(login: Login, api: String) -> Self {
        Self {
            login,
            api,
            wake: Notify::default(),
            forced: AtomicBool::default(),
            meetings: Mutex::default(),
        }
    }

    pub fn login(&self) -> &Login {
        &self.login
    }

    pub fn connected(&self) -> bool {
        self.login.connected()
    }

    pub fn look(&self) {
        self.wake.notify_one();
    }

    pub fn refresh(&self) {
        self.forced.store(true, Ordering::Relaxed);
        self.wake.notify_one();
    }

    /// Membuka tautan meeting milik acara yang sedang ditampilkan.
    pub fn join(&self, id: &str) -> Result<(), String> {
        let link =
            self.meetings.lock().unwrap().all.iter().find(|m| m.id == id).map(|m| m.link.clone());
        helper::open(&link.ok_or("acara ini tidak punya tautan meeting")?, "")
    }

    /// Meeting yang sedang berlangsung atau paling dekat.
    pub fn join_next(&self) -> Result<(), String> {
        helper::open(&self.next_link(util::now())?, "")
    }

    fn next_link(&self, now: i64) -> Result<String, String> {
        if self.meetings.lock().unwrap().read + FRESH < now {
            self.read(now)?;
        }
        let meetings = self.meetings.lock().unwrap();
        let near = meetings.all.iter().find(|m| m.end > now && m.start < now + DAY);
        near.map(|m| m.link.clone()).ok_or("tidak ada meeting sampai besok".into())
    }

    pub fn log_out(&self, store: &Store) -> Result<(), String> {
        self.login.log_out(store)?;
        *self.meetings.lock().unwrap() = Meetings::default();
        self.refresh();
        Ok(())
    }

    pub fn log_in(
        &self,
        store: &Store,
        client: &[u8],
        browse: impl Fn(&str) -> Result<(), String>,
    ) -> Result<(), String> {
        self.login.log_in(store, client, browse)?;
        self.refresh();
        Ok(())
    }

    fn ask(&self, path: &str, now: i64) -> Result<Value, String> {
        self.login.ask(&format!("{}/{path}", self.api), now)
    }

    /// `{calendars, events}` untuk sebulan ke belakang dan dua bulan ke depan.
    fn read(&self, now: i64) -> Result<Value, String> {
        let fields = "items(id,summary,summaryOverride,backgroundColor,selected)";
        let list =
            self.ask(&format!("users/me/calendarList?fields={}", http::encode(fields)), now)?;
        let calendars: Vec<_> = list["items"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|c| c["selected"] == true)
            .cloned()
            .collect();
        let mut events = Vec::new();
        let mut meetings = Vec::new();
        for calendar in &calendars {
            let id = calendar["id"].as_str().unwrap_or_default();
            let query = http::query(&[
                ("timeMin", &util::utc_text(now - BACK)),
                ("timeMax", &util::utc_text(now + AHEAD)),
                ("singleEvents", "true"),
                ("orderBy", "startTime"),
                ("maxResults", "250"),
                (
                    "fields",
                    "items(id,status,summary,start,end,location,description,hangoutLink,\
                     conferenceData/entryPoints(entryPointType,uri),attendees(self,responseStatus))",
                ),
            ]);
            let found = self.ask(&format!("calendars/{}/events?{query}", http::encode(id)), now)?;
            for raw in found["items"].as_array().into_iter().flatten() {
                let Some(mut event) = simplify(raw, id) else { continue };
                let link = meeting(raw);
                event["join"] = link.is_some().into();
                if let Some(link) = link {
                    meetings.push(Meeting {
                        id: event["id"].as_str().unwrap_or_default().into(),
                        start: event["start"].as_i64().unwrap_or_default(),
                        end: event["end"].as_i64().unwrap_or_default(),
                        link,
                    });
                }
                events.push(event);
            }
        }
        events.sort_by_key(|e| e["start"].as_i64());
        meetings.sort_by_key(|m| m.start);
        *self.meetings.lock().unwrap() = Meetings { read: now, all: meetings };
        let calendars: Vec<_> = calendars
            .iter()
            .map(|c| {
                let name = c["summaryOverride"].as_str().or(c["summary"].as_str());
                json!({ "id": c["id"], "name": name, "color": c["backgroundColor"] })
            })
            .collect();
        Ok(json!({ "calendars": calendars, "events": events }))
    }
}

/// Bagian acara yang ditampilkan. `None` untuk yang dibatalkan atau ditolak.
fn simplify(raw: &Value, calendar: &str) -> Option<Value> {
    let declined = raw["attendees"].as_array().is_some_and(|all| {
        all.iter().any(|a| a["self"] == true && a["responseStatus"] == "declined")
    });
    if raw["status"] == "cancelled" || declined {
        return None;
    }
    let moment = |part: &str| {
        let part = &raw[part];
        match part["dateTime"].as_str() {
            Some(text) => Some((util::unix_time(text)?, Value::Null)),
            // Acara seharian tidak punya zona waktu, jadi harinya dikirim apa adanya.
            None => {
                let day = part["date"].as_str()?;
                Some((util::unix_time(&format!("{day}T00:00:00Z"))?, day.into()))
            }
        }
    };
    let ((start, day), (end, last)) = (moment("start")?, moment("end")?);
    let text = |key: &str, most: usize| -> Option<String> {
        let text = raw[key].as_str()?.trim();
        (!text.is_empty()).then(|| text.chars().take(most).collect())
    };
    Some(json!({
        // Satu acara bisa ada di dua kalender.
        "id": format!("{calendar}/{}", raw["id"].as_str()?),
        "calendar": calendar,
        "title": text("summary", 200).unwrap_or_else(|| "(Tanpa judul)".into()),
        "start": start,
        "end": end,
        "day": day,
        "last": last,
        "place": text("location", 200),
        "note": text("description", 1500).map(|t| without_tags(&t)),
    }))
}

/// Tautan meeting. Hanya `https`, karena nanti dibuka di PC.
fn meeting(raw: &Value) -> Option<String> {
    let video = raw["conferenceData"]["entryPoints"].as_array().and_then(|all| {
        all.iter().find(|e| e["entryPointType"] == "video")?["uri"].as_str().map(String::from)
    });
    let written = || find_link(raw["location"].as_str()?);
    let described = || find_link(raw["description"].as_str()?);
    video
        .or_else(|| raw["hangoutLink"].as_str().map(String::from))
        .or_else(written)
        .or_else(described)
        .filter(|link| link.starts_with("https://"))
}

fn find_link(text: &str) -> Option<String> {
    const PLACES: [&str; 6] = [
        "zoom.us",
        "meet.google.com",
        "teams.microsoft.com",
        "teams.live.com",
        "webex.com",
        "discord.gg",
    ];
    text.split(|c: char| c.is_whitespace() || "<>\"'".contains(c))
        .filter(|word| word.starts_with("https://"))
        .find(|word| {
            let host = word[8..].split(['/', '?', '#', ':']).next().unwrap_or_default();
            PLACES.iter().any(|p| host == *p || host.ends_with(&format!(".{p}")))
        })
        .map(|word| word.trim_end_matches([',', '.', ')']).to_string())
}

/// Catatan dari Google sering berisi HTML.
fn without_tags(text: &str) -> String {
    let text = text
        .replace("<br>", "\n")
        .replace("<br/>", "\n")
        .replace("</p>", "\n")
        .replace("</li>", "\n");
    let mut inside = false;
    let plain: String = text
        .chars()
        .filter(|c| {
            let shown = !inside && *c != '<';
            inside = match c {
                '<' => true,
                '>' => false,
                _ => inside,
            };
            shown
        })
        .collect();
    let entities = [
        ("&nbsp;", " "),
        ("&lt;", "<"),
        ("&gt;", ">"),
        ("&quot;", "\""),
        ("&#39;", "'"),
        ("&amp;", "&"),
    ];
    entities.iter().fold(plain, |text, (from, to)| text.replace(from, to)).trim().to_string()
}

pub async fn watch(hub: Arc<Hub>) -> std::io::Result<()> {
    let (mut next, mut failures) = (0, 0);
    let mut last = json!({});
    let mut read_at = None;
    loop {
        let _ = tokio::time::timeout(LOOK, hub.agenda.wake.notified()).await;
        let forced = hub.agenda.forced.swap(false, Ordering::Relaxed);
        if !hub.feeds.wanted(KIND) && !hub.uses_prefix("acara") {
            continue;
        }
        if !hub.agenda.connected() {
            hub.feed(KIND, json!({ "login": true }));
            (last, read_at, next) = (json!({}), None, 0);
            continue;
        }
        let now = util::now();
        if forced || now >= next {
            let work = hub.clone();
            let answer = tokio::task::spawn_blocking(move || work.agenda.read(util::now()))
                .await
                .map_err(|e| e.to_string())
                .and_then(|a| a);
            match answer {
                Ok(found) => {
                    (last, read_at) = (found, Some(util::now()));
                    (next, failures) = (now + FRESH, 0);
                }
                Err(e) => {
                    crate::log!("kalender: {e}");
                    failures += 1;
                    next = now + (FRESH * failures).min(LONGEST_PAUSE);
                    last["problem"] = e.into();
                }
            }
            last["at"] = json!(read_at);
            hub.feed(KIND, last.clone());
        }
        publish(&hub, &last, now);
    }
}

/// `acara_nama` dan `acara_lagi`, untuk ditulis di tombol mana pun.
fn publish(hub: &Hub, agenda: &Value, now: i64) {
    let next = upcoming(agenda, now);
    let name = next.map_or(json!("Tidak ada acara"), |e| e["title"].clone());
    let left = next
        .and_then(|e| e["start"].as_i64())
        .map_or(String::new(), |at| util::time_left(at - now));
    hub.vars.set("acara_nama", name);
    hub.vars.set("acara_lagi", left.into());
}

/// Acara berjam yang belum mulai dan paling dekat.
pub fn upcoming(agenda: &Value, now: i64) -> Option<&Value> {
    agenda["events"]
        .as_array()?
        .iter()
        .find(|e| e["day"].is_null() && e["start"].as_i64().is_some_and(|at| at > now))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        google::{LOGIN_AGAIN, tests::connected},
        http::tests::serve,
        store::temp_store,
    };

    fn at(url: &str) -> Agenda {
        let service = Service {
            auth: format!("{url}/auth"),
            token: format!("{url}/token"),
            ..Service::new("Google Calendar", SCOPE, FILE)
        };
        Agenda::new(Login::new(service), url.into())
    }

    #[test]
    fn login_lalu_baca_acara() {
        let list = json!({ "items": [
            { "id": "aku@x", "summary": "Pribadi", "backgroundColor": "#9fe1e7", "selected": true },
            { "id": "libur", "summary": "Libur", "backgroundColor": "#000000" } ] });
        let events = json!({ "items": [
            { "id": "b", "summary": "Rapat mingguan", "start": { "dateTime": "2026-12-23T10:00:00+08:00" },
              "end": { "dateTime": "2026-12-23T11:00:00+08:00" }, "hangoutLink": "https://meet.google.com/abc",
              "description": "Bahas <b>rilis</b><br>dan anggaran &amp; jadwal" },
            { "id": "a", "summary": "Libur", "start": { "date": "2026-12-23" }, "end": { "date": "2026-12-24" } },
            { "id": "c", "status": "cancelled" },
            { "id": "d", "summary": "Ditolak", "start": { "date": "2026-12-23" }, "end": { "date": "2026-12-24" },
              "attendees": [{ "self": true, "responseStatus": "declined" }] } ] });
        let (url, server) = serve(vec![
            (200, json!({ "refresh_token": "tahan-lama", "access_token": "x" }).to_string()),
            (200, json!({ "access_token": "sebentar", "expires_in": 3600 }).to_string()),
            (200, list.to_string()),
            (200, events.to_string()),
        ]);
        let store = temp_store("kalender");
        let agenda = at(&url);
        let client = br#"{"installed":{"client_id":"klien","client_secret":"sandi"}}"#;
        // Browser pura-pura: membaca alamat izin lalu kembali membawa kode.
        let browse = |link: &str| {
            let field = |name: &str| {
                let from = link.split_once(&format!("{name}=")).unwrap().1;
                http::decode(from.split('&').next().unwrap())
            };
            assert_eq!(field("scope"), SCOPE);
            let (back, state) = (field("redirect_uri"), field("state"));
            std::thread::spawn(move || {
                assert_eq!(
                    http::get(&format!("{back}/?state=lain&code=x"), &[]).unwrap().status,
                    404
                );
                let page = http::get(&format!("{back}/?state={state}&code=4%2Fkode"), &[]).unwrap();
                assert!(String::from_utf8_lossy(&page.body).contains("tersambung"));
            });
            Ok(())
        };
        agenda.log_in(&store, client, browse).unwrap();
        assert!(agenda.connected());

        let now = util::unix_time("2026-12-23T09:00:00+08:00").unwrap();
        let found = agenda.read(now).unwrap();
        let titles: Vec<_> =
            found["events"].as_array().unwrap().iter().map(|e| &e["title"]).collect();
        assert_eq!(titles, ["Libur", "Rapat mingguan"]);
        assert_eq!(found["events"][0]["day"], "2026-12-23");
        assert_eq!(found["events"][1]["note"], "Bahas rilis\ndan anggaran & jadwal");
        assert_eq!(found["events"][1]["join"], true);
        assert_eq!(found["calendars"].as_array().unwrap().len(), 1);
        assert_eq!(upcoming(&found, now).unwrap()["title"], "Rapat mingguan");
        assert!(upcoming(&found, now + 7200).is_none());
        assert_eq!(agenda.next_link(now).unwrap(), "https://meet.google.com/abc");
        agenda.meetings.lock().unwrap().read = now + 7200;
        assert!(agenda.next_link(now + 7200).unwrap_err().contains("tidak ada meeting"));

        let seen = server.join().unwrap();
        assert!(seen[0].contains("code=4%2Fkode") && seen[0].contains("code_verifier="));
        assert!(seen[1].contains("refresh_token=tahan-lama"));
        assert!(seen[2].contains("Authorization: Bearer sebentar"));
        assert!(
            seen[3].starts_with("GET /calendars/aku%40x/events?timeMin=2026-11-15T01%3A00%3A00Z")
        );

        // Kuncinya tidak tersimpan terbuka, tetapi bisa dibuka lagi saat aplikasi dimulai ulang.
        let saved = std::fs::read_to_string(store.dir().join(FILE)).unwrap();
        assert!(!saved.contains("tahan-lama") && !saved.contains("sandi"));
        let again = Agenda::open(&store);
        assert!(String::from_utf8(again.login.client_file().unwrap()).unwrap().contains("klien"));
        again.log_out(&store).unwrap();
        assert!(!Agenda::open(&store).connected());
        let _ = std::fs::remove_dir_all(store.dir());
    }

    #[test]
    fn login_yang_dicabut_dijelaskan() {
        let (url, server) = serve(vec![(400, json!({ "error": "invalid_grant" }).to_string())]);
        let login = connected(&url, Service::new("Google Calendar", SCOPE, FILE));
        let agenda = Agenda::new(login, url);
        assert_eq!(agenda.read(1_797_967_800).unwrap_err(), LOGIN_AGAIN);
        server.join().unwrap();
        let store = temp_store("kalender-salah");
        assert!(
            agenda.log_in(&store, b"{\"web\":{}}", |_| Ok(())).unwrap_err().contains("Desktop")
        );
        let _ = std::fs::remove_dir_all(store.dir());
    }

    #[test]
    fn tautan_meeting_dikenali() {
        let link = |raw: Value| meeting(&raw);
        let zoom = "https://us02web.zoom.us/j/123?pwd=x";
        assert_eq!(link(json!({ "location": format!("Zoom: {zoom},") })).as_deref(), Some(zoom));
        assert_eq!(
            link(json!({ "description": format!("<a href=\"{zoom}\">x</a>") })).as_deref(),
            Some(zoom)
        );
        assert_eq!(link(json!({ "description": "https://zoom.us.jahat.com/j/1" })), None);
        assert_eq!(link(json!({ "hangoutLink": "file:///c:/x.exe" })), None);
        assert_eq!(link(json!({ "location": "Jalan Mawar 3" })), None);
    }
}
