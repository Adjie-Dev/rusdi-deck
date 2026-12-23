//! Pesan yang sama-sama dikirim HP dan jendela PC.

use crate::{
    actions::Origin, agenda, discord, feeds::Screen, limits, music, studio, timers, todo, util,
    weather,
};
use serde::Deserialize;
use serde_json::{Value, json};
use std::collections::BTreeSet;

#[derive(Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum FromScreen {
    Press {
        tile: String,
        kind: String,
    },
    Slide {
        tile: String,
        value: f64,
    },
    StopSounds,
    /// Keadaan baterai HP ini.
    Battery {
        level: u8,
        charging: bool,
    },
    /// Jenis widget yang sedang terlihat di layar ini.
    See {
        kinds: BTreeSet<String>,
    },
    Refresh {
        kind: String,
    },
    Mix {
        id: String,
        set: Option<f64>,
        mute: Option<bool>,
    },
    UseDevice {
        id: String,
    },
    Find {
        ask: u32,
        words: String,
        #[serde(default)]
        all: bool,
    },
    /// Isi gambar atau huruf yang dipakai deck, dalam base64.
    Asset {
        ask: u32,
        id: String,
    },
    /// Perintah untuk Discord di PC.
    Discord {
        #[serde(flatten)]
        command: discord::Command,
    },
    /// Perintah untuk OBS atau Streamlabs.
    Studio {
        #[serde(flatten)]
        command: studio::Command,
    },
    /// Menjalankan atau mengulang hitung mundur dan stopwatch.
    Timer {
        tile: String,
        #[serde(rename = "do")]
        order: timers::Order,
        #[serde(default)]
        by: i64,
    },
    Todo {
        #[serde(default)]
        list: String,
        #[serde(flatten)]
        order: todo::Order,
    },
    /// Perintah untuk pemutar musik yang sedang tampil.
    Music {
        #[serde(flatten)]
        command: music::Command,
    },
    /// Membuka tautan meeting sebuah acara di PC.
    JoinEvent {
        id: String,
    },
    TryFound {
        id: String,
    },
    KeepFound {
        ask: u32,
        id: String,
    },
}

pub fn handle(message: FromScreen, origin: &Origin, screen: &Screen) {
    let hub = &origin.hub;
    let answer = |ask: u32, value: Value| json!({ "t": "answer", "ask": ask, "value": value });
    match message {
        FromScreen::Press { tile, kind } => origin.trigger(&tile, &kind),
        FromScreen::Slide { tile, value } => origin.slide(&tile, value),
        FromScreen::StopSounds => hub.player.stop_all(),
        FromScreen::Battery { level, charging } => hub.note_battery(level, charging),
        FromScreen::See { kinds } => {
            let _ = origin.phone.send(json!({
                "t": "feeds",
                // Jam HP bisa meleset, padahal posisi lagu dihitung dari jam PC.
                "now": util::now_ms(),
                "set": screen.sees(kinds),
            }));
        }
        FromScreen::Refresh { kind } if kind == limits::KIND => hub.limits.refresh(),
        FromScreen::Refresh { kind } if kind == agenda::KIND => hub.agenda.refresh(),
        FromScreen::Refresh { kind } if kind == weather::KIND => hub.weather.refresh(),
        FromScreen::Refresh { .. } => {}
        FromScreen::Mix { id, set, mute } => hub.mix(&id, set, mute),
        FromScreen::UseDevice { id } => hub.mixer.make_default(&id),
        FromScreen::Find { ask, words, all } => {
            hub.note_sounds();
            let (hub, reply) = (hub.clone(), origin.phone.clone());
            tokio::task::spawn_blocking(move || {
                let _ = reply.send(answer(ask, hub.find_sounds(&words, all)));
            });
        }
        FromScreen::Asset { ask, id } => {
            let (hub, reply) = (hub.clone(), origin.phone.clone());
            tokio::task::spawn_blocking(move || {
                let data = if id.starts_with(music::COVER) {
                    hub.music.cover(&id)
                } else {
                    hub.assets.read(&id)
                };
                let _ = reply.send(answer(ask, data.into()));
            });
        }
        FromScreen::Music { command } => hub.music.run(command),
        FromScreen::Timer { tile, order, by } => timers::act(hub, &tile, order, by),
        FromScreen::Todo { list, order } => {
            if let Err(e) = todo::act(hub, &list, order) {
                let _ = origin.phone.send(json!({ "t": "notice", "text": e }));
            }
        }
        FromScreen::Studio { command } => {
            let (hub, reply) = (hub.clone(), origin.phone.clone());
            tokio::spawn(async move {
                if let Err(e) = hub.studio.run(command).await {
                    let _ = reply.send(json!({ "t": "notice", "text": e }));
                }
            });
        }
        FromScreen::Discord { command } => {
            let (hub, reply) = (hub.clone(), origin.phone.clone());
            tokio::spawn(async move {
                if let Err(e) = hub.discord.run(command).await {
                    let _ = reply.send(json!({ "t": "notice", "text": e }));
                }
            });
        }
        FromScreen::JoinEvent { id } => {
            let (hub, phone) = (hub.clone(), origin.phone.clone());
            tokio::task::spawn_blocking(move || {
                if let Err(e) = hub.agenda.join(&id) {
                    let _ = phone.send(json!({ "t": "notice", "text": e }));
                }
            });
        }
        FromScreen::TryFound { id } => hub.try_found(&id),
        FromScreen::KeepFound { ask, id } => {
            let kept = hub.keep_found(&id);
            let value = match kept {
                Ok(file) => file.into(),
                Err(e) => {
                    let _ = origin.phone.send(json!({ "t": "notice", "text": e }));
                    Value::Null
                }
            };
            let _ = origin.phone.send(answer(ask, value));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pesan_layar_terbaca() {
        let read = |text: &str| serde_json::from_str::<FromScreen>(text);
        assert!(matches!(
            read(r#"{"t":"mix","id":"app:discord","set":40}"#),
            Ok(FromScreen::Mix { set: Some(40.0), mute: None, .. })
        ));
        assert!(matches!(
            read(r#"{"t":"find","ask":1,"words":"nyocot"}"#),
            Ok(FromScreen::Find { all: false, .. })
        ));
        assert!(matches!(
            read(r#"{"t":"music","do":"seek","value":61.5}"#),
            Ok(FromScreen::Music { command: music::Command::Seek(61.5) })
        ));
        assert!(matches!(
            read(r#"{"t":"studio","do":"scene","name":"Main"}"#),
            Ok(FromScreen::Studio { command: studio::Command::Scene { name } }) if name == "Main"
        ));
        assert!(matches!(
            read(r#"{"t":"timer","tile":"a","do":"add","by":60000}"#),
            Ok(FromScreen::Timer { order: timers::Order::Add, by: 60_000, .. })
        ));
        assert!(matches!(
            read(r#"{"t":"todo","list":"Belanja","do":"add","text":"Kopi"}"#),
            Ok(FromScreen::Todo { order: todo::Order::Add { .. }, .. })
        ));
        assert!(matches!(
            read(r#"{"t":"discord","do":"mute"}"#),
            Ok(FromScreen::Discord { command: discord::Command::Mute { to: None } })
        ));
        assert!(matches!(
            read(r#"{"t":"music","do":"next"}"#),
            Ok(FromScreen::Music { command: music::Command::Next })
        ));
        assert!(matches!(
            read(r#"{"t":"see","kinds":["mixer","limits"]}"#),
            Ok(FromScreen::See { .. })
        ));
        // Perintah milik jendela PC tidak dikenal di sini, jadi HP tidak bisa memakainya.
        for text in [r#"{"t":"save_look","look":{}}"#, r#"{"t":"test","steps":[]}"#] {
            assert!(read(text).is_err());
        }
    }
}
