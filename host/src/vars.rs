use crate::actions::{Args, plain};
use serde_json::{Map, Value};
use std::{
    collections::{BTreeSet, HashMap},
    sync::Mutex,
};

/// Nilai yang bisa ditampilkan di tombol atau dipakai dalam aksi, misalnya `cpu` dan `volume`.
#[derive(Default)]
pub struct Vars {
    inner: Mutex<Inner>,
}

#[derive(Default)]
struct Inner {
    values: HashMap<String, Value>,
    changed: BTreeSet<String>,
}

impl Vars {
    pub fn get(&self, name: &str) -> Value {
        self.inner.lock().unwrap().values.get(name).cloned().unwrap_or_default()
    }

    pub fn set(&self, name: &str, value: Value) {
        let mut inner = self.inner.lock().unwrap();
        if !name.is_empty() && inner.values.get(name) != Some(&value) {
            inner.values.insert(name.into(), value);
            inner.changed.insert(name.into());
        }
    }

    pub fn remove(&self, name: &str) {
        let mut inner = self.inner.lock().unwrap();
        if inner.values.insert(name.into(), Value::Null).is_some() {
            inner.changed.insert(name.into());
        }
    }

    pub fn all(&self) -> Map<String, Value> {
        self.inner.lock().unwrap().values.clone().into_iter().collect()
    }

    /// Yang berubah sejak dipanggil terakhir, dibatasi pada yang diminta.
    pub fn take_changes(&self, wanted: impl Fn(&str) -> bool) -> Map<String, Value> {
        let mut inner = self.inner.lock().unwrap();
        let changed = std::mem::take(&mut inner.changed);
        changed
            .into_iter()
            .filter(|name| wanted(name))
            .filter_map(|name| Some((name.clone(), inner.values.get(&name)?.clone())))
            .collect()
    }

    pub fn snapshot(&self, used: &BTreeSet<String>) -> Map<String, Value> {
        let inner = self.inner.lock().unwrap();
        used.iter().filter_map(|n| Some((n.clone(), inner.values.get(n)?.clone()))).collect()
    }

    /// Mengganti `{{nama}}` di semua nilai teks.
    pub fn fill(&self, args: &Args) -> Args {
        args.iter()
            .map(|(key, value)| {
                let value = match value {
                    Value::String(text) if text.contains("{{") => self.fill_text(text).into(),
                    other => other.clone(),
                };
                (key.clone(), value)
            })
            .collect()
    }

    fn fill_text(&self, text: &str) -> String {
        let mut out = String::with_capacity(text.len());
        let mut rest = text;
        while let Some((before, name, after)) = next_name(rest) {
            out.push_str(before);
            out.push_str(&plain(&self.get(name)));
            rest = after;
        }
        out.push_str(rest);
        out
    }
}

fn next_name(text: &str) -> Option<(&str, &str, &str)> {
    let (before, rest) = text.split_once("{{")?;
    let (name, after) = rest.split_once("}}")?;
    Some((before, name.trim(), after))
}

/// Mengumpulkan nama variabel yang dipakai di tampilan tombol: `{{nama}}` atau `"var": "nama"`.
pub fn used_in(value: &Value, found: &mut BTreeSet<String>) {
    match value {
        Value::String(text) => {
            let mut rest = text.as_str();
            while let Some((_, name, after)) = next_name(rest) {
                found.insert(name.into());
                rest = after;
            }
        }
        Value::Array(items) => items.iter().for_each(|v| used_in(v, found)),
        Value::Object(map) => {
            for (key, value) in map {
                match value {
                    Value::String(name) if key == "var" => {
                        found.insert(name.clone());
                    }
                    other => used_in(other, found),
                }
            }
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn isi_teks_dengan_variabel() {
        let vars = Vars::default();
        vars.set("cpu", json!(42));
        vars.set("lagu", json!("Sampai Jadi Debu"));
        let args =
            json!({ "a": "CPU {{ cpu }}%, {{lagu}}{{hilang}}", "b": 3, "c": "{{belum tutup" });
        let filled = vars.fill(args.as_object().unwrap());
        assert_eq!(filled["a"], "CPU 42%, Sampai Jadi Debu");
        assert_eq!(filled["b"], 3);
        assert_eq!(filled["c"], "{{belum tutup");
    }

    #[test]
    fn hanya_perubahan_yang_dipakai() {
        let vars = Vars::default();
        let mut used = BTreeSet::new();
        used_in(&json!({ "label": "{{cpu}}%", "states": [{ "var": "bisu" }] }), &mut used);
        assert_eq!(used.iter().collect::<Vec<_>>(), ["bisu", "cpu"]);

        vars.set("cpu", json!(1));
        vars.set("ram", json!(2));
        let shown = |name: &str| used.contains(name);
        assert_eq!(Value::from(vars.take_changes(shown)), json!({ "cpu": 1 }));
        vars.set("cpu", json!(1));
        assert!(vars.take_changes(shown).is_empty());
        assert_eq!(Value::from(vars.snapshot(&used)), json!({ "cpu": 1 }));
    }
}
