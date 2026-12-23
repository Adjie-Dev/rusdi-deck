//! Membuka berkas dan memilih berkas memuat puluhan DLL Windows yang tidak pernah dilepas lagi.
//! Keduanya dikerjakan proses sekali pakai, supaya host yang jalan terus tetap kecil.

use crate::{desktop::stem, picture, util::wide};
use std::{
    os::windows::process::CommandExt,
    process::{Command, Stdio},
};
use windows::{
    Win32::{
        System::{
            Com::{
                CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx,
                IPersistFile, STGM_READ,
            },
            Threading::CREATE_NO_WINDOW,
        },
        UI::{
            Controls::Dialogs::{
                GetOpenFileNameW, GetSaveFileNameW, OFN_ALLOWMULTISELECT, OFN_EXPLORER,
                OFN_FILEMUSTEXIST, OFN_NOCHANGEDIR, OFN_NODEREFERENCELINKS, OFN_OVERWRITEPROMPT,
                OPENFILENAMEW,
            },
            Shell::{
                FOS_FORCEFILESYSTEM, FOS_PICKFOLDERS, FileOpenDialog, IFileOpenDialog, IShellLinkW,
                SEE_MASK_FLAG_NO_UI, SEE_MASK_NOASYNC, SHELLEXECUTEINFOW, SIGDN_FILESYSPATH,
                ShellExecuteExW, ShellLink,
            },
            WindowsAndMessaging::SW_SHOWNORMAL,
        },
    },
    core::{Interface, PCWSTR, PWSTR, w},
};

const OPEN: &str = "--buka";
const PICK: &str = "--pilih-berkas";
const PICK_FOLDER: &str = "--pilih-folder";
const SAVE_AS: &str = "--simpan-sebagai";
const SHRINK: &str = "--kecilkan";
const ICON: &str = "--ambil-ikon";
const PROGRAMS: &str = "--nama-program";

/// Jenis berkas yang ditawarkan jendela pilih berkas.
#[derive(Clone, Copy)]
pub enum Files {
    Any,
    /// Gambar dan huruf, boleh beberapa sekaligus.
    Assets,
    Shared,
}

impl Files {
    const ALL: [(Self, &str, &str); 3] = [
        (Self::Any, "semua", "Semua berkas\0*.*\0"),
        (
            Self::Assets,
            "gambar",
            "Gambar dan huruf\0*.png;*.jpg;*.jpeg;*.gif;*.webp;*.bmp;*.ico;*.tif;*.tiff;*.heic;*.avif;*.ttf;*.otf\0",
        ),
        (Self::Shared, "bagikan", "Profil Rusdi Deck\0*.rusdi\0"),
    ];
}

/// Dipanggil paling awal. `true` kalau proses ini hanya pembantu dan tugasnya sudah selesai.
pub fn ran() -> bool {
    let mut args = std::env::args().skip(1);
    let answer = match args.next().as_deref() {
        Some(OPEN) => {
            let (target, extra) =
                (args.next().unwrap_or_default(), args.next().unwrap_or_default());
            shell_open(&target, &extra).err()
        }
        Some(PICK) => {
            let kind = args.next().unwrap_or_default();
            Files::ALL.iter().find(|f| f.1 == kind).and_then(|(kind, _, filter)| {
                ask_files(filter, matches!(kind, Files::Assets)).map(|all| all.join("\n"))
            })
        }
        Some(PICK_FOLDER) => ask_folder().ok(),
        Some(SAVE_AS) => ask_target(&args.next().unwrap_or_default()),
        Some(SHRINK) => {
            let (from, to) = (args.next().unwrap_or_default(), args.next().unwrap_or_default());
            picture::shrink(&from, &to).err().map(|e| e.message())
        }
        Some(ICON) => {
            let (path, to) = (args.next().unwrap_or_default(), args.next().unwrap_or_default());
            picture::icon_of(&path, &to).err().map(|e| e.message())
        }
        Some(PROGRAMS) => Some(args.map(|path| shortcut(&path)).collect::<Vec<_>>().join("\n")),
        _ => return false,
    };
    if let Some(answer) = answer {
        print!("{answer}");
    }
    true
}

fn call(args: &[&str]) -> Result<String, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let done = Command::new(exe)
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .creation_flags(CREATE_NO_WINDOW.0)
        .output()
        .map_err(|e| e.to_string())?;
    Ok(String::from_utf8_lossy(&done.stdout).into_owned())
}

/// Aplikasi, berkas, folder, atau alamat situs.
pub fn open(target: &str, args: &str) -> Result<(), String> {
    if target.is_empty() {
        return Err("tujuan kosong".into());
    }
    let problem = call(&[OPEN, target, args])?;
    if problem.is_empty() { Ok(()) } else { Err(problem) }
}

/// Jendela pilih berkas bawaan Windows.
pub async fn pick_files(kind: Files) -> Vec<String> {
    let name = Files::ALL[kind as usize].1;
    let picked = ask(vec![PICK.into(), name.into()]).await;
    picked.map(|all| all.lines().map(String::from).collect()).unwrap_or_default()
}

pub async fn pick_folder() -> Option<String> {
    ask(vec![PICK_FOLDER.into()]).await
}

/// Tempat dan nama untuk berkas baru.
pub async fn save_as(name: &str) -> Option<String> {
    ask(vec![SAVE_AS.into(), name.into()]).await
}

async fn ask(args: Vec<String>) -> Option<String> {
    let call = move || call(&args.iter().map(String::as_str).collect::<Vec<_>>());
    let answer = tokio::task::spawn_blocking(call).await.ok()?.ok()?;
    (!answer.is_empty()).then_some(answer)
}

pub fn shrink(from: &str, to: &str) -> Result<(), String> {
    let problem = call(&[SHRINK, from, to])?;
    if problem.is_empty() { Ok(()) } else { Err("gambarnya tidak bisa dibaca Windows".into()) }
}

/// Menyimpan ikon sebuah aplikasi atau berkas sebagai PNG.
pub fn icon_of(path: &str, to: &str) -> Result<(), String> {
    let problem = call(&[ICON, path, to])?;
    if problem.is_empty() { Ok(()) } else { Err(problem) }
}

/// Nama program yang dibuka tiap tujuan, tanpa `.exe`. Kosong untuk situs, folder, dan berkas.
pub fn programs(targets: &[String]) -> Result<Vec<String>, String> {
    let is_link = |path: &&String| path.to_lowercase().ends_with(".lnk");
    let links: Vec<&str> = targets.iter().filter(is_link).map(String::as_str).collect();
    let read = match links.is_empty() {
        true => String::new(),
        false => call(&[&[PROGRAMS], links.as_slice()].concat())?,
    };
    let mut read = read.split('\n');
    let name = |path: &String| match is_link(&path) {
        true => read.next().unwrap_or_default().into(),
        false if path.to_lowercase().ends_with(".exe") => stem(path),
        false => String::new(),
    };
    Ok(targets.iter().map(name).collect())
}

fn shortcut(path: &str) -> String {
    let read = || unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let link: IShellLinkW = CoCreateInstance(&ShellLink, None, CLSCTX_INPROC_SERVER)?;
        link.cast::<IPersistFile>()?.Load(PCWSTR(wide(path).as_ptr()), STGM_READ)?;
        let (mut target, mut args) = ([0u16; 1024], [0u16; 1024]);
        link.GetPath(&mut target, std::ptr::null_mut(), 0)?;
        link.GetArguments(&mut args)?;
        let text = |units: &[u16]| {
            let end = units.iter().position(|u| *u == 0).unwrap_or(units.len());
            String::from_utf16_lossy(&units[..end])
        };
        windows::core::Result::Ok(started(&text(&target), &text(&args)))
    };
    read().unwrap_or_default()
}

/// Hanya menjalankan program lain, jadi namanya tidak menunjukkan apa yang dibuka.
const LAUNCHERS: [&str; 7] =
    ["powershell", "pwsh", "cmd", "wscript", "cscript", "explorer", "rundll32"];

/// Discord dan sejenisnya dibuka lewat `Update.exe --processStart Discord.exe`.
fn started(target: &str, args: &str) -> String {
    let mut words = args.split_whitespace();
    let inner = words.find(|w| *w == "--processStart").and_then(|_| words.next());
    let name = stem(inner.map_or(target, |name| name.trim_matches('"')));
    let shared = LAUNCHERS.iter().any(|l| name.eq_ignore_ascii_case(l));
    if shared { String::new() } else { name }
}

fn shell_open(target: &str, args: &str) -> Result<(), String> {
    let (target, args) = (wide(target), wide(args));
    let mut request = SHELLEXECUTEINFOW {
        cbSize: size_of::<SHELLEXECUTEINFOW>() as u32,
        // Proses ini langsung selesai, jadi peluncurannya tidak boleh ditunda ke belakang.
        fMask: SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI,
        lpVerb: w!("open"),
        lpFile: PCWSTR(target.as_ptr()),
        lpParameters: PCWSTR(args.as_ptr()),
        nShow: SW_SHOWNORMAL.0,
        ..Default::default()
    };
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        ShellExecuteExW(&mut request)
    }
    .map_err(|e| e.message())
}

fn ask_files(filter: &str, many: bool) -> Option<Vec<String>> {
    let mut names = vec![0u16; 32 * 1024];
    let filter = wide(filter);
    let mut request = request(&filter, &mut names);
    request.lpstrTitle = w!("Pilih berkas");
    request.Flags |= OFN_FILEMUSTEXIST | OFN_NODEREFERENCELINKS;
    if many {
        request.Flags |= OFN_ALLOWMULTISELECT;
    }
    unsafe { GetOpenFileNameW(&mut request) }.as_bool().then(|| paths(&names))
}

/// Satu alamat lengkap, atau folder lalu nama tiap berkasnya kalau yang dipilih lebih dari satu.
fn paths(names: &[u16]) -> Vec<String> {
    let mut parts: Vec<_> = names
        .split(|c| *c == 0)
        .take_while(|p| !p.is_empty())
        .map(String::from_utf16_lossy)
        .collect();
    if parts.len() < 2 {
        return parts;
    }
    let folder = std::path::PathBuf::from(parts.remove(0));
    parts.iter().map(|name| folder.join(name).to_string_lossy().into_owned()).collect()
}

fn ask_target(name: &str) -> Option<String> {
    let mut names = vec![0u16; 1024];
    let start: Vec<u16> = name.encode_utf16().filter(|c| *c > 31).take(200).collect();
    names[..start.len()].copy_from_slice(&start);
    let filter = wide("Profil Rusdi Deck\0*.rusdi\0");
    let mut request = request(&filter, &mut names);
    request.lpstrTitle = w!("Simpan sebagai");
    request.lpstrDefExt = w!("rusdi");
    request.Flags |= OFN_OVERWRITEPROMPT;
    unsafe { GetSaveFileNameW(&mut request) }.as_bool().then(|| paths(&names).remove(0))
}

fn request(filter: &[u16], names: &mut [u16]) -> OPENFILENAMEW {
    OPENFILENAMEW {
        lStructSize: size_of::<OPENFILENAMEW>() as u32,
        // Supaya muncul di depan jendela editor, bukan di belakangnya.
        hwndOwner: crate::editor_app::window().unwrap_or_default(),
        lpstrFilter: PCWSTR(filter.as_ptr()),
        lpstrFile: PWSTR(names.as_mut_ptr()),
        nMaxFile: names.len() as u32,
        Flags: OFN_EXPLORER | OFN_NOCHANGEDIR,
        ..Default::default()
    }
}

fn ask_folder() -> windows::core::Result<String> {
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let dialog: IFileOpenDialog =
            CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)?;
        dialog.SetOptions(FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM)?;
        dialog.Show(crate::editor_app::window())?;
        let name = dialog.GetResult()?.GetDisplayName(SIGDN_FILESYSPATH)?;
        let path = name.to_string();
        windows::Win32::System::Com::CoTaskMemFree(Some(name.0.cast()));
        Ok(path?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nama_program_dari_pintasan() {
        assert_eq!(started(r"C:\a\Code.exe", ""), "Code");
        assert_eq!(started(r"C:\Windows\powershell.exe", "-File main.ps1"), "");
        assert_eq!(started(r"C:\a\Update.exe", "--processStart Discord.exe"), "Discord");
        let targets = [r"C:\a\Steam.exe".into(), "https://github.com".into()];
        assert_eq!(programs(&targets), Ok(vec!["Steam".into(), String::new()]));
    }

    #[test]
    #[ignore = "membaca pintasan di Start Menu PC ini"]
    fn pintasan_terbaca() {
        for app in crate::apps::list().iter().filter(|a| a.path.ends_with(".lnk")) {
            println!("{} = {}", app.name, shortcut(&app.path));
        }
    }

    #[test]
    fn pilihan_satu_dan_banyak_berkas() {
        let read = |text: &str| paths(&text.encode_utf16().collect::<Vec<_>>());
        assert_eq!(read("C:\\a\\satu.png\0\0\0"), ["C:\\a\\satu.png"]);
        assert_eq!(read("C:\\a\0satu.png\0dua.png\0\0"), ["C:\\a\\satu.png", "C:\\a\\dua.png"]);
        assert!(read("\0\0").is_empty());
    }
}
