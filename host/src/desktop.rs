//! Jendela dan program yang sedang terbuka di PC.

use serde_json::{Value, json};
use std::{collections::BTreeMap, path::Path};
use windows::{
    Win32::{
        Foundation::{CloseHandle, HWND, LPARAM},
        System::{
            Diagnostics::ToolHelp::{
                CreateToolhelp32Snapshot, PROCESSENTRY32W, Process32FirstW, Process32NextW,
                TH32CS_SNAPPROCESS,
            },
            Threading::{
                OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION,
                QueryFullProcessImageNameW,
            },
        },
        UI::WindowsAndMessaging::{
            EnumChildWindows, EnumWindows, GW_OWNER, GWL_EXSTYLE, GetForegroundWindow, GetWindow,
            GetWindowLongPtrW, GetWindowTextW, GetWindowThreadProcessId, IsWindowVisible,
            WS_EX_TOOLWINDOW,
        },
    },
    core::{BOOL, PWSTR},
};

/// Pembungkus jendela aplikasi Store.
const FRAME: &str = "ApplicationFrameHost";

/// Alamat lengkap program, atau kosong kalau tidak boleh dibaca.
pub fn exe_of(process: u32) -> String {
    let mut buffer = [0u16; 1024];
    let mut length = buffer.len() as u32;
    unsafe {
        let Ok(handle) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, process) else {
            return String::new();
        };
        let text = PWSTR(buffer.as_mut_ptr());
        let read = QueryFullProcessImageNameW(handle, PROCESS_NAME_WIN32, text, &mut length);
        let _ = CloseHandle(handle);
        if read.is_err() {
            return String::new();
        }
    }
    String::from_utf16_lossy(&buffer[..length as usize])
}

/// Nama program tanpa folder dan `.exe`, misalnya `Discord`.
pub fn stem(path: &str) -> String {
    Path::new(path).file_stem().unwrap_or_default().to_string_lossy().into_owned()
}

fn owner(window: HWND) -> u32 {
    let mut process = 0;
    unsafe { GetWindowThreadProcessId(window, Some(&mut process)) };
    process
}

/// Program pemilik jendela. Aplikasi Store dibungkus jendela milik Windows, jadi yang dicari
/// adalah pemilik isinya.
fn program(window: HWND) -> String {
    let outer = owner(window);
    let name = stem(&exe_of(outer));
    if name != FRAME {
        return name;
    }
    unsafe extern "system" fn look(child: HWND, found: LPARAM) -> BOOL {
        let found = unsafe { &mut *(found.0 as *mut (u32, u32)) };
        let process = owner(child);
        if process != found.0 {
            found.1 = process;
        }
        BOOL::from(found.1 == 0)
    }
    let mut found = (outer, 0u32);
    unsafe {
        let _ = EnumChildWindows(Some(window), Some(look), LPARAM(&raw mut found as isize));
    }
    // Aplikasi Store yang diperkecil tidak punya isi, jadi pembungkusnya tidak dianggap program.
    if found.1 == 0 { String::new() } else { stem(&exe_of(found.1)) }
}

/// Program yang jendelanya sedang dipakai.
pub fn active() -> Option<String> {
    let window = unsafe { GetForegroundWindow() };
    let name = (!window.is_invalid()).then(|| program(window))?;
    (!name.is_empty()).then_some(name)
}

/// Nama semua program yang jalan, huruf kecil.
pub fn running() -> Vec<String> {
    let mut found = Vec::new();
    unsafe {
        let Ok(list) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return found };
        let mut entry =
            PROCESSENTRY32W { dwSize: size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut more = Process32FirstW(list, &mut entry).is_ok();
        while more {
            let end = entry.szExeFile.iter().position(|c| *c == 0).unwrap_or_default();
            found.push(stem(&String::from_utf16_lossy(&entry.szExeFile[..end])).to_lowercase());
            more = Process32NextW(list, &mut entry).is_ok();
        }
        let _ = CloseHandle(list);
    }
    found
}

/// Jendela yang terlihat, dari yang paling depan, beserta judulnya.
fn titled() -> Vec<(HWND, String)> {
    unsafe extern "system" fn each(window: HWND, found: LPARAM) -> BOOL {
        let found = unsafe { &mut *(found.0 as *mut Vec<(HWND, String)>) };
        let mut title = [0u16; 200];
        let length = unsafe { GetWindowTextW(window, &mut title) };
        if length > 0 && unsafe { IsWindowVisible(window) }.as_bool() {
            found.push((window, String::from_utf16_lossy(&title[..length as usize])));
        }
        true.into()
    }
    let mut found = Vec::new();
    let _ = unsafe { EnumWindows(Some(each), LPARAM(&raw mut found as isize)) };
    found
}

/// Jendela utama tiap program, seperti yang tampil di taskbar, beserta nama programnya.
pub fn windows() -> Vec<(HWND, String)> {
    let main = |window: HWND| unsafe {
        let style = GetWindowLongPtrW(window, GWL_EXSTYLE) as u32;
        let owned = GetWindow(window, GW_OWNER).is_ok_and(|owner| !owner.is_invalid());
        !owned && style & WS_EX_TOOLWINDOW.0 == 0
    };
    let all = titled().into_iter().filter(|(window, _)| main(*window));
    all.map(|(window, _)| (window, program(window))).filter(|(_, name)| !name.is_empty()).collect()
}

/// Program yang punya jendela, beserta judulnya, untuk dipilih di editor.
pub fn open_apps() -> Value {
    let mut found = BTreeMap::<String, String>::new();
    for (window, title) in titled() {
        let name = program(window);
        if !name.is_empty() && !OWN.contains(&name.as_str()) {
            found.entry(name).or_insert(title);
        }
    }
    found.into_iter().map(|(name, title)| json!({ "name": name, "title": title })).collect()
}

/// Jendela Rusdi Deck sendiri dan bagian Windows yang muncul sekejap saat berpindah jendela.
pub const OWN: [&str; 6] = [
    "rusdi-editor",
    "rusdi-deck",
    "ShellExperienceHost",
    "StartMenuExperienceHost",
    "SearchHost",
    "TextInputHost",
];

#[cfg(test)]
mod tests {
    #[test]
    fn program_ini_ada_di_daftar() {
        let own = std::env::current_exe().unwrap();
        let own = super::stem(own.to_str().unwrap());
        assert_eq!(super::stem(&super::exe_of(std::process::id())), own);
        assert!(super::running().contains(&own.to_lowercase()));
        assert!(super::open_apps().is_array());
        assert!(super::windows().iter().all(|(_, name)| !name.is_empty()));
    }

    #[test]
    #[ignore = "menampilkan jendela yang sedang terbuka di PC ini"]
    fn lihat_jendela() {
        println!("dipakai: {:?}", super::active());
        println!("{:#}", super::open_apps());
        println!("{:?}", super::windows().iter().map(|w| &w.1).collect::<Vec<_>>());
    }
}
