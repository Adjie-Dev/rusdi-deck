use crate::util::wide;
use windows::{
    Win32::{
        Foundation::{ERROR_FILE_NOT_FOUND, WIN32_ERROR},
        System::Registry::{
            HKEY_CURRENT_USER, REG_SZ, RRF_RT_REG_SZ, RegDeleteKeyValueW, RegGetValueW,
            RegSetKeyValueW,
        },
    },
    core::{PCWSTR, w},
};

const KEY: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const NAME: PCWSTR = w!("Rusdi Deck");

/// Apakah Rusdi Deck ikut jalan saat login Windows.
pub fn enabled() -> bool {
    unsafe { RegGetValueW(HKEY_CURRENT_USER, KEY, NAME, RRF_RT_REG_SZ, None, None, None) }.is_ok()
}

pub fn set(on: bool) -> Result<(), String> {
    let result = if on {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        // --diam: jendela pengaturan tidak ikut muncul saat login.
        let command = wide(&format!("\"{}\" --diam", exe.display()));
        let bytes = size_of_val(command.as_slice()) as u32;
        unsafe {
            let data = Some(command.as_ptr().cast());
            RegSetKeyValueW(HKEY_CURRENT_USER, KEY, NAME, REG_SZ.0, data, bytes)
        }
    } else {
        match unsafe { RegDeleteKeyValueW(HKEY_CURRENT_USER, KEY, NAME) } {
            ERROR_FILE_NOT_FOUND => WIN32_ERROR(0),
            other => other,
        }
    };
    result.ok().map_err(|e| e.message())
}
