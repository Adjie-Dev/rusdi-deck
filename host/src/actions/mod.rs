mod clipboard;
mod keys;
pub mod mouse;
pub mod system;
mod web;
pub mod window;

use crate::{brightness, deck::Step, discord, helper, hub::Hub, music::Command, projects};
use serde_json::{Map, Value, json};
use std::{
    pin::Pin,
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::sync::mpsc::UnboundedSender;

const LONGEST_WAIT: u64 = 60_000;
const DEEPEST: u8 = 8;
const MOST_REPEATS: u64 = 1000;
/// Pengulangan bersyarat tidak boleh jalan selamanya.
const LONGEST_LOOP: Duration = Duration::from_secs(600);
const LOOP_PAUSE: Duration = Duration::from_millis(20);

/// Tempat aksi dijalankan: PC-nya, dan HP yang menekan tombolnya.
#[derive(Clone)]
pub struct Origin {
    pub hub: Arc<Hub>,
    pub phone: UnboundedSender<Value>,
    /// Sudah berapa script yang saling memanggil.
    pub depth: u8,
}

/// Menjalankan langkah berurutan. Satu langkah gagal menghentikan sisanya.
pub async fn run(steps: Vec<Step>, origin: Origin) {
    if let Err(e) = run_all(&steps, &origin).await {
        crate::log!("{e}");
        let _ = origin.phone.send(json!({ "t": "notice", "text": e }));
    }
}

fn run_all<'a>(
    steps: &'a [Step],
    origin: &'a Origin,
) -> Pin<Box<dyn Future<Output = Result<(), String>> + Send + 'a>> {
    Box::pin(async move {
        for step in steps.iter().filter(|s| !s.off) {
            run_one(step, origin).await.map_err(|e| format!("Aksi {} gagal: {e}", step.action))?;
        }
        Ok(())
    })
}

async fn run_one(step: &Step, origin: &Origin) -> Result<(), String> {
    let hub = &origin.hub;
    // Nilai teks boleh memakai variabel, misalnya {{volume}}.
    let args = hub.vars.fill(&step.args);
    let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or_default().to_string();
    let number = |key: &str| args.get(key).and_then(as_number);
    let list = |key: &str| -> Vec<String> {
        let all = args.get(key).and_then(Value::as_array).into_iter().flatten();
        all.filter_map(Value::as_str).map(String::from).collect()
    };
    // Selain nyala dan mati, artinya dibalik dari keadaan sekarang.
    let on_or_off = |key: &str| match text(key).as_str() {
        "on" => Some(true),
        "off" => Some(false),
        _ => None,
    };

    match step.action.as_str() {
        "open" => {
            let (target, extra) = (text("target"), text("args"));
            blocking(move || helper::open(&target, &extra)).await
        }
        "command" => {
            let line = text("line");
            blocking(move || system::command(&line)).await
        }
        "hotkey" => {
            let combo = text("keys");
            blocking(move || keys::press(&combo)).await
        }
        "text" => {
            let content = text("text");
            blocking(move || keys::type_text(&content)).await
        }
        "discord_mute" => hub.discord.run(discord::Command::Mute { to: on_or_off("to") }).await,
        "discord_deafen" => hub.discord.run(discord::Command::Deafen { to: on_or_off("to") }).await,
        "discord_join" => match text("channel") {
            channel if channel.is_empty() => Err("channel Discord belum dipilih".into()),
            channel => hub.discord.run(discord::Command::Join { channel }).await,
        },
        name if name.starts_with("twitch_") => {
            let mut order = args.clone();
            order.insert("do".into(), name["twitch_".len()..].into());
            order.insert("to".into(), on_or_off("to").unwrap_or(true).into());
            order.insert("set".into(), (number("set").unwrap_or(30.0) as u32).into());
            let command = serde_json::from_value(order.into());
            let command = command.map_err(|_| "perintah Twitch belum lengkap")?;
            let hub = hub.clone();
            tokio::task::spawn_blocking(move || hub.live.twitch(&hub.store, &command))
                .await
                .map_err(|e| e.to_string())?
        }
        name if name.starts_with("obs_") => {
            let mut order = args.clone();
            order.insert("do".into(), name["obs_".len()..].into());
            order.insert("to".into(), on_or_off("to").into());
            order.insert("set".into(), number("set").into());
            if let Some(Value::String(data)) = args.get("data") {
                let data = if data.trim().is_empty() { "{}" } else { data };
                let data: Value = serde_json::from_str(data)
                    .map_err(|e| format!("isi permintaan OBS bukan JSON yang benar: {e}"))?;
                order.insert("data".into(), data);
            }
            let command = serde_json::from_value(order.into());
            hub.studio.run(command.map_err(|_| "perintah OBS belum lengkap")?).await
        }
        "discord_leave" => hub.discord.run(discord::Command::Leave).await,
        "to_mic" => hub.switch_to_mic(on_or_off("to")),
        "media" => {
            let command = match text("do").as_str() {
                "shuffle" => Some(Command::Shuffle),
                "repeat" => Some(Command::Repeat),
                "forward" => Some(Command::Skip(10.0)),
                "back" => Some(Command::Skip(-10.0)),
                _ => None,
            };
            if let Some(command) = command {
                hub.music.run(command);
                return Ok(());
            }
            let combo = format!("media_{}", text("do"));
            blocking(move || keys::press(&combo)).await
        }
        "volume" => {
            let mute = text("mute");
            let (set, change) = (number("set"), number("change"));
            blocking(move || {
                system::set_volume(|old| next_volume(old, set, change, &mute))
                    .map_err(|e| e.message())
            })
            .await
        }
        "mix" => {
            let mute = text("mute");
            let (set, change) = (number("set"), number("change"));
            hub.mixer.change(&text("target"), move |old| next_volume(old, set, change, &mute));
            Ok(())
        }
        "device" => {
            hub.mixer.make_default(&text("id"));
            Ok(())
        }
        "join" => {
            let hub = hub.clone();
            blocking(move || hub.agenda.join_next()).await
        }
        "window" => {
            let (app, what) = (text("app"), text("do"));
            blocking(move || window::act(&app, &what)).await
        }
        "apps" => {
            let (open, close, keep) = (list("open"), list("close"), list("keep"));
            let others = args.get("others") == Some(&true.into());
            blocking(move || window::gather(&open, &close, others, &keep)).await
        }
        "vscode" => {
            let folder = text("folder");
            if folder.trim().is_empty() {
                return Err("foldernya belum dipilih".into());
            }
            blocking(move || helper::open(&projects::link(&folder), "")).await
        }
        "mouse" => {
            let what = text("do");
            let at = |key: &str| number(key).unwrap_or(0.0) as i32;
            let (x, y) = (at("x"), at("y"));
            blocking(move || mouse::act(&what, x, y)).await
        }
        "clipboard" => {
            let (value, paste) = (text("text"), text("do") == "paste");
            blocking(move || {
                clipboard::write(&value)?;
                if paste { keys::press("ctrl+v") } else { Ok(()) }
            })
            .await
        }
        "brightness" => {
            let (set, change) = (number("set"), number("change"));
            let now = as_number(&hub.vars.get(brightness::VAR));
            let done = blocking_for(move || {
                let old = match (set, change) {
                    (Some(set), _) => set,
                    (None, _) => now.or(brightness::read().map(f64::from)).unwrap_or(50.0),
                };
                let percent = (old + change.unwrap_or(0.0)).clamp(0.0, 100.0).round() as u8;
                brightness::set(percent).map(|()| percent)
            });
            hub.vars.set(brightness::VAR, done.await?.into());
            Ok(())
        }
        "http" => {
            let (method, url) = (text("method"), text("url"));
            let (headers, body) = (text("headers"), text("body"));
            let answer = blocking_for(move || web::request(&method, &url, &headers, &body)).await?;
            match text("var").as_str() {
                "" => Ok(()),
                var => hub.set_var(var, web::pick(&answer, &text("path"))?),
            }
        }
        "websocket" => {
            let (url, message, var) = (text("url"), text("text"), text("var"));
            let wants = !var.is_empty();
            let answer = blocking_for(move || web::socket(&url, &message, wants)).await?;
            match answer {
                Some(answer) => hub.set_var(&var, web::pick(&answer, &text("path"))?),
                None => Ok(()),
            }
        }
        "webhook" => {
            let (url, message) = (text("url"), text("text"));
            let body = json!({ "content": message, "text": message }).to_string();
            blocking(move || web::request("POST", &url, "", &body).map(drop)).await
        }
        "power" => {
            let what = text("do");
            blocking(move || system::power(&what)).await
        }
        "wait" => {
            let ms = number("ms").unwrap_or(0.0).max(0.0) as u64;
            tokio::time::sleep(Duration::from_millis(ms.min(LONGEST_WAIT))).await;
            Ok(())
        }
        "sound" => hub.play_file(&text("file")),
        "stop_sounds" => {
            hub.player.stop_all();
            Ok(())
        }
        "go" => {
            let go =
                json!({ "t": "go", "profile": args.get("profile"), "folder": args.get("folder") });
            origin.phone.send(go).map_err(|_| "HP sudah terputus".to_string())
        }
        "phone" => {
            let what = text("do");
            let value = match what.as_str() {
                "brightness" => number("percent").map(|p| p.clamp(1.0, 100.0).round() as u8).into(),
                "vibrate" => text("pattern").into(),
                "rotation" => text("turn").into(),
                _ => Value::Null,
            };
            let order = json!({ "t": "phone", "do": what, "value": value });
            origin.phone.send(order).map_err(|_| "HP sudah terputus".to_string())
        }
        "set" => hub.set_var(&text("var"), args.get("value").cloned().unwrap_or_default()),
        "add" => {
            let name = text("var");
            let sum = as_number(&hub.vars.get(&name)).unwrap_or(0.0) + number("by").unwrap_or(1.0);
            // Bilangan bulat disimpan tanpa koma supaya tampil sebagai 3, bukan 3.0.
            let sum = if sum.fract() == 0.0 { json!(sum as i64) } else { json!(sum) };
            hub.set_var(&name, sum)
        }
        // Isi cabang diambil dari langkah asli: variabel di dalamnya diisi saat gilirannya tiba.
        "if" => {
            let branch = if condition(hub, &args)? { "then" } else { "else" };
            run_all(&steps_in(step.args.get(branch))?, origin).await
        }
        "switch" => {
            let actual = hub.vars.get(&text("var"));
            let cases = step.args.get("cases").and_then(Value::as_array);
            let chosen = cases
                .into_iter()
                .flatten()
                .find(|case| compare(&actual, "equal", &case["value"]) == Ok(true));
            let steps = chosen.map_or(step.args.get("else"), |case| case.get("steps"));
            run_all(&steps_in(steps)?, origin).await
        }
        "repeat" => {
            let steps = steps_in(step.args.get("steps"))?;
            let times = number("times").unwrap_or(1.0).max(0.0) as u64;
            for _ in 0..times.min(MOST_REPEATS) {
                run_all(&steps, origin).await?;
            }
            Ok(())
        }
        "while" => {
            let steps = steps_in(step.args.get("steps"))?;
            let start = Instant::now();
            while condition(hub, &hub.vars.fill(&step.args))? {
                if start.elapsed() > LONGEST_LOOP {
                    return Err("sudah berulang 10 menit, jadi dihentikan".into());
                }
                run_all(&steps, origin).await?;
                tokio::time::sleep(LOOP_PAUSE).await;
            }
            Ok(())
        }
        "script" => {
            if origin.depth >= DEEPEST {
                return Err("script saling memanggil tanpa henti".into());
            }
            let steps = hub.script(&text("id")).ok_or("script itu sudah dihapus")?;
            let inner = Origin { depth: origin.depth + 1, ..origin.clone() };
            run_all(&steps, &inner).await
        }
        other => Err(format!("'{other}' tidak dikenal")),
    }
}

fn steps_in(value: Option<&Value>) -> Result<Vec<Step>, String> {
    let steps = value.cloned().map(serde_json::from_value).transpose();
    Ok(steps.map_err(|e| e.to_string())?.unwrap_or_default())
}

fn condition(hub: &Hub, args: &Args) -> Result<bool, String> {
    let text = |key: &str| args.get(key).and_then(Value::as_str).unwrap_or_default();
    let wanted = args.get("value").cloned().unwrap_or_default();
    compare(&hub.vars.get(text("var")), text("is"), &wanted)
}

async fn blocking(
    work: impl FnOnce() -> Result<(), String> + Send + 'static,
) -> Result<(), String> {
    blocking_for(work).await
}

async fn blocking_for<T: Send + 'static>(
    work: impl FnOnce() -> Result<T, String> + Send + 'static,
) -> Result<T, String> {
    tokio::task::spawn_blocking(work).await.map_err(|e| e.to_string())?
}

fn next_volume(
    old: system::Volume,
    set: Option<f64>,
    change: Option<f64>,
    mute: &str,
) -> system::Volume {
    let percent = set.unwrap_or(f64::from(old.percent)) + change.unwrap_or(0.0);
    system::Volume {
        percent: percent.clamp(0.0, 100.0).round() as u8,
        muted: match mute {
            "on" => true,
            "off" => false,
            "toggle" => !old.muted,
            // Menaikkan volume selagi bisu berarti ingin mendengar lagi.
            _ => old.muted && !change.is_some_and(|c| c > 0.0),
        },
    }
}

fn as_number(value: &Value) -> Option<f64> {
    value.as_f64().or_else(|| value.as_str()?.trim().parse().ok())
}

pub fn compare(actual: &Value, how: &str, wanted: &Value) -> Result<bool, String> {
    let same = || match (as_number(actual), as_number(wanted)) {
        (Some(a), Some(b)) => a == b,
        _ => plain(actual) == plain(wanted),
    };
    let order = |test: fn(&f64, &f64) -> bool| {
        as_number(actual).zip(as_number(wanted)).is_some_and(|(a, b)| test(&a, &b))
    };
    Ok(match how {
        "equal" => same(),
        "different" => !same(),
        "above" => order(f64::gt),
        "below" => order(f64::lt),
        "contains" => plain(actual).contains(&plain(wanted)),
        other => return Err(format!("perbandingan '{other}' tidak dikenal")),
    })
}

/// Nilai variabel sebagaimana dibaca orang.
pub fn plain(value: &Value) -> String {
    match value {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

pub type Args = Map<String, Value>;

#[cfg(test)]
mod tests {
    use super::{system::Volume, *};

    #[test]
    fn volume_dijepit_dan_bisu() {
        let old = Volume { percent: 95, muted: true };
        let louder = next_volume(old, None, Some(10.0), "");
        assert_eq!(louder, Volume { percent: 100, muted: false });
        assert_eq!(next_volume(old, None, Some(-10.0), ""), Volume { percent: 85, muted: true });
        assert_eq!(next_volume(old, Some(30.0), None, "off"), Volume { percent: 30, muted: false });
        assert_eq!(next_volume(old, None, None, "toggle"), Volume { percent: 95, muted: false });
    }

    #[test]
    fn perbandingan() {
        let yes = |a: Value, how, b: Value| compare(&a, how, &b).unwrap();
        assert!(yes(json!(50), "equal", json!("50")));
        assert!(yes(json!(true), "equal", json!("true")));
        assert!(yes(json!("91.5"), "above", json!(90)));
        assert!(!yes(json!("kosong"), "above", json!(90)));
        assert!(!yes(Value::Null, "below", json!(90)));
        assert!(yes(json!("Halah nyocot"), "contains", json!("nyocot")));
        assert!(compare(&json!(1), "mirip", &json!(1)).is_err());
    }
}
