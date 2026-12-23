use serde::{Serialize, de::DeserializeOwned};
use std::{
    fs, io,
    path::{Path, PathBuf},
    thread,
    time::Duration,
};

/// ERROR_ACCESS_DENIED dan ERROR_SHARING_VIOLATION.
const IN_USE: [Option<i32>; 2] = [Some(5), Some(32)];
const TRIES: u32 = 20;
const TRY_AGAIN: Duration = Duration::from_millis(15);

/// Data disimpan sebagai JSON. Versi sebelumnya selalu tersisa di `.bak`.
#[derive(Clone)]
pub struct Store {
    dir: PathBuf,
}

impl Store {
    pub fn open(dir: PathBuf) -> io::Result<Self> {
        fs::create_dir_all(&dir)?;
        Ok(Self { dir })
    }

    pub fn default_dir() -> PathBuf {
        if let Some(dir) = std::env::var_os("RUSDI_DATA") {
            return dir.into();
        }
        PathBuf::from(std::env::var_os("APPDATA").unwrap_or_default()).join("Rusdi Deck")
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    pub fn read<T: DeserializeOwned>(&self, name: &str) -> Option<T> {
        let main = self.dir.join(name);
        let parse = |path: &Path| {
            let bytes = fs::read(path).ok()?;
            match serde_json::from_slice(&bytes) {
                Ok(value) => Some(value),
                Err(e) => {
                    crate::log!("{} rusak: {e}", path.display());
                    None
                }
            }
        };
        parse(&main).or_else(|| parse(&backup(&main)))
    }

    pub fn write<T: Serialize>(&self, name: &str, value: &T) -> io::Result<()> {
        let main = self.dir.join(name);
        let temp = self.dir.join(format!("{name}.tmp"));
        fs::write(&temp, serde_json::to_vec_pretty(value)?)?;
        // Berkas yang sudah rusak tidak boleh menimpa cadangan yang masih baik.
        let healthy = fs::read(&main)
            .is_ok_and(|bytes| serde_json::from_slice::<serde::de::IgnoredAny>(&bytes).is_ok());
        if healthy {
            rename(&main, &backup(&main))?;
        }
        rename(&temp, &main)
    }

    /// Menghapus berkas beserta cadangannya, untuk isi yang tidak boleh tersisa.
    pub fn remove(&self, name: &str) -> io::Result<()> {
        let main = self.dir.join(name);
        for path in [backup(&main), main] {
            match fs::remove_file(path) {
                Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
                _ => {}
            }
        }
        Ok(())
    }
}

/// Pemindai virus dan pencadang awan membuka berkas yang baru ditulis selama beberapa milidetik,
/// dan selama itu Windows menolak mengganti namanya.
fn rename(from: &Path, to: &Path) -> io::Result<()> {
    for _ in 1..TRIES {
        match fs::rename(from, to) {
            Err(e) if IN_USE.contains(&e.raw_os_error()) => thread::sleep(TRY_AGAIN),
            done => return done,
        }
    }
    fs::rename(from, to)
}

fn backup(path: &Path) -> PathBuf {
    let mut name = path.as_os_str().to_owned();
    name.push(".bak");
    name.into()
}

#[cfg(test)]
pub fn temp_store(name: &str) -> Store {
    let dir = std::env::temp_dir().join(format!("rusdi-{name}-{}", std::process::id()));
    let _ = fs::remove_dir_all(&dir);
    Store::open(dir).unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn berkas_rusak_kembali_ke_cadangan() {
        let store = temp_store("cadangan");
        store.write("a.json", &1).unwrap();
        store.write("a.json", &2).unwrap();
        fs::write(store.dir().join("a.json"), b"{rusak").unwrap();
        assert_eq!(store.read::<i32>("a.json"), Some(1));

        store.write("a.json", &3).unwrap();
        assert_eq!(store.read::<i32>("a.json"), Some(3));
        fs::write(store.dir().join("a.json"), b"").unwrap();
        assert_eq!(store.read::<i32>("a.json"), Some(1));
        let _ = fs::remove_dir_all(store.dir());
    }

    #[test]
    fn berkas_belum_ada() {
        let store = temp_store("kosong");
        assert_eq!(store.read::<i32>("a.json"), None);
        let _ = fs::remove_dir_all(store.dir());
    }

    #[test]
    fn berkas_yang_sedang_dibuka_program_lain_tetap_tersimpan() {
        use std::os::windows::fs::OpenOptionsExt;
        let store = temp_store("dipakai");
        store.write("a.json", &1).unwrap();
        // Tanpa izin hapus, Windows menolak mengganti nama berkasnya.
        let main = store.dir().join("a.json");
        let held = fs::OpenOptions::new().read(true).share_mode(3).open(main).unwrap();
        let release = thread::spawn(move || {
            thread::sleep(Duration::from_millis(80));
            drop(held);
        });
        store.write("a.json", &2).unwrap();
        release.join().unwrap();
        assert_eq!(store.read::<i32>("a.json"), Some(2));
        fs::remove_dir_all(store.dir()).unwrap();
    }
}
