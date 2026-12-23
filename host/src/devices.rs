use crate::{store::Store, util};
use serde::{Deserialize, Serialize};
use std::time::{Duration, Instant};

const FILE: &str = "devices.json";
const WINDOW: Duration = Duration::from_secs(120);
const COOLDOWN: Duration = Duration::from_secs(20);

#[derive(Clone, Serialize, Deserialize)]
pub struct Device {
    pub id: String,
    pub name: String,
    token_hash: String,
}

/// Daftar HP yang boleh tersambung, plus aturan kapan HP baru boleh mendaftar.
pub struct Devices {
    list: Vec<Device>,
    open_until: Option<Instant>,
    blocked_until: Option<Instant>,
    busy: bool,
}

impl Devices {
    pub fn load(store: &Store) -> Self {
        Self {
            list: store.read(FILE).unwrap_or_default(),
            open_until: None,
            blocked_until: None,
            busy: false,
        }
    }

    pub fn list(&self) -> &[Device] {
        &self.list
    }

    pub fn open_pairing(&mut self, now: Instant) {
        self.open_until = Some(now + WINDOW);
        self.blocked_until = None;
    }

    /// Satu permintaan pada satu waktu, supaya PC tidak dibanjiri dialog.
    /// Kalau ditolak, isinya alasan untuk HP.
    pub fn begin_pairing(&mut self, now: Instant) -> Result<(), &'static str> {
        let open = self.list.is_empty() || self.open_until.is_some_and(|t| now < t);
        if self.busy || self.blocked_until.is_some_and(|t| now < t) {
            return Err("wait");
        }
        if !open {
            return Err("closed");
        }
        self.busy = true;
        Ok(())
    }

    pub fn end_pairing(&mut self, accepted: bool, now: Instant) {
        self.busy = false;
        if accepted {
            self.open_until = None;
        } else {
            self.blocked_until = Some(now + COOLDOWN);
        }
    }

    /// Mengembalikan token untuk HP. Yang disimpan di PC hanya hash-nya.
    pub fn add(&mut self, store: &Store, name: &str) -> std::io::Result<String> {
        let id = util::to_hex(&util::random::<8>());
        let secret = util::to_hex(&util::random::<32>());
        self.list.push(Device {
            id: id.clone(),
            name: name.into(),
            token_hash: util::to_hex(&util::sha256(secret.as_bytes())),
        });
        store.write(FILE, &self.list)?;
        Ok(format!("{id}.{secret}"))
    }

    pub fn remove(&mut self, store: &Store, id: &str) -> std::io::Result<()> {
        self.list.retain(|d| d.id != id);
        store.write(FILE, &self.list)
    }

    pub fn verify(&self, token: &str) -> Option<&Device> {
        let (id, secret) = token.split_once('.')?;
        let device = self.list.iter().find(|d| d.id == id)?;
        let hash = util::to_hex(&util::sha256(secret.as_bytes()));
        util::same_bytes(hash.as_bytes(), device.token_hash.as_bytes()).then_some(device)
    }
}

/// Kode yang tampil di HP dan PC. HP mengirim hash nonce-nya lebih dulu, jadi pihak yang
/// menyusup di tengah tidak bisa mencari nonce yang menghasilkan kode kembar.
pub fn pairing_code(fingerprint: &[u8; 32], phone: &[u8], host: &[u8]) -> String {
    let mut data = Vec::with_capacity(32 + phone.len() + host.len());
    data.extend_from_slice(fingerprint);
    data.extend_from_slice(phone);
    data.extend_from_slice(host);
    let hash = util::sha256(&data);
    let number = u32::from_be_bytes([hash[0], hash[1], hash[2], hash[3]]) % 1_000_000;
    format!("{number:06}")
}

pub fn clean_name(name: &str) -> String {
    let text: String = name.chars().filter(|c| !c.is_control()).take(40).collect();
    let text = text.trim();
    if text.is_empty() { "HP tanpa nama".into() } else { text.into() }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn token_hanya_cocok_untuk_pemiliknya() {
        let store = crate::store::temp_store("token");
        let mut devices = Devices::load(&store);
        let a = devices.add(&store, "Redmi").unwrap();
        let b = devices.add(&store, "Tablet").unwrap();
        assert_eq!(devices.verify(&a).unwrap().name, "Redmi");
        let mixed = format!("{}.{}", a.split_once('.').unwrap().0, b.split_once('.').unwrap().1);
        assert!(devices.verify(&mixed).is_none());
        assert!(devices.verify("").is_none());
        assert!(devices.verify("x.y").is_none());

        let mut reloaded = Devices::load(&store);
        assert!(reloaded.verify(&b).is_some());
        let id = reloaded.verify(&b).unwrap().id.clone();
        reloaded.remove(&store, &id).unwrap();
        assert!(reloaded.verify(&b).is_none());

        let saved = std::fs::read_to_string(store.dir().join(FILE)).unwrap();
        assert!(!saved.contains(a.split_once('.').unwrap().1));
        let _ = std::fs::remove_dir_all(store.dir());
    }

    #[test]
    fn pairing_tertutup_setelah_ada_hp() {
        let store = crate::store::temp_store("pairing");
        let mut devices = Devices::load(&store);
        let now = Instant::now();
        assert_eq!(devices.begin_pairing(now), Ok(()));
        assert_eq!(
            devices.begin_pairing(now),
            Err("wait"),
            "hanya satu permintaan pada satu waktu"
        );
        devices.add(&store, "Redmi").unwrap();
        devices.end_pairing(true, now);
        assert_eq!(devices.begin_pairing(now), Err("closed"));

        devices.open_pairing(now);
        assert_eq!(devices.begin_pairing(now), Ok(()));
        devices.end_pairing(false, now);
        assert_eq!(devices.begin_pairing(now), Err("wait"), "ditolak berarti harus menunggu");
        assert_eq!(devices.begin_pairing(now + COOLDOWN), Ok(()));
        devices.end_pairing(true, now);
        devices.open_pairing(now);
        assert_eq!(devices.begin_pairing(now + WINDOW), Err("closed"));
        let _ = std::fs::remove_dir_all(store.dir());
    }

    #[test]
    fn kode_bergantung_pada_semua_bahan() {
        let code = pairing_code(&[1; 32], b"hp", b"pc");
        assert_eq!(code, "790247", "harus sama dengan hitungan di HP");
        assert_eq!(code, pairing_code(&[1; 32], b"hp", b"pc"));
        assert_ne!(code, pairing_code(&[2; 32], b"hp", b"pc"));
        assert_ne!(code, pairing_code(&[1; 32], b"hq", b"pc"));
        assert_ne!(code, pairing_code(&[1; 32], b"hp", b"pd"));
    }

    #[test]
    fn nama_dibersihkan() {
        assert_eq!(clean_name(" Xiaomi\r\n 13 "), "Xiaomi 13");
        assert_eq!(clean_name("\n"), "HP tanpa nama");
        assert_eq!(clean_name(&"a".repeat(99)).len(), 40);
    }
}
