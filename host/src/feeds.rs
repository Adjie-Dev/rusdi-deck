use crate::hub::Hub;
use serde_json::{Map, Value};
use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    sync::{Arc, Mutex},
};

/// Data widget yang lebih besar dari satu nilai, misalnya limit dan mixer.
/// Sumbernya hanya bekerja selama ada layar yang sedang menampilkan widgetnya.
#[derive(Default)]
pub struct Feeds {
    values: Mutex<BTreeMap<String, Value>>,
    seen: Mutex<Seen>,
}

#[derive(Default)]
struct Seen {
    last: u64,
    screens: HashMap<u64, BTreeSet<String>>,
}

impl Feeds {
    /// `true` kalau isinya berubah dan perlu dikirim.
    pub fn set(&self, name: &str, value: Value) -> bool {
        let mut values = self.values.lock().unwrap();
        if values.get(name) == Some(&value) {
            return false;
        }
        values.insert(name.into(), value);
        true
    }

    pub fn get(&self, name: &str) -> Value {
        self.values.lock().unwrap().get(name).cloned().unwrap_or_default()
    }

    pub fn wanted(&self, kind: &str) -> bool {
        self.seen.lock().unwrap().screens.values().any(|kinds| kinds.contains(kind))
    }

    fn all(&self) -> Map<String, Value> {
        self.values.lock().unwrap().clone().into_iter().collect()
    }
}

/// Satu layar yang tersambung, HP atau jendela PC, beserta jenis widget yang sedang terlihat.
pub struct Screen {
    hub: Arc<Hub>,
    id: u64,
}

impl Screen {
    pub fn open(hub: &Arc<Hub>) -> Self {
        let mut seen = hub.feeds.seen.lock().unwrap();
        seen.last += 1;
        let id = seen.last;
        seen.screens.insert(id, BTreeSet::new());
        Self { hub: hub.clone(), id }
    }

    /// Mengembalikan data terakhir supaya widget langsung terisi tanpa menunggu perubahan.
    pub fn sees(&self, kinds: BTreeSet<String>) -> Map<String, Value> {
        self.hub.feeds.seen.lock().unwrap().screens.insert(self.id, kinds);
        self.hub.views_changed();
        self.hub.feeds.all()
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        self.hub.feeds.seen.lock().unwrap().screens.remove(&self.id);
        self.hub.views_changed();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn hanya_perubahan_yang_dikirim() {
        let feeds = Feeds::default();
        assert!(feeds.set("limits", json!({ "claude": 27 })));
        assert!(!feeds.set("limits", json!({ "claude": 27 })));
        assert!(feeds.set("limits", json!({ "claude": 28 })));
        assert!(!feeds.wanted("limits"));
        feeds.seen.lock().unwrap().screens.insert(1, BTreeSet::from(["limits".into()]));
        assert!(feeds.wanted("limits") && !feeds.wanted("mixer"));
    }
}
