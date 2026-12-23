//! Cadangan susunan tombol dan setelan. Dibuat sendiri tiap hari kalau memang ada yang berubah.

use crate::{
    assets::{self, Asset},
    deck::Deck,
    hub::{Hub, Personal},
    util,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    fs, io,
    path::{Path, PathBuf},
    sync::Arc,
    time::Duration,
};

const DIR: &str = "cadangan";
const KEEP: usize = 20;
const LOOK_AGAIN: Duration = Duration::from_secs(1800);

#[derive(Serialize, Deserialize)]
struct Backup {
    at: i64,
    deck: Deck,
    personal: Personal,
    #[serde(default)]
    assets: Vec<Asset>,
}

pub async fn watch(hub: Arc<Hub>) -> io::Result<()> {
    loop {
        let day = util::local_stamp()[..10].to_string();
        let hub = hub.clone();
        let _ = tokio::task::spawn_blocking(move || {
            if let Err(e) = daily(&hub, &day) {
                crate::log!("cadangan gagal dibuat: {e}");
            }
        })
        .await;
        tokio::time::sleep(LOOK_AGAIN).await;
    }
}

fn daily(hub: &Hub, day: &str) -> Result<(), String> {
    let done = names(&folder(hub)).iter().any(|name| name.starts_with(day));
    if done { Ok(()) } else { save(hub, day).map(|_| ()) }
}

pub fn now(hub: &Hub) -> Result<bool, String> {
    save(hub, &util::local_stamp())
}

/// `false` berarti isinya masih sama dengan cadangan terakhir, jadi tidak perlu disimpan lagi.
fn save(hub: &Hub, name: &str) -> Result<bool, String> {
    let dir = folder(hub);
    let current = Backup {
        at: util::now(),
        deck: hub.deck(),
        personal: hub.personal(),
        assets: hub.assets.list(),
    };
    let current = serde_json::to_value(current).map_err(|e| e.to_string())?;
    let last = names(&dir).pop().and_then(|name| read(&dir, &name).ok());
    if last.is_some_and(|last| same(last, current.clone())) {
        return Ok(false);
    }
    fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    copy_new(hub.assets.dir(), &dir.join(assets::DIR)).map_err(|e| e.to_string())?;
    let text = serde_json::to_vec(&current).map_err(|e| e.to_string())?;
    fs::write(dir.join(format!("{name}.json")), text).map_err(|e| e.to_string())?;
    let all = names(&dir);
    for old in &all[..all.len().saturating_sub(KEEP)] {
        let _ = fs::remove_file(dir.join(format!("{old}.json")));
    }
    Ok(true)
}

/// Dua cadangan dianggap sama kalau hanya waktunya yang berbeda.
fn same(mut a: Value, mut b: Value) -> bool {
    a["at"].take();
    b["at"].take();
    a == b
}

/// Dari yang terbaru.
pub fn list(hub: &Hub) -> Value {
    let dir = folder(hub);
    let all: Vec<_> = names(&dir)
        .into_iter()
        .rev()
        .filter_map(|name| {
            let backup = read(&dir, &name).ok()?;
            let folders = || {
                let profiles = backup["deck"]["profiles"].as_array().into_iter().flatten();
                profiles.flat_map(|p| p["folders"].as_array().into_iter().flatten())
            };
            let tiles: usize = folders().map(|f| f["tiles"].as_array().map_or(0, Vec::len)).sum();
            Some(json!({
                "name": name,
                "at": backup["at"],
                "profiles": backup["deck"]["profiles"].as_array().map_or(0, Vec::len),
                "tiles": tiles,
            }))
        })
        .collect();
    json!({ "dir": dir, "items": all })
}

/// Keadaan sekarang dicadangkan dulu, jadi pemulihan yang keliru masih bisa dibatalkan.
pub fn restore(hub: &Hub, name: &str) -> Result<(), String> {
    let dir = folder(hub);
    if !names(&dir).iter().any(|n| n == name) {
        return Err("cadangan itu sudah tidak ada".into());
    }
    let backup: Backup = serde_json::from_value(read(&dir, name)?).map_err(|e| e.to_string())?;
    now(hub)?;
    copy_new(&dir.join(assets::DIR), hub.assets.dir()).map_err(|e| e.to_string())?;
    hub.assets.keep(&hub.store, &backup.assets)?;
    hub.restore(backup.deck, backup.personal)
}

fn folder(hub: &Hub) -> PathBuf {
    hub.backup_dir().unwrap_or_else(|| hub.store.dir().join(DIR))
}

fn names(dir: &Path) -> Vec<String> {
    let mut all: Vec<_> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| {
            let name = entry.file_name().into_string().ok()?;
            let name = name.strip_suffix(".json")?;
            // Folder pilihan pengguna boleh berisi berkas lain.
            name.starts_with("20").then(|| name.to_string())
        })
        .collect();
    all.sort();
    all
}

fn read(dir: &Path, name: &str) -> Result<Value, String> {
    let text = fs::read(dir.join(format!("{name}.json"))).map_err(|e| e.to_string())?;
    serde_json::from_slice(&text).map_err(|e| e.to_string())
}

fn copy_new(from: &Path, to: &Path) -> io::Result<()> {
    if from == to || !from.is_dir() {
        return Ok(());
    }
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)?.flatten() {
        let target = to.join(entry.file_name());
        if !target.exists() && entry.path().extension().is_some_and(|e| e != "tmp") {
            fs::copy(entry.path(), target)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{identity::Identity, store::temp_store};

    #[test]
    fn dicadangkan_lalu_dipulihkan() {
        let store = temp_store("cadangan-harian");
        let dir = store.dir().to_path_buf();
        store.write("settings.json", &json!({ "sounds_dir": dir.join("suara") })).unwrap();
        let identity = Identity::load(&store).unwrap();
        let hub = Hub::new(store, identity).unwrap();
        hub.set_var("mode", json!("kerja")).unwrap();
        daily(&hub, "2026-12-22").unwrap();
        daily(&hub, "2026-12-22").unwrap();
        // Hari berikutnya tidak ada yang berubah, jadi tidak ada cadangan baru.
        daily(&hub, "2026-12-23").unwrap();
        assert_eq!(names(&folder(&hub)), ["2026-12-22"]);

        let mut deck = hub.deck();
        deck.profiles[0].name = "Diubah".into();
        hub.save_deck(deck).unwrap();
        hub.set_var("mode", json!("main")).unwrap();
        restore(&hub, "2026-12-22").unwrap();
        assert_eq!(hub.deck().profiles[0].name, "Utama");
        assert_eq!(hub.vars.get("mode"), json!("kerja"));
        // Keadaan sebelum pemulihan ikut tersimpan.
        let all = list(&hub);
        assert_eq!(all["items"].as_array().unwrap().len(), 2);
        assert!(restore(&hub, "..\\deck").is_err());

        for n in 0..KEEP + 3 {
            hub.set_var("hitung", json!(n)).unwrap();
            save(&hub, &format!("2027-01-{:02}", n + 1)).unwrap();
        }
        assert_eq!(names(&folder(&hub)).len(), KEEP);
        fs::remove_dir_all(dir).unwrap();
    }
}
