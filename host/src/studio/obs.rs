//! OBS Studio lewat WebSocket bawaannya (protokol 5).

use super::{
    Backend, Command, Item, News, Sound, State,
    wire::{Pipe, Wire},
};
use crate::util;
use serde::Deserialize;
use serde_json::{Value, json};
use std::path::PathBuf;
use tokio::net::TcpStream;

/// Umum, setelan, scene, suara, filter, rekaman, sumber, dan tampilan OBS.
const EVENTS: u32 = 1 | 1 << 1 | 1 << 2 | 1 << 3 | 1 << 5 | 1 << 6 | 1 << 7 | 1 << 10;
const OLDEST_KEPT: i64 = 1500;

#[derive(Default, Deserialize)]
#[serde(default)]
struct Config {
    server_enabled: bool,
    server_port: u16,
    auth_required: bool,
    server_password: String,
}

impl Config {
    /// Setelan yang ditulis OBS sendiri, jadi sandinya tidak perlu diketik ulang.
    fn read() -> Option<Self> {
        let folder = PathBuf::from(std::env::var_os("APPDATA")?);
        let path = folder.join(r"obs-studio\plugin_config\obs-websocket\config.json");
        serde_json::from_slice(&std::fs::read(path).ok()?).ok()
    }
}

/// Kenapa tidak ada yang bisa dihubungi.
pub fn missing() -> String {
    match Config::read() {
        Some(config) if !config.server_enabled => {
            "OBS belum bisa dihubungi. Di OBS, buka Tools, WebSocket Server Settings, \
             lalu centang Enable WebSocket server."
        }
        _ => "OBS atau Streamlabs tidak terbuka",
    }
    .into()
}

pub struct Obs {
    wire: Wire,
    count: u64,
    /// Waktu mulai yang sudah dihitung, supaya tidak bergeser beberapa milidetik tiap dibaca.
    since: [i64; 2],
}

/// `None` kalau OBS tidak terbuka atau WebSocket-nya belum dinyalakan.
pub async fn connect() -> Result<Option<Obs>, String> {
    let Some(config) = Config::read().filter(|c| c.server_enabled) else { return Ok(None) };
    let port = if config.server_port == 0 { 4455 } else { config.server_port };
    let Ok(stream) = TcpStream::connect(("127.0.0.1", port)).await else { return Ok(None) };
    let password = if config.auth_required { config.server_password } else { String::new() };
    Obs::open(stream, &password).await.map(Some)
}

fn answer_to(password: &str, hello: &Value) -> Option<String> {
    let text = |key: &str| hello["authentication"][key].as_str();
    let secret = util::base64(&util::sha256(format!("{password}{}", text("salt")?).as_bytes()));
    let whole = format!("{secret}{}", text("challenge")?);
    Some(util::base64(&util::sha256(whole.as_bytes())))
}

fn name(value: &Value) -> String {
    value.as_str().unwrap_or_default().into()
}

fn names<'a>(list: &'a Value, key: &'a str) -> impl DoubleEndedIterator<Item = String> + 'a {
    let list = list.as_array().map(Vec::as_slice).unwrap_or_default();
    list.iter().filter_map(move |item| {
        let item = if key.is_empty() { item } else { &item[key] };
        item.as_str().map(Into::into)
    })
}

/// Penggeser volume di OBS tidak lurus. Pangkat tiga paling mendekati yang didengar telinga.
fn to_percent(mul: f64) -> f64 {
    (mul.max(0.0).cbrt() * 100.0).round().min(100.0)
}

fn to_mul(percent: f64) -> f64 {
    (percent.clamp(0.0, 100.0) / 100.0).powi(3)
}

impl Obs {
    async fn open(stream: impl Pipe, password: &str) -> Result<Self, String> {
        let (socket, _) = tokio_tungstenite::client_async("ws://127.0.0.1/", stream)
            .await
            .map_err(|e| format!("OBS menolak sambungan: {e}"))?;
        let mut wire = Wire::socket(socket);
        let hello = wire.next().await?;
        let mut identify = json!({ "rpcVersion": 1, "eventSubscriptions": EVENTS });
        if let Some(answer) = answer_to(password, &hello["d"]) {
            identify["authentication"] = answer.into();
        }
        let message = json!({ "op": 1, "d": identify });
        wire.ask(&message, |m| m["op"] == 2)
            .await
            .map_err(|e| format!("OBS menolak login: {e}"))?;
        Ok(Self { wire, count: 0, since: [0; 2] })
    }

    async fn ask(&mut self, request: &str, data: Value) -> Result<Value, String> {
        self.count += 1;
        let id = self.count.to_string();
        let message = json!({ "op": 6, "d": {
            "requestType": request, "requestId": id, "requestData": data,
        } });
        let mut answer =
            self.wire.ask(&message, |m| m["op"] == 7 && m["d"]["requestId"] == id.as_str()).await?;
        let status = &answer["d"]["requestStatus"];
        if status["result"] == true {
            return Ok(answer["d"]["responseData"].take());
        }
        Err(match status["comment"].as_str() {
            Some(why) => format!("OBS menolak: {why}"),
            None => format!("OBS menolak {request} (kode {})", status["code"]),
        })
    }

    /// Beberapa pertanyaan sekaligus. Yang gagal jawabannya `Null`.
    async fn ask_all(&mut self, all: Vec<(&str, Value)>) -> Result<Vec<Value>, String> {
        self.count += 1;
        let id = self.count.to_string();
        let requests: Vec<_> = all
            .iter()
            .map(|(kind, data)| json!({ "requestType": kind, "requestData": data }))
            .collect();
        let message = json!({ "op": 8, "d": { "requestId": id, "requests": requests } });
        let mut answer =
            self.wire.ask(&message, |m| m["op"] == 9 && m["d"]["requestId"] == id.as_str()).await?;
        let results = answer["d"]["results"].as_array_mut().ok_or("jawaban OBS tidak lengkap")?;
        Ok(results
            .iter_mut()
            .map(|r| {
                if r["requestStatus"]["result"] == true {
                    r["responseData"].take()
                } else {
                    Value::Null
                }
            })
            .collect())
    }

    fn started(&mut self, which: usize, status: &Value) -> i64 {
        let since = util::now_ms() - status["outputDuration"].as_f64().unwrap_or_default() as i64;
        if (since - self.since[which]).abs() > OLDEST_KEPT {
            self.since[which] = since;
        }
        self.since[which]
    }

    async fn items(&mut self, scene: &str) -> Result<Vec<Item>, String> {
        let list = self.ask("GetSceneItemList", json!({ "sceneName": scene })).await?;
        let all = list["sceneItems"].as_array().map(Vec::as_slice).unwrap_or_default();
        let item = |i: &Value| Item {
            id: i["sceneItemId"].clone(),
            name: name(&i["sourceName"]),
            on: i["sceneItemEnabled"] == true,
        };
        // OBS menyebut yang paling belakang lebih dulu.
        Ok(all.iter().rev().map(item).collect())
    }

    async fn switch(&mut self, output: &str, to: Option<bool>) -> Result<(), String> {
        let how = match to {
            None => "Toggle",
            Some(true) => "Start",
            Some(false) => "Stop",
        };
        self.ask(&format!("{how}{output}"), json!({})).await.map(|_| ())
    }
}

impl Backend for Obs {
    async fn look(&mut self) -> Result<State, String> {
        let first = [
            "GetSceneList",
            "GetRecordStatus",
            "GetStreamStatus",
            "GetReplayBufferStatus",
            "GetVirtualCamStatus",
            "GetStudioModeEnabled",
            "GetInputList",
        ];
        let answers = self.ask_all(first.map(|kind| (kind, json!({}))).to_vec()).await?;
        let [scenes, rec, live, replay, camera, studio, inputs] = &answers[..] else {
            return Err("jawaban OBS tidak lengkap".into());
        };
        let scene = name(&scenes["currentProgramSceneName"]);
        let inputs: Vec<_> = names(&inputs["inputs"], "inputName").collect();
        let ask = |input: &String| {
            let of = json!({ "inputName": input });
            [("GetInputMute", of.clone()), ("GetInputVolume", of)]
        };
        let heard = self.ask_all(inputs.iter().flat_map(ask).collect()).await?;
        // Sumber tanpa suara, misalnya gambar, menolak pertanyaannya.
        let sounds = inputs.into_iter().zip(heard.chunks_exact(2)).filter_map(|(input, about)| {
            Some(Sound {
                id: input.clone(),
                name: input,
                muted: about[0]["inputMuted"].as_bool()?,
                volume: to_percent(about[1]["inputVolumeMul"].as_f64()?),
            })
        });
        Ok(State {
            app: "OBS",
            scenes: names(&scenes["scenes"], "sceneName").rev().collect(),
            items: self.items(&scene).await?,
            scene,
            sounds: sounds.collect(),
            live: live["outputActive"] == true,
            rec: rec["outputActive"] == true,
            paused: rec["outputPaused"] == true,
            replay: replay["outputActive"].as_bool(),
            camera: camera["outputActive"].as_bool(),
            studio_mode: studio["studioModeEnabled"] == true,
            live_since: self.started(0, live),
            rec_since: self.started(1, rec),
            rec_time: rec["outputDuration"].as_f64().unwrap_or_default() as i64,
            ..State::default()
        })
    }

    async fn measure(&mut self, state: &mut State) -> Result<(), String> {
        let asked = vec![("GetStats", json!({})), ("GetStreamStatus", json!({}))];
        let answers = self.ask_all(asked).await?;
        let number = |from: &Value, key: &str| from[key].as_f64();
        state.fps = number(&answers[0], "activeFps").map(f64::round);
        state.free = number(&answers[0], "availableDiskSpace").map(|mb| (mb / 1024.0).round());
        let (lost, all) =
            (number(&answers[1], "outputSkippedFrames"), number(&answers[1], "outputTotalFrames"));
        state.lost = lost
            .zip(all)
            .filter(|(_, all)| state.live && *all > 0.0)
            .map(|(lost, all)| (lost / all * 1000.0).round() / 10.0);
        Ok(())
    }

    async fn run(&mut self, command: &Command, state: &State) -> Result<(), String> {
        let (request, data) = match command {
            Command::Record { to } => return self.switch("Record", *to).await,
            Command::Live { to } => return self.switch("Stream", *to).await,
            Command::Replay { to } => return self.switch("ReplayBuffer", *to).await,
            Command::Camera { to } => return self.switch("VirtualCam", *to).await,
            Command::Pause { to: None } => ("ToggleRecordPause", json!({})),
            Command::Pause { to: Some(true) } => ("PauseRecord", json!({})),
            Command::Pause { to: Some(false) } => ("ResumeRecord", json!({})),
            Command::Scene { name } => ("SetCurrentProgramScene", json!({ "sceneName": name })),
            Command::SaveReplay => ("SaveReplayBuffer", json!({})),
            Command::Item { scene, name, to } => {
                let scene = scene.as_ref().filter(|s| !s.is_empty()).unwrap_or(&state.scene);
                let items = self.items(scene).await?;
                let item = items.iter().find(|i| i.name == *name);
                let item = item.ok_or_else(|| format!("{name} tidak ada di scene {scene}"))?;
                let data = json!({
                    "sceneName": scene, "sceneItemId": item.id, "sceneItemEnabled": to.unwrap_or(!item.on),
                });
                ("SetSceneItemEnabled", data)
            }
            Command::Mute { name, to: None } => ("ToggleInputMute", json!({ "inputName": name })),
            Command::Mute { name, to: Some(muted) } => {
                ("SetInputMute", json!({ "inputName": name, "inputMuted": muted }))
            }
            Command::Volume { name, set } => {
                ("SetInputVolume", json!({ "inputName": name, "inputVolumeMul": to_mul(*set) }))
            }
            Command::Filter { source, name, to } => {
                let of = json!({ "sourceName": source, "filterName": name });
                let on = match to {
                    Some(on) => *on,
                    None => self.ask("GetSourceFilter", of.clone()).await?["filterEnabled"] != true,
                };
                let mut data = of;
                data["filterEnabled"] = on.into();
                ("SetSourceFilterEnabled", data)
            }
            Command::Text { name, text } => (
                "SetInputSettings",
                json!({ "inputName": name, "inputSettings": { "text": text } }),
            ),
            Command::Media { name, what } => {
                let action = format!("OBS_WEBSOCKET_MEDIA_INPUT_ACTION_{}", what.to_uppercase());
                ("TriggerMediaInputAction", json!({ "inputName": name, "mediaAction": action }))
            }
            Command::Reload { name } => {
                let data = json!({ "inputName": name, "propertyName": "refreshnocache" });
                ("PressInputPropertiesButton", data)
            }
            Command::Collection { name } => {
                ("SetCurrentSceneCollection", json!({ "sceneCollectionName": name }))
            }
            Command::Profile { name } => ("SetCurrentProfile", json!({ "profileName": name })),
            Command::StudioMode { to } => {
                let on = to.unwrap_or(!state.studio_mode);
                ("SetStudioModeEnabled", json!({ "studioModeEnabled": on }))
            }
            Command::Cut => ("TriggerStudioModeTransition", json!({})),
            Command::Chapter => ("CreateRecordChapter", json!({})),
            Command::Screenshot { folder } => {
                let folder = match folder.trim() {
                    "" => {
                        name(&self.ask("GetRecordDirectory", json!({})).await?["recordDirectory"])
                    }
                    folder => folder.into(),
                };
                let stamp = util::local_stamp().replace(':', ".");
                let file = PathBuf::from(folder).join(format!("{} {stamp}.png", state.scene));
                let data = json!({
                    "sourceName": state.scene, "imageFormat": "png", "imageFilePath": file,
                });
                ("SaveSourceScreenshot", data)
            }
            Command::Raw { request, data } => (request.trim(), data.clone()),
        };
        self.ask(request, data).await.map(|_| ())
    }

    async fn list(&mut self, what: &str, of: &str) -> Result<Vec<String>, String> {
        let (request, data, list, key) = match what {
            "scenes" => ("GetSceneList", json!({}), "scenes", "sceneName"),
            "items" => {
                let state = self.look().await?;
                let scene = if of.is_empty() { &state.scene } else { of };
                return Ok(self.items(scene).await?.into_iter().map(|i| i.name).collect());
            }
            "sounds" => return Ok(self.look().await?.sounds.into_iter().map(|s| s.name).collect()),
            "sources" => {
                let inputs = self.ask("GetInputList", json!({})).await?;
                let scenes = self.ask("GetSceneList", json!({})).await?;
                let inputs = names(&inputs["inputs"], "inputName");
                return Ok(inputs.chain(names(&scenes["scenes"], "sceneName").rev()).collect());
            }
            "filters" => {
                ("GetSourceFilterList", json!({ "sourceName": of }), "filters", "filterName")
            }
            "collections" => ("GetSceneCollectionList", json!({}), "sceneCollections", ""),
            "profiles" => ("GetProfileList", json!({}), "profiles", ""),
            _ => return Err(format!("daftar {what} tidak dikenal")),
        };
        let answer = self.ask(request, data).await?;
        let mut all: Vec<_> = names(&answer[list], key).collect();
        if what == "scenes" {
            all.reverse();
        }
        Ok(all)
    }

    async fn next(&mut self) -> Result<News, String> {
        let message = self.wire.next().await?;
        if message["op"] != 5 {
            return Ok(News::Nothing);
        }
        let data = &message["d"]["eventData"];
        Ok(match message["d"]["eventType"].as_str().unwrap_or_default() {
            "ExitStarted" => return Err("OBS ditutup".into()),
            "InputVolumeChanged" => News::Sound {
                name: name(&data["inputName"]),
                volume: data["inputVolumeMul"].as_f64().map(to_percent),
                muted: None,
            },
            "InputMuteStateChanged" => News::Sound {
                name: name(&data["inputName"]),
                volume: None,
                muted: data["inputMuted"].as_bool(),
            },
            "SceneItemListReindexed" | "SourceFilterListReindexed" | "VendorEvent" => News::Nothing,
            _ => News::Stale,
        })
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use crate::studio::{Order, follow};
    use futures_util::{SinkExt, StreamExt};
    use std::{
        cell::Cell,
        sync::{Arc, Mutex},
    };
    use tokio::{
        io::DuplexStream,
        sync::{Notify, mpsc::unbounded_channel, oneshot},
    };
    use tokio_tungstenite::tungstenite::Message;

    #[test]
    fn jawaban_sandi_sama_dengan_contoh_resmi() {
        let hello = json!({ "authentication": {
            "challenge": "+IxH4CnCiqpX1rM9scsNynZzbOe4KhDeYcTNS3PDaeY=",
            "salt": "lM1GncleQOaCu9lT1yeUZhFYnqhsLLP1G5lAGo3ixaI=",
        } });
        let answer = answer_to("supersecretpassword", &hello).unwrap();
        assert_eq!(answer, "1Ct943GAT+6YQUUX47Ia/ncufilbe6+oD6lY+5kaCu4=");
        assert_eq!(answer_to("x", &json!({})), None);
    }

    #[test]
    fn volume_bolak_balik() {
        assert_eq!((to_percent(1.0), to_percent(0.0), to_mul(100.0)), (100.0, 0.0, 1.0));
        assert_eq!(to_percent(to_mul(42.0)), 42.0);
        assert_eq!(to_percent(7.9), 100.0);
    }

    struct World {
        scene: &'static str,
        rec: bool,
        camera_on: bool,
        muted: bool,
        asked: Vec<(String, Value)>,
    }

    fn reply(world: &mut World, kind: &str, data: &Value) -> Option<Value> {
        world.asked.push((kind.into(), data.clone()));
        Some(match kind {
            "GetSceneList" => json!({
                "currentProgramSceneName": world.scene,
                "scenes": [{ "sceneName": "Istirahat" }, { "sceneName": "Main" }],
            }),
            "GetRecordStatus" => {
                json!({ "outputActive": world.rec, "outputPaused": false, "outputDuration": 65_000 })
            }
            "GetStreamStatus" => json!({ "outputActive": false, "outputDuration": 0 }),
            "GetVirtualCamStatus" => json!({ "outputActive": false }),
            "GetStudioModeEnabled" => json!({ "studioModeEnabled": false }),
            "GetInputList" => {
                json!({ "inputs": [{ "inputName": "Mic" }, { "inputName": "Webcam" }] })
            }
            "GetInputMute" if data["inputName"] == "Mic" => json!({ "inputMuted": world.muted }),
            "GetInputVolume" if data["inputName"] == "Mic" => json!({ "inputVolumeMul": 0.125 }),
            "GetSceneItemList" => json!({ "sceneItems": [
                { "sceneItemId": 1, "sourceName": "Game", "sceneItemEnabled": true },
                { "sceneItemId": 2, "sourceName": "Webcam", "sceneItemEnabled": world.camera_on },
            ] }),
            "SetCurrentProgramScene" => {
                world.scene = if data["sceneName"] == "Main" { "Main" } else { "Istirahat" };
                Value::Null
            }
            "ToggleRecord" => {
                world.rec = !world.rec;
                Value::Null
            }
            "SetSceneItemEnabled" => {
                world.camera_on = data["sceneItemEnabled"] == true;
                Value::Null
            }
            "GetStats" => json!({ "activeFps": 59.98, "availableDiskSpace": 204_800.0 }),
            "GetSourceFilter" => json!({ "filterEnabled": true }),
            "SetSourceFilterEnabled" => Value::Null,
            _ => return None,
        })
    }

    /// OBS tiruan. `news` adalah kabar yang dikirim tanpa diminta.
    async fn fake(
        pipe: DuplexStream,
        world: Arc<Mutex<World>>,
        mut news: tokio::sync::mpsc::UnboundedReceiver<Value>,
    ) {
        let mut socket = tokio_tungstenite::accept_async(pipe).await.unwrap();
        let hello =
            json!({ "op": 0, "d": { "authentication": { "challenge": "c", "salt": "s" } } });
        socket.send(Message::text(hello.to_string())).await.unwrap();
        let right = answer_to("rahasia", &hello["d"]).unwrap();
        loop {
            let message = tokio::select! {
                message = socket.next() => message,
                Some(news) = news.recv() => {
                    socket.send(Message::text(json!({ "op": 5, "d": news }).to_string())).await.unwrap();
                    continue;
                }
            };
            let Some(Ok(Message::Text(text))) = message else { return };
            let message: Value = serde_json::from_str(&text).unwrap();
            let d = &message["d"];
            let one = |d: &Value| {
                let kind = d["requestType"].as_str().unwrap();
                let data = reply(&mut world.lock().unwrap(), kind, &d["requestData"]);
                let status = match &data {
                    Some(_) => json!({ "result": true, "code": 100 }),
                    None => {
                        json!({ "result": false, "code": 600, "comment": "No source was found" })
                    }
                };
                json!({ "requestId": d["requestId"], "requestStatus": status, "responseData": data })
            };
            let answer = match message["op"].as_u64().unwrap() {
                1 if d["authentication"] != right.as_str() => {
                    let _ = socket.close(None).await;
                    return;
                }
                1 => json!({ "op": 2, "d": { "negotiatedRpcVersion": 1 } }),
                6 => json!({ "op": 7, "d": one(d) }),
                _ => {
                    let results: Vec<_> =
                        d["requests"].as_array().unwrap().iter().map(one).collect();
                    json!({ "op": 9, "d": { "requestId": d["requestId"], "results": results } })
                }
            };
            socket.send(Message::text(answer.to_string())).await.unwrap();
        }
    }

    fn block<T>(work: impl Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap().block_on(work)
    }

    fn world() -> Arc<Mutex<World>> {
        let world =
            World { scene: "Main", rec: false, camera_on: true, muted: false, asked: vec![] };
        Arc::new(Mutex::new(world))
    }

    #[test]
    fn sandi_salah_ditolak() {
        block(async {
            let (ours, theirs) = tokio::io::duplex(1 << 16);
            let (_news, inbox) = unbounded_channel();
            tokio::spawn(fake(theirs, world(), inbox));
            assert!(Obs::open(ours, "salah").await.is_err());
        });
    }

    #[test]
    fn keadaan_perintah_dan_kabar_obs() {
        block(async {
            let world = world();
            let (ours, theirs) = tokio::io::duplex(1 << 16);
            let (news, inbox) = unbounded_channel();
            tokio::spawn(fake(theirs, world.clone(), inbox));
            let obs = Obs::open(ours, "rahasia").await.unwrap();

            let (orders, mut incoming) = unbounded_channel();
            let (wake, still) = (Notify::new(), Cell::new(true));
            let shown: Mutex<Vec<State>> = Mutex::default();
            let show = |state: &State| shown.lock().unwrap().push(state.clone());
            let last = || shown.lock().unwrap().last().cloned().unwrap();
            let run = async |command: Command| {
                let (reply, answer) = oneshot::channel();
                orders.send(Order::Do(command, reply)).unwrap();
                let done = answer.await.unwrap();
                // Keadaan baru dibaca setelah kabarnya reda.
                tokio::time::sleep(std::time::Duration::from_millis(120)).await;
                done
            };
            let needed = || still.get();
            let mut first = None;
            let following = follow(obs, &mut first, &mut incoming, &wake, &needed, &show);
            let using = async {
                run(Command::Record { to: None }).await.unwrap();
                let state = last();
                assert_eq!((state.scene.as_str(), state.rec, state.live), ("Main", true, false));
                assert_eq!(state.scenes, ["Main", "Istirahat"]);
                assert_eq!((state.replay, state.camera), (None, Some(false)));
                let items: Vec<_> = state.items.iter().map(|i| (i.name.as_str(), i.on)).collect();
                assert_eq!(items, [("Webcam", true), ("Game", true)]);
                // Webcam tidak punya suara, jadi hanya mic yang jadi jalur volume.
                assert_eq!(state.sounds.len(), 1);
                assert_eq!((state.sounds[0].name.as_str(), state.sounds[0].volume), ("Mic", 50.0));
                let length = util::now_ms() - state.rec_since;
                assert!((65_000..66_000).contains(&length), "{length}");

                run(Command::Scene { name: "Istirahat".into() }).await.unwrap();
                assert_eq!(last().scene, "Istirahat");
                run(Command::Item { scene: None, name: "Webcam".into(), to: None }).await.unwrap();
                assert!(!last().items[0].on);
                let filter =
                    Command::Filter { source: "Mic".into(), name: "Bising".into(), to: None };
                run(filter).await.unwrap();
                let asked = world.lock().unwrap().asked.last().cloned();
                assert!(asked.is_some());
                let turned = world.lock().unwrap().asked.iter().any(|(kind, data)| {
                    kind == "SetSourceFilterEnabled" && data["filterEnabled"] == false
                });
                assert!(turned);

                let wrong = Command::Item { scene: None, name: "Tidak ada".into(), to: None };
                assert_eq!(run(wrong).await, Err("Tidak ada tidak ada di scene Istirahat".into()));
                let raw = Command::Raw { request: "Ngawur".into(), data: json!({}) };
                assert_eq!(run(raw).await, Err("OBS menolak: No source was found".into()));

                news.send(json!({ "eventType": "InputMuteStateChanged",
                    "eventData": { "inputName": "Mic", "inputMuted": true } }))
                    .unwrap();
                world.lock().unwrap().scene = "Main";
                news.send(json!({ "eventType": "CurrentProgramSceneChanged", "eventData": {} }))
                    .unwrap();
                tokio::time::sleep(std::time::Duration::from_millis(30)).await;
                assert!(last().sounds[0].muted);
                tokio::time::sleep(std::time::Duration::from_millis(100)).await;
                assert_eq!(last().scene, "Main");

                // Selama merekam, angkanya diukur tiap detik.
                tokio::time::sleep(std::time::Duration::from_millis(1100)).await;
                assert_eq!((last().fps, last().free), (Some(60.0), Some(200.0)));

                let (reply, answer) = oneshot::channel();
                orders.send(Order::List("scenes".into(), String::new(), reply)).unwrap();
                assert_eq!(answer.await.unwrap().unwrap(), ["Main", "Istirahat"]);
                still.set(false);
                wake.notify_one();
            };
            let (done, ()) = tokio::join!(following, using);
            assert_eq!(done, Ok(()));
        });
    }
}
