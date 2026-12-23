use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};

pub const FILE: &str = "deck.json";
/// Folder yang isinya dibuat otomatis dari berkas suara.
pub const SOUNDBOARD: &str = "soundboard";
const MAX_SIDE: u16 = 12;

/// Host hanya mengartikan susunan dan aksi. Isi `props` (warna, ikon, teks) urusan aplikasi HP.
#[derive(Clone, Serialize, Deserialize)]
pub struct Deck {
    pub profiles: Vec<Profile>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub automations: Vec<Automation>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub scripts: Vec<Script>,
    /// Warna bernama yang dipakai banyak tombol, misalnya `utama` = `#2196F3`.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub colors: BTreeMap<String, String>,
}

/// Aksi yang jalan sendiri.
#[derive(Clone, Serialize, Deserialize)]
pub struct Automation {
    pub id: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub off: bool,
    pub when: When,
    #[serde(default)]
    pub steps: Vec<Step>,
}

/// Rangkaian aksi yang dipakai banyak tombol.
#[derive(Clone, Serialize, Deserialize)]
pub struct Script {
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub steps: Vec<Step>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum When {
    /// `at` berbentuk `07:30`. Senin = 1, dan tanpa hari berarti setiap hari.
    Time {
        at: String,
        #[serde(default)]
        days: Vec<u8>,
    },
    Every {
        minutes: f64,
    },
    Var {
        var: String,
        is: String,
        #[serde(default)]
        value: Value,
    },
    Change {
        var: String,
    },
    Phone {
        on: bool,
    },
    /// `state`: `focus`, `open`, atau `close`.
    App {
        name: String,
        state: String,
    },
    Event {
        minutes: i64,
    },
    Start,
    #[serde(other)]
    Unknown,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Profile {
    pub id: String,
    pub name: String,
    pub cols: u16,
    pub rows: u16,
    /// Jarak, sudut, dan latar grid. Urusan tampilan, tidak diartikan host.
    #[serde(default, skip_serializing_if = "Map::is_empty")]
    pub props: Map<String, Value>,
    /// Program yang membuat HP pindah sendiri ke profil ini.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub apps: Vec<String>,
    pub folders: Vec<Folder>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Folder {
    pub id: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent: Option<String>,
    #[serde(default, skip_serializing_if = "Map::is_empty")]
    pub props: Map<String, Value>,
    pub tiles: Vec<Tile>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Tile {
    pub id: String,
    pub kind: String,
    pub x: u16,
    pub y: u16,
    pub w: u16,
    pub h: u16,
    #[serde(default)]
    pub props: Map<String, Value>,
    #[serde(default)]
    pub triggers: BTreeMap<String, Vec<Step>>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Step {
    pub action: String,
    #[serde(default)]
    pub args: Map<String, Value>,
    /// Aksi yang dimatikan sementara tanpa dihapus.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub off: bool,
    /// Catatan pengguna, tidak diartikan host.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub note: String,
}

impl Tile {
    fn fits(&self, cols: u16, rows: u16) -> bool {
        let inside =
            |at: u16, size: u16, side| size > 0 && at.checked_add(size).is_some_and(|e| e <= side);
        inside(self.x, self.w, cols) && inside(self.y, self.h, rows)
    }

    fn overlaps(&self, other: &Tile) -> bool {
        self.x < other.x + other.w
            && other.x < self.x + self.w
            && self.y < other.y + other.h
            && other.y < self.y + self.h
    }
}

impl Deck {
    pub fn starter() -> Self {
        let tile = |id: &str, x, label: &str, icon: &str, color: &str, target: &str| Tile {
            id: id.into(),
            kind: "button".into(),
            x,
            y: 0,
            w: 1,
            h: 1,
            props: json!({ "label": label, "icon": icon, "color": color })
                .as_object()
                .cloned()
                .unwrap_or_default(),
            triggers: BTreeMap::from([(
                "tap".to_string(),
                vec![Step {
                    action: "open".into(),
                    args: json!({ "target": target }).as_object().cloned().unwrap_or_default(),
                    off: false,
                    note: String::new(),
                }],
            )]),
        };
        Self {
            profiles: vec![Profile {
                id: "utama".into(),
                name: "Utama".into(),
                cols: 5,
                rows: 3,
                props: Map::new(),
                apps: Vec::new(),
                folders: vec![Folder {
                    id: "beranda".into(),
                    name: "Beranda".into(),
                    parent: None,
                    props: Map::new(),
                    tiles: vec![
                        tile("kalkulator", 0, "Kalkulator", "calculate", "#2F6F62", "calc.exe"),
                        tile("berkas", 1, "Berkas", "folder", "#8A5A2B", "explorer.exe"),
                    ],
                }],
            }],
            automations: Vec::new(),
            scripts: Vec::new(),
            colors: BTreeMap::new(),
        }
    }

    pub fn tile(&self, id: &str) -> Option<&Tile> {
        self.profiles.iter().flat_map(|p| &p.folders).flat_map(|f| &f.tiles).find(|t| t.id == id)
    }

    /// `true` kalau ada tombol yang ikut berubah.
    pub fn rename_sound(&mut self, old: &str, new: &str) -> bool {
        fn rename(key: &str, value: &mut Value, old: &str, new: &str) -> usize {
            match value {
                Value::String(file) if key == "file" && file == old => {
                    *file = new.into();
                    1
                }
                Value::Object(map) => map.iter_mut().map(|(k, v)| rename(k, v, old, new)).sum(),
                Value::Array(items) => items.iter_mut().map(|v| rename(key, v, old, new)).sum(),
                _ => 0,
            }
        }
        let tiles = self
            .profiles
            .iter_mut()
            .flat_map(|p| &mut p.folders)
            .flat_map(|f| &mut f.tiles)
            .flat_map(|t| t.triggers.values_mut())
            .flatten();
        let steps = tiles
            .chain(self.automations.iter_mut().flat_map(|a| &mut a.steps))
            .chain(self.scripts.iter_mut().flat_map(|s| &mut s.steps));
        let changed: usize =
            steps.flat_map(|s| &mut s.args).map(|(k, v)| rename(k, v, old, new)).sum();
        changed > 0
    }

    fn steps(&self) -> impl Iterator<Item = &Step> {
        self.profiles
            .iter()
            .flat_map(|p| &p.folders)
            .flat_map(|f| &f.tiles)
            .flat_map(|t| t.triggers.values().flatten())
            .chain(self.automations.iter().flat_map(|a| &a.steps))
            .chain(self.scripts.iter().flat_map(|s| &s.steps))
    }

    pub fn used_vars(&self) -> BTreeSet<String> {
        let mut found = BTreeSet::new();
        for tile in self.profiles.iter().flat_map(|p| &p.folders).flat_map(|f| &f.tiles) {
            tile.props.iter().for_each(|(key, value)| match value {
                Value::String(name) if key == "var" => {
                    found.insert(name.clone());
                }
                other => crate::vars::used_in(other, &mut found),
            });
        }
        // Nilai yang hanya dicek di dalam aksi juga perlu diukur.
        for step in self.steps() {
            crate::vars::used_in(&Value::Object(step.args.clone()), &mut found);
        }
        found
    }

    /// Susunan dari editor diperiksa dulu, supaya kesalahan tidak ikut tersimpan.
    pub fn check(&self) -> Result<(), String> {
        let mut ids = BTreeSet::new();
        let mut unique = |id: &str| !id.is_empty() && ids.insert(id.to_string());
        if self.profiles.is_empty() {
            return Err("harus ada minimal satu profil".into());
        }
        let routines =
            self.automations.iter().map(|a| &a.id).chain(self.scripts.iter().map(|s| &s.id));
        for id in routines {
            if !unique(id) {
                return Err("ada automation atau script kembar".into());
            }
        }
        for profile in &self.profiles {
            if !unique(&profile.id) || profile.folders.is_empty() {
                return Err(format!("profil {} tidak lengkap", profile.name));
            }
            if !(1..=MAX_SIDE).contains(&profile.cols) || !(1..=MAX_SIDE).contains(&profile.rows) {
                return Err(format!("ukuran grid harus 1 sampai {MAX_SIDE}"));
            }
            for folder in &profile.folders {
                if !unique(&folder.id) || folder.id == SOUNDBOARD {
                    return Err(format!("folder {} bermasalah", folder.name));
                }
                let known = |id: &String| profile.folders.iter().any(|f| f.id == *id);
                if folder.parent.as_ref().is_some_and(|p| *p == folder.id || !known(p)) {
                    return Err(format!("induk folder {} tidak ada", folder.name));
                }
                for (i, tile) in folder.tiles.iter().enumerate() {
                    if !unique(&tile.id) || tile.id.starts_with(crate::sounds::PREFIX) {
                        return Err("ada tombol kembar".into());
                    }
                    if !tile.fits(profile.cols, profile.rows) {
                        return Err("ada tombol di luar grid".into());
                    }
                    if folder.tiles[..i].iter().any(|other| other.overlaps(tile)) {
                        return Err("ada tombol yang bertumpuk".into());
                    }
                }
            }
        }
        Ok(())
    }

    /// HP cukup tahu pemicu mana yang terisi. Isi aksi (perintah, alamat) tetap di PC.
    pub fn for_phone(&self) -> Value {
        let mut value = json!({ "profiles": self.profiles, "colors": self.colors });
        for profile in value["profiles"].as_array_mut().into_iter().flatten() {
            profile.as_object_mut().map(|p| p.remove("apps"));
        }
        for tile in value["profiles"]
            .as_array_mut()
            .into_iter()
            .flatten()
            .filter_map(|p| p["folders"].as_array_mut())
            .flatten()
            .filter_map(|f| f["tiles"].as_array_mut())
            .flatten()
        {
            let names: Vec<_> = tile["triggers"]
                .as_object()
                .into_iter()
                .flatten()
                .filter(|(_, steps)| steps.as_array().is_some_and(|s| !s.is_empty()))
                .map(|(name, _)| name.clone())
                .collect();
            let sound =
                tile["triggers"].as_object().into_iter().flatten().find_map(|(_, steps)| {
                    let step = steps.as_array()?.iter().find(|s| s["action"] == "sound")?;
                    Some(format!("{}{}", crate::sounds::PREFIX, step["args"]["file"].as_str()?))
                });
            if let Some(sound) = sound {
                tile["sound"] = sound.into();
            }
            tile["triggers"] = names.into();
        }
        value
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn suara_yang_pindah_diperbarui_di_semua_tombol() {
        let mut deck = Deck::starter();
        let steps = json!([
            { "action": "if", "args": { "var": "a", "then": [
                { "action": "sound", "args": { "file": "D:\\lama\\a.mp3" } }
            ] } },
            { "action": "sound", "args": { "file": "lain.mp3" } }
        ]);
        let tile = &mut deck.profiles[0].folders[0].tiles[0];
        tile.triggers.insert("down".into(), serde_json::from_value(steps).unwrap());
        assert!(deck.rename_sound("D:\\lama\\a.mp3", "E:\\a.mp3"));
        assert!(!deck.rename_sound("D:\\lama\\a.mp3", "E:\\a.mp3"));
        let text = serde_json::to_string(&deck).unwrap();
        assert!(
            text.contains("E:\\\\a.mp3") && text.contains("lain.mp3") && !text.contains("lama")
        );
    }

    #[test]
    fn hp_tidak_menerima_isi_aksi() {
        let deck = Deck::starter();
        let sent = deck.for_phone();
        assert!(!sent.to_string().contains("calc.exe"));
        assert_eq!(sent["profiles"][0]["folders"][0]["tiles"][0]["triggers"], json!(["tap"]));
        assert_eq!(deck.tile("berkas").unwrap().triggers["tap"][0].action, "open");
        assert!(deck.tile("tidak-ada").is_none());
    }

    #[test]
    fn variabel_di_tampilan_dan_aksi_terpakai() {
        let mut deck = Deck::starter();
        let tile = &mut deck.profiles[0].folders[0].tiles[0];
        tile.props.insert("label".into(), "RAM {{ram}}%".into());
        tile.triggers.insert(
            "hold".into(),
            vec![Step {
                action: "if".into(),
                args: json!({ "var": "cpu", "then": [{ "args": { "text": "{{volume}}" } }] })
                    .as_object()
                    .cloned()
                    .unwrap(),
                off: false,
                note: String::new(),
            }],
        );
        assert_eq!(deck.used_vars().iter().collect::<Vec<_>>(), ["cpu", "ram", "volume"]);
    }

    #[test]
    fn susunan_salah_ditolak() {
        type Damage = fn(&mut Deck);
        assert_eq!(Deck::starter().check(), Ok(()));
        let broken: [(&str, Damage); 8] = [
            ("tanpa profil", |d| d.profiles.clear()),
            ("tanpa folder", |d| d.profiles[0].folders.clear()),
            ("grid nol", |d| d.profiles[0].cols = 0),
            ("keluar grid", |d| d.profiles[0].folders[0].tiles[0].x = 5),
            ("angka meluap", |d| d.profiles[0].folders[0].tiles[0].x = u16::MAX),
            ("bertumpuk", |d| d.profiles[0].folders[0].tiles[0].w = 2),
            ("kembar", |d| d.profiles[0].folders[0].tiles[0].id = "berkas".into()),
            ("induk hilang", |d| d.profiles[0].folders[0].parent = Some("entah".into())),
        ];
        for (name, damage) in broken {
            let mut deck = Deck::starter();
            damage(&mut deck);
            assert!(deck.check().is_err(), "{name}");
        }
    }
}
