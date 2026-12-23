use crate::hub::Hub;
use std::{
    process::{Child, Command},
    sync::Mutex,
};
use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, WPARAM},
        UI::WindowsAndMessaging::{
            FindWindowW, IsIconic, PostMessageW, SW_RESTORE, SetForegroundWindow, ShowWindow,
            WM_CLOSE,
        },
    },
    core::w,
};

static RUNNING: Mutex<Option<Child>> = Mutex::new(None);

/// Editor adalah program terpisah, jadi RAM-nya hanya terpakai selama jendelanya terbuka.
pub fn open(hub: &Hub) -> Result<(), String> {
    let mut running = RUNNING.lock().unwrap();
    if running.as_mut().is_some_and(|child| matches!(child.try_wait(), Ok(None))) {
        if let Some(window) = window() {
            unsafe {
                if IsIconic(window).as_bool() {
                    let _ = ShowWindow(window, SW_RESTORE);
                }
                let _ = SetForegroundWindow(window);
            }
        }
        return Ok(());
    }
    let dir = std::env::current_exe()
        .ok()
        .and_then(|exe| Some(exe.parent()?.join("editor")))
        .ok_or("folder program tidak ditemukan")?;
    let child = Command::new(dir.join("rusdi-editor.exe"))
        .current_dir(&dir)
        .env("RUSDI_KEY", &hub.editor_key)
        .spawn()
        .map_err(|e| e.to_string())?;
    *running = Some(child);
    Ok(())
}

pub fn close() {
    if let Some(window) = window() {
        let _ = unsafe { PostMessageW(Some(window), WM_CLOSE, WPARAM(0), LPARAM(0)) };
    }
}

pub fn window() -> Option<HWND> {
    unsafe { FindWindowW(w!("RusdiEditor"), None) }.ok()
}
