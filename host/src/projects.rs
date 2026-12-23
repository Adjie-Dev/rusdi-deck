//! Folder yang pernah dibuka di VS Code, supaya bisa dipilih tanpa mencari.

use crate::http::decode;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

fn file() -> Option<PathBuf> {
    let folder = PathBuf::from(std::env::var_os("APPDATA")?);
    Some(folder.join(r"Code\User\globalStorage\storage.json"))
}

pub fn list() -> Value {
    let saved = file().and_then(|path| std::fs::read(path).ok());
    let saved = saved.and_then(|raw| serde_json::from_slice(&raw).ok()).unwrap_or_default();
    let here = |path: &String| Path::new(path).is_dir();
    let show = |path: String| {
        let name = Path::new(&path).file_name().map(|n| n.to_string_lossy().into_owned());
        json!({ "name": name.unwrap_or_else(|| path.clone()), "path": path })
    };
    folders(&saved).into_iter().filter(here).map(show).collect()
}

fn folders(saved: &Value) -> Vec<String> {
    let known = saved["profileAssociations"]["workspaces"].as_object();
    let known = known.into_iter().flat_map(|all| all.keys().map(String::as_str));
    let open = saved["backupWorkspaces"]["folders"].as_array();
    let open = open.into_iter().flatten().filter_map(|f| f["folderUri"].as_str());
    let mut all: Vec<String> = open.chain(known).filter_map(path).collect();
    all.sort_by_key(|path| path.to_lowercase());
    all.dedup_by_key(|path| path.to_lowercase());
    all
}

/// `file:///d%3A/kerja/toko` menjadi `D:\kerja\toko`. Folder di komputer lain dilewati.
fn path(uri: &str) -> Option<String> {
    let path = decode(uri.strip_prefix("file:///")?).replace('/', r"\");
    let (drive, rest) = path.split_once(':')?;
    (drive.len() == 1).then(|| format!("{}:{rest}", drive.to_uppercase()))
}

/// Alamat yang membuka folder di VS Code.
pub fn link(path: &str) -> String {
    let path = path.trim().trim_end_matches(['\\', '/']).replace('\\', "/");
    let parts: Vec<_> = path.split('/').map(crate::http::encode).collect();
    format!("vscode://file/{}/", parts.join("/").replacen("%3A", ":", 1))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folder_dari_catatan_vscode() {
        let saved = json!({
            "backupWorkspaces": { "folders": [{ "folderUri": "file:///d%3A/kerja/toko%20baju" }] },
            "profileAssociations": { "workspaces": {
                "file:///d%3A/kerja/toko%20baju": "__default__",
                "file:///c%3A/Users/x/situs": "__default__",
                "vscode-remote://ssh/home/x": "__default__",
            } },
        });
        assert_eq!(folders(&saved), [r"C:\Users\x\situs", r"D:\kerja\toko baju"]);
        assert_eq!(link(r"D:\kerja\toko baju\"), "vscode://file/D:/kerja/toko%20baju/");
        assert!(folders(&json!({})).is_empty());
    }

    #[test]
    #[ignore = "membaca catatan VS Code di PC ini"]
    fn folder_di_pc_ini() {
        println!("{} folder", list().as_array().unwrap().len());
        assert!(list()[0]["path"].is_string());
    }
}
