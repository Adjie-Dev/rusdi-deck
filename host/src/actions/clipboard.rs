use std::{thread::sleep, time::Duration};
use windows::Win32::{
    Foundation::{GlobalFree, HANDLE},
    System::{
        DataExchange::{CloseClipboard, EmptyClipboard, OpenClipboard, SetClipboardData},
        Memory::{GMEM_MOVEABLE, GlobalAlloc, GlobalLock, GlobalUnlock},
        Ole::CF_UNICODETEXT,
    },
};

struct Open;

impl Open {
    /// Program lain bisa sedang memegangnya sebentar.
    fn new() -> Result<Self, String> {
        for _ in 0..20 {
            if unsafe { OpenClipboard(None) }.is_ok() {
                return Ok(Self);
            }
            sleep(Duration::from_millis(15));
        }
        Err("clipboard sedang dipakai program lain".into())
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        let _ = unsafe { CloseClipboard() };
    }
}

pub fn write(text: &str) -> Result<(), String> {
    let units: Vec<u16> =
        text.replace("\r\n", "\n").replace('\n', "\r\n").encode_utf16().chain([0]).collect();
    let _open = Open::new()?;
    unsafe {
        let memory = GlobalAlloc(GMEM_MOVEABLE, units.len() * 2).map_err(|e| e.message())?;
        let space = GlobalLock(memory).cast::<u16>();
        if space.is_null() {
            let _ = GlobalFree(Some(memory));
            return Err("memori Windows penuh".into());
        }
        space.copy_from_nonoverlapping(units.as_ptr(), units.len());
        let _ = GlobalUnlock(memory);
        let done = EmptyClipboard()
            .and_then(|()| SetClipboardData(u32::from(CF_UNICODETEXT.0), Some(HANDLE(memory.0))));
        // Setelah berhasil, memorinya milik Windows.
        done.map(drop).map_err(|e| {
            let _ = GlobalFree(Some(memory));
            e.message()
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::{
        Win32::{
            Foundation::HGLOBAL,
            System::{
                DataExchange::GetClipboardData,
                Memory::GlobalSize,
                StationsAndDesktops::{CreateWindowStationW, SetProcessWindowStation},
            },
        },
        core::PCWSTR,
    };

    fn read() -> String {
        let _open = Open::new().unwrap();
        unsafe {
            let data = GetClipboardData(u32::from(CF_UNICODETEXT.0)).unwrap();
            let memory = HGLOBAL(data.0);
            let space = GlobalLock(memory).cast::<u16>();
            let units = std::slice::from_raw_parts(space, GlobalSize(memory) / 2);
            let end = units.iter().position(|u| *u == 0).unwrap();
            let text = String::from_utf16_lossy(&units[..end]);
            let _ = GlobalUnlock(memory);
            text
        }
    }

    /// Memakai clipboard terpisah, jadi isi clipboard yang sedang dipakai tidak tersentuh.
    #[test]
    #[ignore = "memindah proses ini ke window station lain, jadi dijalankan sendirian"]
    fn tulisan_masuk_clipboard() {
        const ALL_ACCESS: u32 = 0x37f;
        unsafe {
            let own = CreateWindowStationW(PCWSTR::null(), 0, ALL_ACCESS, None).unwrap();
            SetProcessWindowStation(own).unwrap();
        }
        write("Alamat:\nJl. Melati 7 ☕").unwrap();
        assert_eq!(read(), "Alamat:\r\nJl. Melati 7 ☕");
        write("kedua").unwrap();
        assert_eq!(read(), "kedua");
    }
}
