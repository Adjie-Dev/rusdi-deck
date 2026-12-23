use crate::search;
use std::{
    fs, io,
    path::{Path, PathBuf},
};
use windows::Win32::UI::Shell::FOLDERID_Music;

/// Awalan id tile yang dibuat otomatis dari isi folder Soundboard.
pub const PREFIX: &str = "suara:";
const EXTENSIONS: [&str; 8] = ["mp3", "wav", "flac", "ogg", "m4a", "aac", "mp4", "oga"];

#[derive(Clone, Debug, PartialEq)]
pub struct Sound {
    pub file: String,
    pub label: String,
}

pub fn default_dir() -> PathBuf {
    search::known_folder(&FOLDERID_Music).unwrap_or_default().join("Soundboard")
}

pub fn is_sound(path: &Path) -> bool {
    let extension = path.extension().and_then(|e| e.to_str()).map(str::to_lowercase);
    extension.is_some_and(|e| EXTENSIONS.contains(&e.as_str()))
}

/// Nama berkas tanpa akhiran, dirapikan supaya enak dibaca di tombol.
pub fn label(path: &Path) -> String {
    let name = path.file_stem().unwrap_or_default().to_string_lossy();
    name.replace('_', " ").trim().to_string()
}

pub fn list(dir: &Path) -> io::Result<Vec<Sound>> {
    let mut found: Vec<Sound> = fs::read_dir(dir)?
        .flatten()
        .filter(|entry| entry.file_type().is_ok_and(|t| t.is_file()))
        .filter_map(|entry| {
            let file = entry.file_name().into_string().ok()?;
            is_sound(Path::new(&file)).then(|| Sound { label: label(Path::new(&file)), file })
        })
        .collect();
    found.sort_by_cached_key(|s| s.label.to_lowercase());
    Ok(found)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hanya_berkas_suara_dan_urut() {
        let dir = std::env::temp_dir().join(format!("rusdi-suara-{}", std::process::id()));
        fs::create_dir_all(dir.join("folder.mp3")).unwrap();
        for name in ["wadidaw.MP3", "HALAH_NYOCOT.mp3", "catatan.txt", "bruh.mp3.crdownload"] {
            fs::write(dir.join(name), b"").unwrap();
        }
        let labels: Vec<_> = list(&dir).unwrap().into_iter().map(|s| s.label).collect();
        let _ = fs::remove_dir_all(&dir);
        assert_eq!(labels, ["HALAH NYOCOT", "wadidaw"]);
    }
}
