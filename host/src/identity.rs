use crate::{dpapi, store::Store, util};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

const FILE: &str = "identity.json";

#[derive(Serialize, Deserialize)]
struct Saved {
    id: String,
    cert: String,
    key: String,
}

/// Sertifikat buatan sendiri. HP mengunci sidik jarinya saat pairing.
pub struct Identity {
    pub id: String,
    pub fingerprint: [u8; 32],
    pub tls: Arc<rustls::ServerConfig>,
}

impl Identity {
    pub fn load(store: &Store) -> Result<Self, Box<dyn std::error::Error>> {
        if let Some(saved) = store.read::<Saved>(FILE) {
            let cert = util::from_hex(&saved.cert);
            let key = util::from_hex(&saved.key).and_then(|k| dpapi::unprotect(&k));
            if let (Some(cert), Some(key)) = (cert, key) {
                return Self::build(saved.id, cert, key);
            }
            crate::log!("identitas lama tidak bisa dibuka, dibuat ulang; HP perlu pairing lagi");
        }

        let pair = rcgen::KeyPair::generate()?;
        let cert =
            rcgen::CertificateParams::new(vec!["rusdideck.local".into()])?.self_signed(&pair)?;
        let id = util::to_hex(&util::random::<8>());
        let (cert, key) = (cert.der().to_vec(), pair.serialize_der());
        let sealed = dpapi::protect(&key).ok_or("DPAPI menolak menyimpan kunci")?;
        store.write(
            FILE,
            &Saved { id: id.clone(), cert: util::to_hex(&cert), key: util::to_hex(&sealed) },
        )?;
        Self::build(id, cert, key)
    }

    fn build(id: String, cert: Vec<u8>, key: Vec<u8>) -> Result<Self, Box<dyn std::error::Error>> {
        let fingerprint = util::sha256(&cert);
        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let tls = rustls::ServerConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()?
            .with_no_client_auth()
            .with_single_cert(
                vec![CertificateDer::from(cert)],
                PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key)),
            )?;
        Ok(Self { id, fingerprint, tls: Arc::new(tls) })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn identitas_tetap_sama_setelah_dibuka_ulang() {
        let store = crate::store::temp_store("identitas");
        let first = Identity::load(&store).unwrap();
        let second = Identity::load(&store).unwrap();
        assert_eq!(first.id, second.id);
        assert_eq!(first.fingerprint, second.fingerprint);
        let _ = std::fs::remove_dir_all(store.dir());
    }
}
