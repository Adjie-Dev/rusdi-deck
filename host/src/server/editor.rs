use super::{
    screen::{self, FromScreen},
    share,
};
use crate::{
    actions::{Args, Origin, mouse},
    apps, audio, autostart, backup,
    deck::{Deck, Step},
    desktop,
    feeds::Screen,
    helper::{self, Files},
    hub::Hub,
    projects, util,
    weather::{self, Place},
};
use axum::{
    Router,
    extract::{
        Request, State,
        ws::{Message, WebSocket, WebSocketUpgrade},
    },
    http::{HeaderMap, StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::get,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    net::Ipv4Addr,
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::{
    net::TcpListener,
    sync::mpsc::{UnboundedSender, unbounded_channel},
    time::timeout,
};

const MAX_MESSAGE: usize = 4 * 1024 * 1024;
const GREETING: Duration = Duration::from_secs(10);

pub async fn serve(hub: Arc<Hub>) -> std::io::Result<()> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, super::EDITOR_PORT)).await?;
    let app =
        Router::new().route("/ws", get(upgrade)).with_state(hub).layer(middleware::from_fn(guard));
    axum::serve(listener, app).await
}

/// Hanya aplikasi editor yang boleh masuk. Browser selalu menyertakan `Origin`, jadi situs web
/// yang mencoba menyambung ke PC ini langsung ditolak.
async fn guard(request: Request, next: Next) -> Response {
    if allowed(request.headers()) {
        next.run(request).await
    } else {
        StatusCode::FORBIDDEN.into_response()
    }
}

fn allowed(headers: &HeaderMap) -> bool {
    let address = format!("127.0.0.1:{}", super::EDITOR_PORT);
    headers.get(header::HOST).is_some_and(|h| h == address.as_str())
        && !headers.contains_key(header::ORIGIN)
}

#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
enum FromEditor {
    Hello {
        key: String,
    },
    Save {
        deck: Deck,
    },
    SaveSound {
        file: String,
        props: Args,
    },
    Test {
        steps: Vec<Step>,
    },
    PlaySound {
        file: String,
    },
    PickFile {
        ask: u32,
    },
    ListApps {
        ask: u32,
    },
    ShareApp {
        ask: u32,
    },
    ListSpeakers {
        ask: u32,
    },
    ListWindows {
        ask: u32,
    },
    /// Letak mouse sekarang, untuk aksi yang memindahkannya ke sana.
    MousePlace {
        ask: u32,
    },
    /// Folder yang pernah dibuka di VS Code.
    ListProjects {
        ask: u32,
    },
    UseSpeaker {
        id: Option<String>,
    },
    SetLoudness {
        volume: f32,
    },
    SetAutostart {
        on: bool,
    },
    SaveLook {
        look: Args,
    },
    /// Lirik dicari di internet, jadi harus dinyalakan sendiri.
    SetLyrics {
        on: bool,
    },
    FindPlace {
        ask: u32,
        words: String,
    },
    /// Kota untuk widget cuaca yang tidak memilih kotanya sendiri.
    SetPlace {
        place: Place,
    },
    SetVar {
        name: String,
        value: Value,
    },
    RemoveVar {
        name: String,
    },
    DropSound {
        file: String,
    },
    /// `path` menunjuk berkas OAuth client dari Google Cloud.
    CalendarLogin {
        ask: u32,
        path: String,
    },
    CalendarLogout,
    DiscordLogin {
        ask: u32,
        client: String,
        secret: String,
    },
    DiscordLogout,
    /// Kabel suara maya dan mic yang ada di PC ini.
    ListCables {
        ask: u32,
    },
    SetToMic {
        route: audio::Route,
    },
    /// Setelan satu platform live, misalnya nama channel Twitch.
    LiveSet {
        ask: u32,
        from: String,
        fields: Value,
    },
    /// `path` hanya untuk YouTube kalau Google Calendar belum disambungkan.
    LiveLogin {
        ask: u32,
        from: String,
        #[serde(default)]
        client: String,
        #[serde(default)]
        path: String,
    },
    LiveLogout {
        from: String,
    },
    /// Nama scene, sumber, dan lainnya di OBS yang sedang terbuka.
    StudioList {
        ask: u32,
        what: String,
        #[serde(default)]
        of: String,
    },
    /// Voice channel yang bisa dipilih untuk sebuah tombol.
    DiscordChannels {
        ask: u32,
    },
    /// Memilih gambar dan huruf lewat jendela Windows.
    PickAssets {
        ask: u32,
    },
    /// Berkas atau folder yang diseret ke jendela.
    AddAssets {
        ask: u32,
        paths: Vec<String>,
    },
    /// Ikon seperti di Explorer, untuk tombol yang membuka aplikasi atau berkas.
    AppIcon {
        ask: u32,
        path: String,
    },
    /// Berkas suara yang diseret ke jendela.
    KeepPath {
        ask: u32,
        path: String,
    },
    RemoveAsset {
        id: String,
    },
    /// Menyimpan `data` beserta gambar yang dipakainya ke satu berkas.
    Export {
        ask: u32,
        name: String,
        data: Value,
    },
    /// Tanpa `path` pengguna memilih berkasnya sendiri.
    Import {
        ask: u32,
        #[serde(default)]
        path: Option<String>,
    },
    ListBackups {
        ask: u32,
    },
    BackUp {
        ask: u32,
    },
    Restore {
        ask: u32,
        name: String,
    },
    /// `reset` mengembalikan ke folder data Rusdi Deck.
    BackupDir {
        ask: u32,
        reset: bool,
    },
    OpenSounds,
    AddPhone,
    RemoveDevice {
        id: String,
    },
}

async fn upgrade(State(hub): State<Arc<Hub>>, ws: WebSocketUpgrade) -> Response {
    ws.max_message_size(MAX_MESSAGE).on_upgrade(move |ws| session(ws, hub))
}

async fn session(mut ws: WebSocket, hub: Arc<Hub>) {
    // Kunci hanya diketahui editor yang dijalankan oleh program ini.
    let hello = timeout(GREETING, receive(&mut ws)).await;
    let Ok(Some(Ok(Incoming::Editor(FromEditor::Hello { key })))) = hello else { return };
    if !util::same_bytes(key.as_bytes(), hub.editor_key.as_bytes()) {
        send(&mut ws, json!({ "t": "denied" })).await;
        return;
    }

    let _viewer = hub.editor_joined();
    let screen = Screen::open(&hub);
    let mut edits = hub.edits();
    let mut push = hub.subscribe();
    let (replies, mut direct) = unbounded_channel();
    let origin = Origin { hub: hub.clone(), phone: replies.clone(), depth: 0 };
    let vars = json!({ "t": "vars", "set": hub.vars.all() });
    if !send(&mut ws, hub.editor_state()).await || !send(&mut ws, vars).await {
        return;
    }
    loop {
        tokio::select! {
            message = receive(&mut ws) => {
                let result = match message {
                    None => break,
                    Some(Err(e)) => Err(e),
                    Some(Ok(Incoming::Editor(message))) => handle(message, &origin, &replies),
                    Some(Ok(Incoming::Screen(message))) => {
                        screen::handle(message, &origin, &screen);
                        Ok(())
                    }
                };
                if let Err(e) = result {
                    let _ = replies.send(json!({ "t": "notice", "text": e }));
                }
            }
            Some(reply) = direct.recv() => {
                // Perintah untuk HP yang dicoba dari jendela PC berlaku di HP yang tersambung.
                if reply["t"] == "phone" {
                    hub.broadcast(reply);
                    continue;
                }
                if !send(&mut ws, reply).await { break }
            }
            // Nilai PC dan suara yang sedang berbunyi, sama dengan yang diterima HP.
            Ok(text) = push.recv() => {
                if ws.send(Message::Text(text.as_ref().into())).await.is_err() { break }
            }
            _ = edits.recv() => {
                if !send(&mut ws, hub.editor_state()).await { break }
            }
        }
    }
}

fn handle(
    message: FromEditor,
    origin: &Origin,
    replies: &UnboundedSender<Value>,
) -> Result<(), String> {
    let hub = &origin.hub;
    match message {
        FromEditor::Hello { .. } => {}
        FromEditor::Save { deck } => {
            hub.save_deck(deck).map_err(|e| format!("Belum tersimpan: {e}"))?;
        }
        FromEditor::SaveSound { file, props } => hub.save_sound(file, props)?,
        FromEditor::Test { steps } => origin.run(steps),
        FromEditor::PlaySound { file } => hub.play_file(&file)?,
        FromEditor::CalendarLogin { ask, path } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || {
                let done = std::fs::read(&path).map_err(|e| e.to_string()).and_then(|client| {
                    hub.agenda.log_in(&hub.store, &client, |link| helper::open(link, ""))
                });
                hub.state_changed();
                let _ = replies.send(json!({ "t": "answer", "ask": ask,
                    "value": done.err().unwrap_or_default() }));
            });
        }
        FromEditor::CalendarLogout => {
            hub.agenda.log_out(&hub.store)?;
            hub.state_changed();
        }
        FromEditor::DiscordLogin { ask, client, secret } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move {
                let done = hub.discord.log_in(&hub.store, &client, &secret).await;
                hub.state_changed();
                let _ = replies.send(json!({ "t": "answer", "ask": ask,
                    "value": done.err().unwrap_or_default() }));
            });
        }
        FromEditor::SetToMic { route } => hub.set_to_mic(route)?,
        FromEditor::ListCables { ask } => {
            let replies = replies.clone();
            tokio::task::spawn_blocking(move || {
                audio::init_com();
                let name = |d: &audio::Device| json!({ "id": d.id, "name": d.name });
                let cables: Vec<_> = audio::cables()
                    .iter()
                    .map(|(fill, mic)| json!({ "id": fill.id, "name": fill.name, "mic": mic.name }))
                    .collect();
                let mics: Vec<_> =
                    audio::microphones().unwrap_or_default().iter().map(name).collect();
                let value = json!({ "cables": cables, "mics": mics });
                let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": value }));
            });
        }
        FromEditor::DiscordLogout => {
            hub.discord.log_out(&hub.store)?;
            hub.state_changed();
        }
        FromEditor::LiveSet { ask, from, fields } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || {
                let done = hub.live.set(&hub.store, &from, &fields);
                hub.state_changed();
                let _ = replies.send(json!({ "t": "answer", "ask": ask,
                    "value": done.err().unwrap_or_default() }));
            });
        }
        FromEditor::LiveLogin { ask, from, client, path } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || {
                let file = match path.is_empty() {
                    true => hub.agenda.login().client_file(),
                    false => std::fs::read(&path).ok(),
                };
                let browse = |link: &str| helper::open(link, "");
                let done = hub.live.log_in(&hub.store, &from, &client, file, browse);
                hub.state_changed();
                let _ = replies.send(json!({ "t": "answer", "ask": ask,
                    "value": done.err().unwrap_or_default() }));
            });
        }
        FromEditor::LiveLogout { from } => {
            hub.live.log_out(&hub.store, &from)?;
            hub.state_changed();
        }
        FromEditor::StudioList { ask, what, of } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move {
                answer(&replies, ask, hub.studio.list(what, of).await.map(Value::from));
            });
        }
        FromEditor::DiscordChannels { ask } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move { answer(&replies, ask, hub.discord.channels().await) });
        }
        FromEditor::DropSound { file } => hub.drop_sound(&file)?,
        FromEditor::PickFile { ask } => {
            let replies = replies.clone();
            tokio::spawn(async move {
                let path = helper::pick_files(Files::Any).await.pop();
                let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": path }));
            });
        }
        FromEditor::ListApps { ask } => {
            let replies = replies.clone();
            tokio::task::spawn_blocking(move || {
                let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": apps::list() }));
            });
        }
        FromEditor::ShareApp { ask } => {
            let address = share::open(hub).inspect_err(|e| crate::log!("{e}")).ok();
            let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": address }));
        }
        FromEditor::ListWindows { ask } => {
            let replies = replies.clone();
            tokio::task::spawn_blocking(move || {
                let value = desktop::open_apps();
                let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": value }));
            });
        }
        FromEditor::MousePlace { ask } => {
            reply(replies, ask, json!(mouse::place().map(|(x, y)| json!({ "x": x, "y": y }))));
        }
        FromEditor::ListProjects { ask } => {
            let replies = replies.clone();
            tokio::task::spawn_blocking(move || reply(&replies, ask, projects::list()));
        }
        FromEditor::ListSpeakers { ask } => {
            let (replies, chosen) = (replies.clone(), hub.speaker());
            tokio::task::spawn_blocking(move || {
                let found: Vec<_> = audio::speakers()
                    .unwrap_or_default()
                    .into_iter()
                    .map(|s| json!({ "id": s.id, "name": s.name }))
                    .collect();
                let value = json!({ "chosen": chosen, "speakers": found });
                let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": value }));
            });
        }
        FromEditor::UseSpeaker { id } => hub.use_speaker(id),
        FromEditor::SetLoudness { volume } => hub.set_loudness(volume)?,
        FromEditor::SetAutostart { on } => {
            autostart::set(on)?;
            hub.refresh_editor();
        }
        FromEditor::SaveLook { look } => hub.save_look(look)?,
        FromEditor::SetLyrics { on } => hub.set_lyrics(on)?,
        FromEditor::SetPlace { place } => hub.set_place(place)?,
        FromEditor::FindPlace { ask, words } => {
            let replies = replies.clone();
            tokio::task::spawn_blocking(move || answer(&replies, ask, weather::find(&words)));
        }
        FromEditor::SetVar { name, value } => hub.set_var(&name, value)?,
        FromEditor::RemoveVar { name } => hub.remove_var(&name)?,
        FromEditor::PickAssets { ask } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move {
                let paths = helper::pick_files(Files::Assets).await;
                bring_assets(hub, replies, ask, paths).await;
            });
        }
        FromEditor::AddAssets { ask, paths } => {
            tokio::spawn(bring_assets(hub.clone(), replies.clone(), ask, paths));
        }
        FromEditor::AppIcon { ask, path } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || {
                let icon = hub.assets.icon_of(&hub.store, &path);
                let id = icon.inspect_err(|e| crate::log!("ikon {path} tidak terbaca: {e}"));
                hub.state_changed();
                reply(&replies, ask, json!(id.ok().map(|a| a.id)));
            });
        }
        FromEditor::KeepPath { ask, path } => {
            let size = std::fs::metadata(&path).map_err(|e| e.to_string())?.len();
            answer(replies, ask, hub.keep_path(path.as_ref(), size).map(Value::from));
        }
        FromEditor::RemoveAsset { id } => {
            hub.assets.remove(&hub.store, &id)?;
            hub.state_changed();
        }
        FromEditor::Export { ask, name, data } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move {
                let Some(path) = helper::save_as(&name).await else {
                    return reply(&replies, ask, Value::Null);
                };
                let saved = blocking(move || {
                    std::fs::write(&path, hub.assets.pack(&data).to_string())
                        .map(|()| path)
                        .map_err(|e| e.to_string())
                });
                answer(&replies, ask, saved.await.map(Value::from));
            });
        }
        FromEditor::Import { ask, path } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move {
                let picked = match path {
                    Some(path) => Some(path),
                    None => helper::pick_files(Files::Shared).await.pop(),
                };
                let Some(path) = picked else {
                    return reply(&replies, ask, Value::Null);
                };
                let read = blocking(move || {
                    let text = std::fs::read(&path).map_err(|e| e.to_string())?;
                    let data = hub.assets.unpack(&hub.store, &text)?;
                    hub.state_changed();
                    Ok(data)
                });
                answer(&replies, ask, read.await);
            });
        }
        FromEditor::ListBackups { ask } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || reply(&replies, ask, backup::list(&hub)));
        }
        FromEditor::BackUp { ask } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || {
                answer(&replies, ask, backup::now(&hub).map(Value::from));
            });
        }
        FromEditor::Restore { ask, name } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::task::spawn_blocking(move || {
                answer(&replies, ask, backup::restore(&hub, &name).map(|()| true.into()));
            });
        }
        FromEditor::BackupDir { ask, reset } => {
            let (hub, replies) = (hub.clone(), replies.clone());
            tokio::spawn(async move {
                let dir = if reset { None } else { helper::pick_folder().await };
                if !reset && dir.is_none() {
                    return reply(&replies, ask, Value::Null);
                }
                let set = blocking(move || {
                    hub.use_backup_dir(dir.map(Into::into))?;
                    backup::now(&hub)
                });
                answer(&replies, ask, set.await.map(|_| true.into()));
            });
        }
        FromEditor::OpenSounds => {
            let dir = hub.sounds_dir.to_string_lossy().into_owned();
            tokio::task::spawn_blocking(move || helper::open(&dir, ""));
        }
        FromEditor::AddPhone => hub.devices.lock().unwrap().open_pairing(Instant::now()),
        FromEditor::RemoveDevice { id } => hub.remove_device(&id)?,
    }
    Ok(())
}

fn reply(replies: &UnboundedSender<Value>, ask: u32, value: Value) {
    let _ = replies.send(json!({ "t": "answer", "ask": ask, "value": value }));
}

/// Kegagalan tampil sebagai pemberitahuan, dan jawabannya kosong.
fn answer(replies: &UnboundedSender<Value>, ask: u32, result: Result<Value, String>) {
    if let Err(e) = &result {
        let _ = replies.send(json!({ "t": "notice", "text": e }));
    }
    reply(replies, ask, result.unwrap_or_default());
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> Result<T, String> + Send + 'static,
) -> Result<T, String> {
    tokio::task::spawn_blocking(work).await.map_err(|e| e.to_string())?
}

async fn bring_assets(
    hub: Arc<Hub>,
    replies: UnboundedSender<Value>,
    ask: u32,
    paths: Vec<String>,
) {
    let work = move || {
        let done = hub.assets.add(&hub.store, &paths);
        hub.state_changed();
        Ok(done)
    };
    let (added, problem) = blocking(work).await.unwrap_or_default();
    if let Some(problem) = problem {
        let _ = replies.send(json!({ "t": "notice", "text": problem }));
    }
    reply(&replies, ask, json!(added));
}

enum Incoming {
    Screen(FromScreen),
    Editor(FromEditor),
}

async fn receive(ws: &mut WebSocket) -> Option<Result<Incoming, String>> {
    loop {
        match ws.recv().await? {
            Ok(Message::Text(text)) => {
                let message = serde_json::from_str(&text).map(Incoming::Screen);
                let message =
                    message.or_else(|_| serde_json::from_str(&text).map(Incoming::Editor));
                return Some(message.map_err(|e| e.to_string()));
            }
            Ok(Message::Ping(_) | Message::Pong(_)) => {}
            _ => return None,
        }
    }
}

async fn send(ws: &mut WebSocket, message: Value) -> bool {
    ws.send(Message::Text(message.to_string().into())).await.is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    #[test]
    fn situs_web_ditolak() {
        let with = |host: &'static str, origin: Option<&'static str>| {
            let mut h = HeaderMap::new();
            h.insert(header::HOST, HeaderValue::from_static(host));
            if let Some(o) = origin {
                h.insert(header::ORIGIN, HeaderValue::from_static(o));
            }
            allowed(&h)
        };
        assert!(with("127.0.0.1:47801", None));
        assert!(!with("127.0.0.1:47801", Some("http://127.0.0.1:47801")));
        assert!(!with("127.0.0.1:47801", Some("null")));
        assert!(!with("contoh.com:47801", None));
        assert!(!allowed(&HeaderMap::new()));
    }
}
