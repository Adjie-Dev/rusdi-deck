//! Streamlabs Desktop lewat jalur lokalnya sendiri (JSON-RPC di pipe `slobs`).

use super::{
    Backend, Command, Item, News, Sound, State,
    wire::{Pipe, Wire},
};
use crate::util;
use serde_json::{Value, json};
use tokio::net::windows::named_pipe::ClientOptions;

const PIPE: &str = r"\\.\pipe\slobs";
const NOT_HERE: &str = "Streamlabs tidak menyediakan perintah ini";
const EVENTS: [(&str, &str); 10] = [
    ("ScenesService", "sceneSwitched"),
    ("ScenesService", "sceneAdded"),
    ("ScenesService", "sceneRemoved"),
    ("ScenesService", "itemAdded"),
    ("ScenesService", "itemRemoved"),
    ("ScenesService", "itemUpdated"),
    ("SourcesService", "sourceUpdated"),
    ("StreamingService", "streamingStatusChange"),
    ("StreamingService", "recordingStatusChange"),
    ("StreamingService", "replayBufferStatusChange"),
];

pub struct Streamlabs {
    wire: Wire,
    count: u64,
    listening: bool,
}

/// `None` kalau Streamlabs tidak terbuka.
pub fn connect() -> Option<Streamlabs> {
    Some(Streamlabs::new(ClientOptions::new().open(PIPE).ok()?))
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().into()
}

fn all(list: &Value) -> &[Value] {
    list.as_array().map(Vec::as_slice).unwrap_or_default()
}

fn items(list: &Value) -> Vec<Item> {
    let item = |i: &Value| Item {
        id: i["resourceId"].clone(),
        name: text(&i["name"]),
        on: i["visible"] == true,
    };
    all(list).iter().filter(|i| i["sceneNodeType"] != "folder").map(item).collect()
}

impl Streamlabs {
    fn new(pipe: impl Pipe) -> Self {
        Self { wire: Wire::lines(pipe), count: 0, listening: false }
    }

    async fn ask(&mut self, resource: &str, method: &str, args: Value) -> Result<Value, String> {
        self.count += 1;
        let id = self.count;
        let message = json!({
            "jsonrpc": "2.0", "id": id, "method": method,
            "params": { "resource": resource, "args": args },
        });
        let mut answer = self.wire.ask(&message, |m| m["id"] == id).await?;
        match answer["error"]["message"].as_str() {
            Some(why) => Err(format!("Streamlabs menolak: {why}")),
            None => Ok(answer["result"].take()),
        }
    }

    async fn scene(&mut self, name: &str) -> Result<Value, String> {
        let scenes = self.ask("ScenesService", "getScenes", json!([])).await?;
        let found = all(&scenes).iter().find(|s| s["name"] == name);
        found.cloned().ok_or_else(|| format!("scene {name} tidak ada di Streamlabs"))
    }

    async fn items(&mut self, scene: &str) -> Result<Vec<Item>, String> {
        let scene = self.scene(scene).await?;
        let resource = text(&scene["resourceId"]);
        Ok(items(&self.ask(&resource, "getItems", json!([])).await?))
    }

    async fn sounds(&mut self) -> Result<Vec<Sound>, String> {
        let list = self.ask("AudioService", "getSourcesForCurrentScene", json!([])).await?;
        let sound = |s: &Value| Sound {
            id: text(&s["resourceId"]),
            name: text(&s["name"]),
            volume: (s["fader"]["deflection"].as_f64().unwrap_or_default() * 100.0).round(),
            muted: s["muted"] == true,
        };
        Ok(all(&list).iter().filter(|s| s["mixerHidden"] != true).map(sound).collect())
    }
}

/// `offline`, `starting`, `recording`, `live`, dan sebangsanya.
fn is_on(status: &Value) -> bool {
    !matches!(status.as_str(), None | Some("offline"))
}

impl Backend for Streamlabs {
    async fn look(&mut self) -> Result<State, String> {
        if !self.listening {
            self.listening = true;
            for (service, event) in EVENTS {
                self.ask(service, event, json!([])).await?;
            }
        }
        let scenes = self.ask("ScenesService", "getScenes", json!([])).await?;
        let active = self.ask("ScenesService", "activeScene", json!([])).await?;
        let resource = text(&active["resourceId"]);
        let list = self.ask(&resource, "getItems", json!([])).await?;
        let status = self.ask("StreamingService", "getModel", json!([])).await?;
        let since = |key: &str| {
            let at = status[key].as_str().and_then(util::unix_time);
            at.map_or_else(util::now_ms, |at| at * 1000)
        };
        Ok(State {
            app: "Streamlabs",
            scene: text(&active["name"]),
            scenes: all(&scenes).iter().map(|s| text(&s["name"])).collect(),
            items: items(&list),
            sounds: self.sounds().await?,
            live: is_on(&status["streamingStatus"]),
            rec: is_on(&status["recordingStatus"]),
            replay: Some(is_on(&status["replayBufferStatus"])),
            live_since: since("streamingStatusTime"),
            rec_since: since("recordingStatusTime"),
            ..State::default()
        })
    }

    async fn measure(&mut self, _: &mut State) -> Result<(), String> {
        Ok(())
    }

    async fn run(&mut self, command: &Command, state: &State) -> Result<(), String> {
        let differs = |to: &Option<bool>, now: bool| to.is_none_or(|to| to != now);
        let streaming = "StreamingService".to_string();
        let (resource, method, args) = match command {
            Command::Record { to } if differs(to, state.rec) => {
                (streaming, "toggleRecording", json!([]))
            }
            Command::Live { to } if differs(to, state.live) => {
                (streaming, "toggleStreaming", json!([]))
            }
            Command::Replay { to } => {
                let on = to.unwrap_or(state.replay != Some(true));
                (streaming, if on { "startReplayBuffer" } else { "stopReplayBuffer" }, json!([]))
            }
            Command::Record { .. } | Command::Live { .. } => return Ok(()),
            Command::SaveReplay => (streaming, "saveReplay", json!([])),
            Command::Scene { name } => {
                let id = self.scene(name).await?["id"].take();
                ("ScenesService".into(), "makeSceneActive", json!([id]))
            }
            Command::Item { scene, name, to } => {
                let scene = scene.as_ref().filter(|s| !s.is_empty()).unwrap_or(&state.scene);
                let items = self.items(scene).await?;
                let item = items.iter().find(|i| i.name == *name);
                let item = item.ok_or_else(|| format!("{name} tidak ada di scene {scene}"))?;
                (text(&item.id), "setVisibility", json!([to.unwrap_or(!item.on)]))
            }
            Command::Mute { name, .. } | Command::Volume { name, .. } => {
                let sounds = self.sounds().await?;
                let sound = sounds.into_iter().find(|s| s.name == *name);
                let sound = sound.ok_or_else(|| format!("{name} tidak ada di Streamlabs"))?;
                match command {
                    Command::Volume { set, .. } => {
                        (sound.id, "setDeflection", json!([set.clamp(0.0, 100.0) / 100.0]))
                    }
                    Command::Mute { to, .. } => {
                        (sound.id, "setMuted", json!([to.unwrap_or(!sound.muted)]))
                    }
                    _ => return Err(NOT_HERE.into()),
                }
            }
            _ => return Err(NOT_HERE.into()),
        };
        self.ask(&resource, method, args).await.map(|_| ())
    }

    async fn list(&mut self, what: &str, of: &str) -> Result<Vec<String>, String> {
        let state = self.look().await?;
        Ok(match what {
            "scenes" => state.scenes,
            "items" => {
                let scene = if of.is_empty() { &state.scene } else { of };
                self.items(scene).await?.into_iter().map(|i| i.name).collect()
            }
            "sounds" | "sources" => state.sounds.into_iter().map(|s| s.name).collect(),
            _ => return Err(NOT_HERE.into()),
        })
    }

    async fn next(&mut self) -> Result<News, String> {
        let message = self.wire.next().await?;
        let event =
            message["result"]["_type"] == "EVENT" && message["result"]["emitter"] == "STREAM";
        Ok(if event { News::Stale } else { News::Nothing })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};
    use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader, DuplexStream};

    async fn fake(pipe: DuplexStream, asked: Arc<Mutex<Vec<String>>>) {
        let (reader, mut writer) = tokio::io::split(pipe);
        let mut lines = BufReader::new(reader).lines();
        let mut rec = false;
        while let Ok(Some(line)) = lines.next_line().await {
            let message: Value = serde_json::from_str(&line).unwrap();
            let (resource, method) =
                (&message["params"]["resource"], message["method"].as_str().unwrap());
            let args = message["params"]["args"].to_string();
            asked.lock().unwrap().push(format!("{} {method} {args}", resource.as_str().unwrap()));
            let scene = json!({ "resourceId": "Scene[\"a\"]", "id": "a", "name": "Main" });
            let result = match method {
                "getScenes" => {
                    json!([scene, { "resourceId": "Scene[\"b\"]", "id": "b", "name": "Istirahat" }])
                }
                "activeScene" => scene,
                "getItems" => json!([
                    { "resourceId": "SceneItem[\"1\"]", "name": "Webcam", "visible": true, "sceneNodeType": "item" },
                    { "resourceId": "SceneItemFolder[\"2\"]", "name": "Folder", "sceneNodeType": "folder" },
                ]),
                "getModel" => json!({
                    "streamingStatus": "offline", "recordingStatus": if rec { "recording" } else { "offline" },
                    "replayBufferStatus": "offline", "recordingStatusTime": "2026-12-23T01:00:00.000Z",
                }),
                "getSourcesForCurrentScene" => json!([
                    { "resourceId": "AudioSource[\"m\"]", "name": "Mic", "muted": false, "fader": { "deflection": 0.6 } },
                ]),
                "toggleRecording" => {
                    rec = !rec;
                    Value::Null
                }
                "makeSceneActive" => json!(true),
                _ => Value::Null,
            };
            let answer = json!({ "jsonrpc": "2.0", "id": message["id"], "result": result });
            writer.write_all(format!("{answer}\n").as_bytes()).await.unwrap();
        }
    }

    #[test]
    fn keadaan_dan_perintah_streamlabs() {
        let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
        runtime.block_on(async {
            let asked: Arc<Mutex<Vec<String>>> = Arc::default();
            let (ours, theirs) = tokio::io::duplex(1 << 16);
            tokio::spawn(fake(theirs, asked.clone()));
            let mut app = Streamlabs::new(ours);
            let state = app.look().await.unwrap();
            assert_eq!(
                (state.scene.as_str(), state.rec, state.replay),
                ("Main", false, Some(false))
            );
            assert_eq!(state.items.iter().map(|i| i.name.as_str()).collect::<Vec<_>>(), ["Webcam"]);
            assert_eq!((state.sounds[0].volume, state.sounds[0].muted), (60.0, false));

            // Sudah tidak merekam, jadi perintah berhenti tidak boleh malah memulainya.
            app.run(&Command::Record { to: Some(false) }, &state).await.unwrap();
            assert!(!app.look().await.unwrap().rec);
            app.run(&Command::Record { to: None }, &state).await.unwrap();
            let state = app.look().await.unwrap();
            assert_eq!((state.rec, state.rec_since), (true, 1_797_987_600_000));

            app.run(&Command::Scene { name: "Istirahat".into() }, &state).await.unwrap();
            app.run(&Command::Mute { name: "Mic".into(), to: None }, &state).await.unwrap();
            let webcam = Command::Item { scene: None, name: "Webcam".into(), to: None };
            app.run(&webcam, &state).await.unwrap();
            assert_eq!(app.run(&Command::Cut, &state).await, Err(NOT_HERE.into()));
            let asked = asked.lock().unwrap();
            for want in [
                "ScenesService makeSceneActive [\"b\"]",
                "AudioSource[\"m\"] setMuted [true]",
                "SceneItem[\"1\"] setVisibility [false]",
            ] {
                assert!(asked.iter().any(|a| a == want), "{want}");
            }
        });
    }
}
