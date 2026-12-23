//! Gambar dan huruf milik pengguna. Namanya memuat sidik isi, jadi isi yang sama disimpan
//! sekali saja dan salinan di HP tidak pernah basi.

use crate::{helper, store::Store, util};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    fs,
    path::{Path, PathBuf},
    sync::Mutex,
};

const LIST: &str = "assets.json";
pub const DIR: &str = "berkas";
/// Huruf dan gambar bergerak disimpan apa adanya, jadi ukurannya dibatasi.
const LARGEST: u64 = 8 << 20;
const MOST_AT_ONCE: usize = 300;
const FONTS: [&str; 2] = ["ttf", "otf"];
/// Bisa bergerak, dan akan berhenti bergerak kalau disusun ulang.
const MOVING: [&str; 2] = ["gif", "webp"];
const PICTURES: [&str; 11] =
    ["png", "jpg", "jpeg", "gif", "webp", "bmp", "ico", "tif", "tiff", "heic", "avif"];

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Image,
    Font,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Asset {
    pub id: String,
    pub name: String,
    pub kind: Kind,
}

pub struct Assets {
    dir: PathBuf,
    list: Mutex<Vec<Asset>>,
}

impl Assets {
    pub fn open(store: &Store) -> Self {
        Self { dir: store.dir().join(DIR), list: Mutex::new(store.read(LIST).unwrap_or_default()) }
    }

    pub fn list(&self) -> Vec<Asset> {
        self.list.lock().unwrap().clone()
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// Isi berkas dalam base64. Hanya yang ada di daftar, jadi HP tidak bisa meminta berkas lain.
    pub fn read(&self, id: &str) -> Option<String> {
        self.list.lock().unwrap().iter().find(|a| a.id == id)?;
        fs::read(self.dir.join(id)).ok().map(|data| util::base64(&data))
    }

    /// Memasukkan berkas atau seisi folder. Jawabannya yang berhasil dan alasan kegagalan terakhir.
    pub fn add(&self, store: &Store, paths: &[String]) -> (Vec<Asset>, Option<String>) {
        let mut problem = None;
        let mut added = Vec::new();
        for path in expand(paths) {
            match self.bring(&path) {
                Ok(asset) => added.push(asset),
                Err(e) => {
                    let name = path.file_name().unwrap_or_default().to_string_lossy();
                    problem = Some(format!("{name}: {e}"));
                }
            }
        }
        if let Err(e) = self.keep(store, &added) {
            problem = Some(e);
        }
        (added, problem)
    }

    fn bring(&self, path: &Path) -> Result<Asset, String> {
        let kind = kind_of(path).ok_or("jenis berkas ini belum didukung")?;
        let name = path.file_stem().unwrap_or_default().to_string_lossy().into_owned();
        let ext = extension(path);
        let raw = kind == Kind::Font || MOVING.contains(&ext.as_str());
        fs::create_dir_all(&self.dir).map_err(|e| e.to_string())?;
        if raw {
            let size = fs::metadata(path).map_err(|e| e.to_string())?.len();
            if size > LARGEST {
                return Err(format!("lebih dari {} MB, terlalu berat untuk HP", LARGEST >> 20));
            }
            let data = fs::read(path).map_err(|e| e.to_string())?;
            if !genuine(&data) {
                return Err("isinya rusak atau bukan jenis itu".into());
            }
            return self.put(&data, &ext, name, kind);
        }
        let data = self.convert(|to| helper::shrink(&path.to_string_lossy(), to))?;
        let ext = if data.starts_with(&[0xFF, 0xD8]) { "jpg" } else { "png" };
        self.put(&data, ext, name, kind)
    }

    /// Menampung hasil proses pembantu di berkas sementara.
    fn convert(&self, run: impl Fn(&str) -> Result<(), String>) -> Result<Vec<u8>, String> {
        let temp = self.dir.join(format!("{}.tmp", util::to_hex(&util::random::<6>())));
        let data =
            run(&temp.to_string_lossy()).and_then(|()| fs::read(&temp).map_err(|e| e.to_string()));
        let _ = fs::remove_file(&temp);
        data
    }

    /// Ikon sebuah aplikasi atau berkas, disimpan sebagai gambar biasa.
    pub fn icon_of(&self, store: &Store, path: &str) -> Result<Asset, String> {
        fs::create_dir_all(&self.dir).map_err(|e| e.to_string())?;
        let name = Path::new(path).file_stem().unwrap_or_default().to_string_lossy().into_owned();
        let data = self.convert(|to| helper::icon_of(path, to))?;
        let asset = self.put(&data, "png", name, Kind::Image)?;
        self.keep(store, std::slice::from_ref(&asset))?;
        Ok(asset)
    }

    fn put(&self, data: &[u8], ext: &str, name: String, kind: Kind) -> Result<Asset, String> {
        let id = name_for(data, ext);
        fs::write(self.dir.join(&id), data).map_err(|e| e.to_string())?;
        Ok(Asset { id, name, kind })
    }

    /// Menambah ke daftar tanpa menggandakan isi yang sama.
    pub fn keep(&self, store: &Store, new: &[Asset]) -> Result<(), String> {
        let mut list = self.list.lock().unwrap();
        for asset in new {
            if list.iter().all(|a| a.id != asset.id) {
                list.push(asset.clone());
            }
        }
        store.write(LIST, &*list).map_err(|e| e.to_string())
    }

    pub fn remove(&self, store: &Store, id: &str) -> Result<(), String> {
        let mut list = self.list.lock().unwrap();
        let before = list.len();
        list.retain(|a| a.id != id);
        if list.len() == before {
            return Ok(());
        }
        store.write(LIST, &*list).map_err(|e| e.to_string())?;
        fs::remove_file(self.dir.join(id)).map_err(|e| e.to_string())
    }

    /// Satu berkas yang bisa dibagikan: isi [data] beserta gambar dan huruf yang dipakainya.
    pub fn pack(&self, data: &Value) -> Value {
        let text = data.to_string();
        let used: Vec<_> = self
            .list()
            .into_iter()
            .filter(|a| text.contains(&a.id))
            .filter_map(|a| {
                let data = self.read(&a.id)?;
                Some(json!({ "id": a.id, "name": a.name, "kind": a.kind, "data": data }))
            })
            .collect();
        json!({ "rusdi_deck": 1, "data": data, "assets": used })
    }

    pub fn unpack(&self, store: &Store, text: &[u8]) -> Result<Value, String> {
        let mut pack: Value =
            serde_json::from_slice(text).map_err(|_| "ini bukan berkas Rusdi Deck")?;
        if pack["rusdi_deck"] != 1 {
            return Err("ini bukan berkas Rusdi Deck".into());
        }
        fs::create_dir_all(&self.dir).map_err(|e| e.to_string())?;
        let mut new = Vec::new();
        for item in pack["assets"].as_array().into_iter().flatten() {
            let asset: Asset = serde_json::from_value(item.clone()).map_err(|e| e.to_string())?;
            let data = item["data"].as_str().and_then(util::from_base64);
            let data = data.ok_or("gambarnya tidak lengkap")?;
            // Nama dari berkas orang lain tidak dipercaya: harus cocok dengan isinya.
            let ext = extension(Path::new(&asset.id));
            if kind_of(Path::new(&asset.id)) != Some(asset.kind)
                || name_for(&data, &ext) != asset.id
            {
                return Err("isinya sudah diubah orang".into());
            }
            fs::write(self.dir.join(&asset.id), data).map_err(|e| e.to_string())?;
            new.push(asset);
        }
        self.keep(store, &new)?;
        Ok(pack["data"].take())
    }
}

fn name_for(data: &[u8], ext: &str) -> String {
    format!("{}.{ext}", util::to_hex(&util::sha256(data)[..8]))
}

fn extension(path: &Path) -> String {
    path.extension().unwrap_or_default().to_string_lossy().to_lowercase()
}

fn kind_of(path: &Path) -> Option<Kind> {
    let ext = extension(path);
    if FONTS.contains(&ext.as_str()) {
        Some(Kind::Font)
    } else {
        PICTURES.contains(&ext.as_str()).then_some(Kind::Image)
    }
}

fn genuine(data: &[u8]) -> bool {
    [b"GIF8".as_slice(), b"RIFF", b"OTTO", b"true", &[0, 1, 0, 0]]
        .iter()
        .any(|h| data.starts_with(h))
}

fn expand(paths: &[String]) -> Vec<PathBuf> {
    let mut all = Vec::new();
    for path in paths.iter().map(PathBuf::from) {
        if !path.is_dir() {
            all.push(path);
            continue;
        }
        let inside = fs::read_dir(&path).into_iter().flatten().flatten().map(|e| e.path());
        let mut inside: Vec<_> = inside.filter(|p| p.is_file() && kind_of(p).is_some()).collect();
        inside.sort();
        all.extend(inside);
    }
    all.truncate(MOST_AT_ONCE);
    all
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::temp_store;

    #[test]
    fn huruf_dikemas_dan_dibuka_di_pc_lain() {
        let (mine, other) = (temp_store("berkas-a"), temp_store("berkas-b"));
        let font = mine.dir().join("Tulisan Tangan.ttf");
        fs::write(&font, [0, 1, 0, 0, 7, 7]).unwrap();
        let assets = Assets::open(&mine);
        let paths = [font.to_string_lossy().into_owned()];
        let (added, problem) = assets.add(&mine, &paths);
        assert_eq!(problem, None);
        assert_eq!((added[0].name.as_str(), added[0].kind), ("Tulisan Tangan", Kind::Font));
        assets.add(&mine, &paths);
        assert_eq!(assets.list().len(), 1);

        let id = &added[0].id;
        let pack = assets.pack(&json!({ "font": id }));
        assert_eq!(assets.pack(&json!({}))["assets"], json!([]));
        let there = Assets::open(&other);
        assert!(there.read(id).is_none());
        let data = there.unpack(&other, pack.to_string().as_bytes()).unwrap();
        assert_eq!(data["font"], json!(id));
        assert_eq!(there.read(id), assets.read(id));

        // Nama yang mencoba keluar dari foldernya ditolak.
        let mut bad = pack;
        bad["assets"][0]["id"] = json!("..\\..\\jahat.ttf");
        assert!(there.unpack(&other, bad.to_string().as_bytes()).is_err());
        assert!(there.unpack(&other, b"{}").is_err());

        assets.remove(&mine, id).unwrap();
        assert!(assets.read(id).is_none() && Assets::open(&mine).list().is_empty());
        for store in [mine, other] {
            fs::remove_dir_all(store.dir()).unwrap();
        }
    }

    #[test]
    fn berkas_yang_salah_dijelaskan() {
        let store = temp_store("berkas-c");
        let assets = Assets::open(&store);
        let (gif, text) = (store.dir().join("a.gif"), store.dir().join("b.txt"));
        fs::write(&gif, b"bukan gif").unwrap();
        fs::write(&text, b"halo").unwrap();
        for path in [gif, text] {
            let (added, problem) = assets.add(&store, &[path.to_string_lossy().into_owned()]);
            assert!(added.is_empty() && problem.is_some());
        }
        fs::remove_dir_all(store.dir()).unwrap();
    }
}
