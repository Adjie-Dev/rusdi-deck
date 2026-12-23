use serde::Serialize;
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
};
use windows::{
    Win32::System::Registry::{HKEY_CURRENT_USER, RRF_RT_REG_SZ, RegGetValueW},
    core::w,
};

#[derive(Serialize)]
pub struct App {
    pub name: String,
    pub path: String,
    /// Asalnya kalau bukan dari Start Menu, misalnya Steam.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub from: Option<&'static str>,
    /// Gambar sampul untuk tombolnya.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub art: Option<String>,
}

/// Aplikasi di Start Menu, supaya pengguna memilih nama, bukan mencari berkas .exe.
pub fn list() -> Vec<App> {
    let mut found = BTreeMap::new();
    for root in ["ProgramData", "APPDATA"] {
        if let Some(root) = std::env::var_os(root) {
            collect(
                &PathBuf::from(root).join(r"Microsoft\Windows\Start Menu\Programs"),
                0,
                &mut found,
            );
        }
    }
    // Game Steam yang juga punya pintasan cukup muncul sekali, dari Steam.
    for game in steam_folder().map(|dir| games(&dir)).unwrap_or_default() {
        found.insert(game.name.to_lowercase(), game);
    }
    found.into_values().collect()
}

fn steam_folder() -> Option<PathBuf> {
    let mut data = [0u16; 512];
    let mut size = size_of_val(&data) as u32;
    unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!(r"Software\Valve\Steam"),
            w!("SteamPath"),
            RRF_RT_REG_SZ,
            None,
            Some(data.as_mut_ptr().cast()),
            Some(&mut size),
        )
    }
    .ok()
    .ok()?;
    let text = String::from_utf16_lossy(&data[..size as usize / 2]);
    Some(PathBuf::from(text.trim_end_matches('\0')))
}

/// Game yang sudah terpasang di semua folder Steam.
fn games(steam: &Path) -> Vec<App> {
    let list = std::fs::read_to_string(steam.join("steamapps/libraryfolders.vdf"));
    let mut folders: Vec<_> =
        fields(&list.unwrap_or_default(), "path").map(PathBuf::from).collect();
    if folders.is_empty() {
        folders.push(steam.into());
    }
    let manifests = folders
        .iter()
        .filter_map(|folder| std::fs::read_dir(folder.join("steamapps")).ok())
        .flat_map(|entries| entries.flatten().map(|entry| entry.path()))
        .filter(|path| path.extension().is_some_and(|e| e == "acf"));
    manifests
        .filter_map(|path| {
            let text = std::fs::read_to_string(path).ok()?;
            let id = fields(&text, "appid").next()?;
            let name = fields(&text, "name").next()?;
            let tool = ["Steamworks Common", "Steam Linux Runtime", "Proton"];
            if tool.iter().any(|start| name.starts_with(start))
                || !id.bytes().all(|b| b.is_ascii_digit())
            {
                return None;
            }
            let art = steam.join("appcache/librarycache").join(&id).join("library_600x900.jpg");
            Some(App {
                name,
                path: format!("steam://rungameid/{id}"),
                from: Some("Steam"),
                art: art.exists().then(|| art.to_string_lossy().into_owned()),
            })
        })
        .collect()
}

/// Isi semua baris `"nama"  "isi"` dari berkas setelan Steam.
fn fields<'a>(text: &'a str, name: &'a str) -> impl Iterator<Item = String> + 'a {
    text.lines().filter_map(move |line| {
        let (key, value) = line.trim().strip_prefix('"')?.split_once('"')?;
        let value = value.trim().strip_prefix('"')?.strip_suffix('"')?;
        (key == name).then(|| value.replace(r"\\", r"\"))
    })
}

fn collect(dir: &Path, depth: u8, found: &mut BTreeMap<String, App>) {
    let Ok(entries) = std::fs::read_dir(dir) else { return };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            if depth < 4 {
                collect(&path, depth + 1, found);
            }
            continue;
        }
        let shortcut = path.extension().is_some_and(|e| e.eq_ignore_ascii_case("lnk"));
        let Some(name) = path.file_stem().and_then(|n| n.to_str()).filter(|_| shortcut) else {
            continue;
        };
        if is_useful(name) {
            let path = path.to_string_lossy().into_owned();
            let app = App { name: name.into(), path, from: None, art: None };
            found.entry(name.to_lowercase()).or_insert(app);
        }
    }
}

fn is_useful(name: &str) -> bool {
    let name = name.to_lowercase();
    !["uninstall", "readme", "release notes", "documentation"].iter().any(|w| name.contains(w))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn game_steam_dari_semua_folder() {
        let root = std::env::temp_dir()
            .join(format!("deck-steam-{}", crate::util::to_hex(&crate::util::random::<6>())));
        let (steam, other) = (root.join("steam"), root.join("lain"));
        for dir in [&steam, &other] {
            std::fs::create_dir_all(dir.join("steamapps")).unwrap();
        }
        let art = steam.join("appcache/librarycache/10");
        std::fs::create_dir_all(&art).unwrap();
        std::fs::write(art.join("library_600x900.jpg"), b"x").unwrap();
        let escaped = |path: &Path| path.to_string_lossy().replace('\\', r"\\");
        let list = format!(
            "\"libraryfolders\"\n{{\n\t\"0\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n\t\"1\"\n\t{{\n\t\t\"path\"\t\t\"{}\"\n\t}}\n}}",
            escaped(&steam),
            escaped(&other)
        );
        std::fs::write(steam.join("steamapps/libraryfolders.vdf"), list).unwrap();
        let note = |dir: &Path, id: &str, name: &str| {
            let text =
                format!("\"AppState\"\n{{\n\t\"appid\"\t\t\"{id}\"\n\t\"name\"\t\t\"{name}\"\n}}");
            std::fs::write(dir.join(format!("steamapps/appmanifest_{id}.acf")), text).unwrap();
        };
        note(&steam, "10", "Counter-Strike");
        note(&steam, "228980", "Steamworks Common Redistributables");
        note(&other, "570", "Dota 2");
        let mut found = games(&steam);
        found.sort_by(|a, b| a.name.cmp(&b.name));
        let names: Vec<_> = found.iter().map(|g| (g.name.as_str(), g.path.as_str())).collect();
        assert_eq!(
            names,
            [("Counter-Strike", "steam://rungameid/10"), ("Dota 2", "steam://rungameid/570")]
        );
        assert!(found[0].art.is_some() && found[1].art.is_none());
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    #[ignore = "butuh Steam"]
    fn game_di_pc_ini() {
        for game in games(&steam_folder().unwrap()) {
            println!("{} {} {:?}", game.name, game.path, game.art);
        }
    }

    #[test]
    fn daftar_aplikasi_urut_dan_bersih() {
        let apps = super::list();
        let names: Vec<_> = apps.iter().map(|a| a.name.to_lowercase()).collect();
        assert!(names.is_sorted());
        assert!(!names.iter().any(|n| n.contains("uninstall")));
    }
}
