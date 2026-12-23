//! Daftar tugas. Bisa ada beberapa daftar, dan satu daftar bisa tampil di beberapa widget.

use crate::{hub::Hub, store::Store, util};
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::{collections::BTreeMap, sync::Mutex};

pub const KIND: &str = "todo";
/// Berapa tugas yang belum selesai.
pub const VAR: &str = "tugas_sisa";
const FILE: &str = "todo.json";
const USUAL: &str = "Tugas";
const LONGEST: usize = 300;
const MOST: usize = 200;

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
pub struct Task {
    id: String,
    text: String,
    #[serde(default)]
    done: bool,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "do", rename_all = "snake_case")]
pub enum Order {
    Add {
        text: String,
    },
    Toggle {
        id: String,
    },
    Remove {
        id: String,
    },
    /// Membuang yang sudah selesai.
    Tidy,
}

pub type Lists = BTreeMap<String, Vec<Task>>;

#[derive(Default)]
pub struct Todo {
    lists: Mutex<Lists>,
}

impl Todo {
    pub fn open(store: &Store) -> Self {
        Self { lists: Mutex::new(store.read(FILE).unwrap_or_default()) }
    }

    pub fn lists(&self) -> Lists {
        self.lists.lock().unwrap().clone()
    }

    /// Mengganti semuanya dengan isi sebuah cadangan.
    pub fn replace(&self, store: &Store, lists: Lists) -> Result<(), String> {
        store.write(FILE, &lists).map_err(|e| e.to_string())?;
        *self.lists.lock().unwrap() = lists;
        Ok(())
    }

    fn act(&self, store: &Store, list: &str, order: Order) -> Result<(), String> {
        let mut lists = self.lists.lock().unwrap();
        let name = if list.trim().is_empty() { USUAL } else { list.trim() };
        let mut tasks = lists.get(name).cloned().unwrap_or_default();
        match order {
            Order::Add { text } => {
                let text: String = text.split_whitespace().collect::<Vec<_>>().join(" ");
                let text: String = text.chars().take(LONGEST).collect();
                if text.is_empty() {
                    return Ok(());
                }
                if tasks.len() >= MOST {
                    return Err(format!("daftar {name} sudah berisi {MOST} tugas"));
                }
                tasks.push(Task { id: util::to_hex(&util::random::<6>()), text, done: false });
            }
            Order::Toggle { id } => {
                tasks.iter_mut().filter(|t| t.id == id).for_each(|t| t.done = !t.done);
            }
            Order::Remove { id } => tasks.retain(|t| t.id != id),
            Order::Tidy => tasks.retain(|t| !t.done),
        }
        let mut next = lists.clone();
        if tasks.is_empty() {
            next.remove(name);
        } else {
            next.insert(name.into(), tasks);
        }
        store.write(FILE, &next).map_err(|e| e.to_string())?;
        *lists = next;
        Ok(())
    }
}

pub fn act(hub: &Hub, list: &str, order: Order) -> Result<(), String> {
    hub.todo.act(&hub.store, list, order)?;
    show(hub);
    Ok(())
}

pub fn show(hub: &Hub) {
    let lists = hub.todo.lists.lock().unwrap();
    let left = lists.values().flatten().filter(|t| !t.done).count();
    hub.vars.set(VAR, left.into());
    hub.feed(KIND, json!({ "lists": *lists }));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tugas_ditambah_dicentang_dan_dirapikan() {
        let store = crate::store::temp_store("tugas");
        let todo = Todo::open(&store);
        let add = |text: &str| todo.act(&store, "", Order::Add { text: text.into() });
        add("  Beli   kopi\n").unwrap();
        add("Balas email").unwrap();
        add("   ").unwrap();
        let id = todo.lists.lock().unwrap()[USUAL][0].id.clone();
        todo.act(&store, USUAL, Order::Toggle { id }).unwrap();
        let saved = Todo::open(&store);
        let tasks = saved.lists.lock().unwrap()[USUAL].clone();
        assert_eq!((tasks[0].text.as_str(), tasks[0].done, tasks.len()), ("Beli kopi", true, 2));
        saved.act(&store, USUAL, Order::Tidy).unwrap();
        saved.act(&store, USUAL, Order::Remove { id: tasks[1].id.clone() }).unwrap();
        assert!(Todo::open(&store).lists.lock().unwrap().is_empty());
        let _ = std::fs::remove_dir_all(store.dir());
    }
}
