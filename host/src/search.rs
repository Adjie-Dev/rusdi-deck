//! Mencari berkas suara di seluruh PC dari potongan nama berkas atau nama foldernya.
//!
//! Folder pribadi disisir langsung tiap pencarian, jadi unduhan baru segera ketemu. Isi drive yang
//! lain dicatat pelan-pelan di latar belakang, lalu dibaca dari catatan itu.

use crate::{sounds, store::Store, util};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant, UNIX_EPOCH},
};
use windows::{
    Win32::{
        Storage::FileSystem::{GetDriveTypeW, GetLogicalDrives},
        System::{
            Com::CoTaskMemFree,
            Threading::{GetCurrentThread, SetThreadPriority, THREAD_MODE_BACKGROUND_BEGIN},
        },
        UI::Shell::{
            FOLDERID_Desktop, FOLDERID_Documents, FOLDERID_Downloads, FOLDERID_Music,
            FOLDERID_SkyDrive, FOLDERID_Videos, KF_FLAG_DEFAULT, SHGetKnownFolderPath,
        },
    },
    core::{GUID, PCWSTR},
};

const NOTES: &str = "suara-pc.json";
const MOST: usize = 60;
const NEAR_LASTS: Duration = Duration::from_secs(10);
const NOTES_LAST: i64 = 12 * 3600;
const FIXED_DRIVE: u32 = 3;
/// Berisi ratusan ribu berkas tetapi bukan tempat orang menyimpan suara.
const SKIPPED: [&str; 7] = [
    "windows",
    "$recycle.bin",
    "system volume information",
    "node_modules",
    ".git",
    "winsxs",
    "windows.old",
];
/// Suara di bawah folder ini milik program atau game, bukan unduhan pengguna.
const BUNDLED: [&str; 11] = [
    "program files",
    "program files (x86)",
    "programdata",
    "appdata",
    "steam",
    "steamapps",
    "site-packages",
    "miniconda3",
    "resources",
    "assets",
    "support files",
];

#[derive(Clone, Serialize, Deserialize, Debug, PartialEq)]
pub struct Found {
    pub path: PathBuf,
    pub size: u64,
    /// Kapan terakhir diubah, detik sejak 1970.
    at: i64,
}

#[derive(Default, Serialize, Deserialize)]
struct Notes {
    at: i64,
    files: Vec<Found>,
}

#[derive(Default)]
pub struct Search {
    near: Mutex<Option<(Instant, Vec<Found>)>>,
    /// Hasil yang pernah ditampilkan. Layar hanya bisa meminta berkas yang ada di sini.
    shown: Mutex<HashMap<String, Found>>,
    noting: AtomicBool,
}

impl Search {
    pub fn find(
        &self,
        store: &Store,
        words: &str,
        bundled: bool,
        known: impl Fn(&Path) -> bool,
    ) -> Value {
        let found = pick(self.everything(store), words, bundled);
        let mut shown = self.shown.lock().unwrap();
        let items: Vec<_> = found
            .into_iter()
            .map(|f| {
                let id = util::to_hex(&util::sha256(f.path.to_string_lossy().as_bytes())[..8]);
                let item = json!({
                    "id": id,
                    "name": sounds::label(&f.path),
                    "place": place(&f.path),
                    "file": f.path,
                    "size": f.size,
                    "kept": known(&f.path),
                });
                shown.insert(id, f);
                item
            })
            .collect();
        json!({ "items": items, "noting": self.noting.load(Ordering::Relaxed) })
    }

    pub fn shown(&self, id: &str) -> Option<Found> {
        self.shown.lock().unwrap().get(id).cloned()
    }

    /// Berkas yang dipindah dikenali dari nama dan ukurannya.
    pub fn moved(&self, store: &Store, lost: &Path, size: u64) -> Option<PathBuf> {
        let name = lost.file_name()?.to_ascii_lowercase();
        self.everything(store)
            .into_iter()
            .find(|f| {
                f.size == size
                    && f.path.file_name().is_some_and(|n| n.to_ascii_lowercase() == name)
                    && f.path.is_file()
            })
            .map(|f| f.path)
    }

    fn everything(&self, store: &Store) -> Vec<Found> {
        let mut all = self.nearby();
        let notes: Notes = store.read(NOTES).unwrap_or_default();
        all.extend(notes.files);
        // Yang langsung disisir didahulukan karena pasti masih ada.
        let mut known = std::collections::HashSet::new();
        all.retain(|f| known.insert(f.path.to_string_lossy().to_lowercase()));
        all
    }

    fn nearby(&self) -> Vec<Found> {
        let mut near = self.near.lock().unwrap();
        if let Some((at, files)) = &*near
            && at.elapsed() < NEAR_LASTS
        {
            return files.clone();
        }
        let mut files = Vec::new();
        for folder in personal() {
            walk(folder, &mut files, None);
        }
        *near = Some((Instant::now(), files.clone()));
        files
    }

    /// Mencatat semua drive kalau catatannya belum ada atau sudah lama. Lama, jadi panggil dari
    /// thread sendiri; prioritasnya diturunkan supaya PC tidak terasa berat.
    pub fn note(&self, store: &Store) {
        let old: Notes = store.read(NOTES).unwrap_or_default();
        if util::now() - old.at < NOTES_LAST || self.noting.swap(true, Ordering::Relaxed) {
            return;
        }
        let _ = unsafe { SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN) };
        let start = Instant::now();
        // Folder milik program ditunda, supaya suara milik pengguna sudah bisa dicari lebih dulu.
        let (mut files, mut later) = (Vec::new(), Vec::new());
        for drive in drives() {
            walk(drive, &mut files, Some(&mut later));
        }
        let save = |at: i64, files: &Vec<Found>| {
            crate::log!("{} suara di PC dicatat dalam {:?}", files.len(), start.elapsed());
            if let Err(e) = store.write(NOTES, &Notes { at, files: files.clone() }) {
                crate::log!("catatan suara gagal disimpan: {e}");
            }
        };
        save(0, &files);
        for folder in later {
            walk(folder, &mut files, None);
        }
        save(util::now(), &files);
        self.noting.store(false, Ordering::Relaxed);
    }
}

/// Semua kata harus ada di nama berkas atau nama foldernya. Yang cocok di nama berkas naik ke atas.
fn pick(all: Vec<Found>, words: &str, bundled: bool) -> Vec<Found> {
    let words = plain(words);
    let words: Vec<_> = words.split_whitespace().collect();
    let mut found: Vec<_> = all
        .into_iter()
        .filter(|f| bundled || !is_bundled(&f.path))
        .filter_map(|f| {
            let name = plain(&f.path.file_stem()?.to_string_lossy());
            let path = plain(&f.path.to_string_lossy());
            let rank = if words.iter().all(|w| name.contains(w)) {
                u8::from(!words.first().is_some_and(|w| name.starts_with(w)))
            } else if words.iter().all(|w| path.contains(w)) {
                2
            } else {
                return None;
            };
            Some((rank, f))
        })
        .collect();
    found.sort_by_key(|(rank, f)| (*rank, -f.at));
    found.into_iter().take(MOST).map(|(_, f)| f).collect()
}

/// `HALAH_NYOCOT-final` dan `halah nyocot final` dianggap sama.
fn plain(text: &str) -> String {
    text.to_lowercase().replace(['_', '-', '.', '(', ')', '[', ']'], " ")
}

fn is_bundled(path: &Path) -> bool {
    let parent = path.parent().into_iter().flat_map(Path::components);
    parent.map(|c| c.as_os_str().to_ascii_lowercase()).any(|c| BUNDLED.iter().any(|b| c == *b))
}

/// Folder induknya, cukup dua tingkat terakhir supaya muat di satu baris.
fn place(path: &Path) -> String {
    let parts: Vec<_> = path
        .parent()
        .into_iter()
        .flat_map(Path::components)
        .map(|c| c.as_os_str().to_string_lossy().trim_end_matches('\\').to_string())
        .filter(|c| !c.is_empty())
        .collect();
    parts[parts.len().saturating_sub(2)..].join(" \u{203a} ")
}

/// `later` menampung folder milik program yang dilewati, untuk disisir belakangan.
fn walk(root: PathBuf, found: &mut Vec<Found>, mut later: Option<&mut Vec<PathBuf>>) {
    let mut left = vec![root];
    while let Some(dir) = left.pop() {
        let Ok(entries) = fs::read_dir(&dir) else { continue };
        for entry in entries.flatten() {
            let Ok(kind) = entry.file_type() else { continue };
            // Tautan folder dilewati: isinya sudah ada di tempat aslinya.
            if kind.is_dir() {
                let name = entry.file_name().to_ascii_lowercase();
                if SKIPPED.iter().any(|s| name == *s) {
                    continue;
                }
                match &mut later {
                    Some(later) if BUNDLED.iter().any(|b| name == *b) => later.push(entry.path()),
                    _ => left.push(entry.path()),
                }
            } else if kind.is_file()
                && let path = entry.path()
                && sounds::is_sound(&path)
                && let Ok(about) = entry.metadata()
            {
                let at = about.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok());
                let at = at.map_or(0, |t| t.as_secs() as i64);
                found.push(Found { path, size: about.len(), at });
            }
        }
    }
}

pub fn known_folder(id: &GUID) -> Option<PathBuf> {
    unsafe {
        let raw = SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, None).ok()?;
        let path = raw.to_string().ok();
        CoTaskMemFree(Some(raw.0 as _));
        path.map(PathBuf::from)
    }
}

fn personal() -> Vec<PathBuf> {
    let mut found: Vec<PathBuf> = Vec::new();
    for id in [
        FOLDERID_SkyDrive,
        FOLDERID_Downloads,
        FOLDERID_Desktop,
        FOLDERID_Music,
        FOLDERID_Videos,
        FOLDERID_Documents,
    ] {
        // Dokumen dan Desktop sering berada di dalam OneDrive, tidak perlu disisir dua kali.
        if let Some(folder) = known_folder(&id)
            && !found.iter().any(|f| folder.starts_with(f))
        {
            found.push(folder);
        }
    }
    found
}

fn drives() -> Vec<PathBuf> {
    let mask = unsafe { GetLogicalDrives() };
    (0..26u8)
        .filter(|i| mask & (1 << i) != 0)
        .map(|i| format!("{}:\\", char::from(b'A' + i)))
        .filter(|root| {
            let name = util::wide(root);
            unsafe { GetDriveTypeW(PCWSTR(name.as_ptr())) == FIXED_DRIVE }
        })
        .map(PathBuf::from)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(path: &str, at: i64) -> Found {
        Found { path: path.into(), size: 10, at }
    }

    #[test]
    fn cari_dari_nama_berkas_atau_folder() {
        let all = vec![
            found(r"D:\Meme\ketawa jahat.mp3", 5),
            found(r"C:\Users\aji\Downloads\HALAH_NYOCOT-final.mp3", 1),
            found(r"D:\Halah\bruh.mp3", 9),
            found(r"E:\steam\steamui\sounds\halah.wav", 9),
        ];
        let names = |words: &str, bundled| -> Vec<_> {
            pick(all.clone(), words, bundled).iter().map(|f| sounds::label(&f.path)).collect()
        };
        assert_eq!(names("nyocot halah", false), ["HALAH NYOCOT-final"]);
        assert_eq!(names("halah", false), ["HALAH NYOCOT-final", "bruh"]);
        assert_eq!(names("halah", true), ["halah", "HALAH NYOCOT-final", "bruh"]);
        assert_eq!(names("meme", false), ["ketawa jahat"]);
        assert_eq!(names("", false).len(), 3);
        assert!(names("tidak ada", false).is_empty());
    }

    #[test]
    fn letak_dibuat_pendek() {
        let short = |p: &str| place(Path::new(p));
        assert_eq!(short(r"C:\Users\aji\Downloads\a.mp3"), "aji \u{203a} Downloads");
        assert_eq!(short(r"D:\a.mp3"), "D:");
    }

    #[test]
    fn berkas_yang_dipindah_ketemu_lagi() {
        let root = std::env::temp_dir().join(format!("rusdi-cari-{}", std::process::id()));
        fs::create_dir_all(root.join("baru")).unwrap();
        let store = Store::open(root.join("data")).unwrap();
        let now = root.join("baru").join("Ketawa.mp3");
        fs::write(&now, b"isi suara").unwrap();
        let mut files = Vec::new();
        walk(root.clone(), &mut files, None);
        assert_eq!(files.len(), 1);
        store.write(NOTES, &Notes { at: 1, files }).unwrap();
        let search = Search::default();
        *search.near.lock().unwrap() = Some((Instant::now(), Vec::new()));
        let old = root.join("lama").join("ketawa.mp3");
        assert_eq!(search.moved(&store, &old, 9), Some(now));
        assert_eq!(search.moved(&store, &old, 8), None);
        let answer = search.find(&store, "ketawa", true, |_| false);
        let id = answer["items"][0]["id"].as_str().unwrap();
        assert!(search.shown(id).is_some() && search.shown("lain").is_none());
        let _ = fs::remove_dir_all(&root);
    }

    /// Mencatat seluruh drive sungguhan: `cargo test catat_pc -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn catat_pc() {
        let store = crate::store::temp_store("catat");
        let (search, start) = (Search::default(), Instant::now());
        println!("folder pribadi: {} suara, {:?}", search.nearby().len(), start.elapsed());
        let start = Instant::now();
        search.note(&store);
        let notes: Notes = store.read(NOTES).unwrap();
        println!("semua drive: {} suara, {:?}", notes.files.len(), start.elapsed());
        for drive in drives() {
            let files: Vec<_> = notes.files.iter().filter(|f| f.path.starts_with(&drive)).collect();
            let own = files.iter().filter(|f| !is_bundled(&f.path)).count();
            println!("{} {} suara, {own} milik sendiri", drive.display(), files.len());
        }
        let start = Instant::now();
        let answer = search.find(&store, "nyocot", false, |_| false);
        println!("cari nyocot: {:?}, {}", start.elapsed(), answer["items"][0]["place"]);
        let _ = fs::remove_dir_all(store.dir());
    }
}
