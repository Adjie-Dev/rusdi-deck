//! Nama produk dan ikon sebuah berkas .exe.

use crate::util::{base64, wide};
use std::ffi::c_void;
use windows::{
    Win32::{
        Graphics::Gdi::{
            BI_RGB, BITMAPINFO, BITMAPINFOHEADER, DIB_RGB_COLORS, DeleteObject, GetDC, GetDIBits,
            ReleaseDC,
        },
        Storage::FileSystem::{GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW},
        UI::WindowsAndMessaging::{
            DestroyIcon, GetIconInfo, HICON, ICONINFO, PrivateExtractIconsW,
        },
    },
    core::{PCWSTR, w},
};

/// Sisi ikon yang dikirim. Aplikasi menerima titik BGRA mentah tanpa kepala berkas.
pub const SIDE: i32 = 48;

/// Nama seperti di Task Manager, misalnya "Google Chrome" untuk chrome.exe.
pub fn product_name(path: &str) -> Option<String> {
    let path = wide(path);
    unsafe {
        let size = GetFileVersionInfoSizeW(PCWSTR(path.as_ptr()), None);
        if size == 0 {
            return None;
        }
        let mut data = vec![0u8; size as usize];
        let block = data.as_mut_ptr().cast::<c_void>();
        GetFileVersionInfoW(PCWSTR(path.as_ptr()), None, size, block).ok()?;
        let (mut found, mut length) = (std::ptr::null_mut(), 0);
        let codes = w!("\\VarFileInfo\\Translation");
        let translated = VerQueryValueW(block, codes, &mut found, &mut length).as_bool();
        if !translated || length < 4 {
            return None;
        }
        let [language, page] = found.cast::<[u16; 2]>().read_unaligned();
        let key = wide(&format!("\\StringFileInfo\\{language:04x}{page:04x}\\FileDescription"));
        if !VerQueryValueW(block, PCWSTR(key.as_ptr()), &mut found, &mut length).as_bool() {
            return None;
        }
        let name = PCWSTR(found.cast()).to_string().ok()?;
        Some(name.trim().to_string()).filter(|name| !name.is_empty())
    }
}

pub fn pixels(path: &str) -> Option<String> {
    let mut name = [0u16; 260];
    let long = wide(path);
    name.get_mut(..long.len())?.copy_from_slice(&long);
    let mut icon = [HICON::default()];
    unsafe {
        let found = PrivateExtractIconsW(&name, 0, SIDE, SIDE, Some(&mut icon), None, 0);
        if found == 0 || found == u32::MAX || icon[0].is_invalid() {
            return None;
        }
        let read = bitmap(icon[0]);
        let _ = DestroyIcon(icon[0]);
        read.map(|pixels| base64(&pixels))
    }
}

unsafe fn bitmap(icon: HICON) -> Option<Vec<u8>> {
    unsafe {
        let mut info = ICONINFO::default();
        GetIconInfo(icon, &mut info).ok()?;
        let mut pixels = vec![0u8; (SIDE * SIDE * 4) as usize];
        let mut format = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: SIDE,
                // Negatif berarti baris pertama ada di atas.
                biHeight: -SIDE,
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let screen = GetDC(None);
        let data = Some(pixels.as_mut_ptr().cast());
        let rows =
            GetDIBits(screen, info.hbmColor, 0, SIDE as u32, data, &mut format, DIB_RGB_COLORS);
        ReleaseDC(None, screen);
        let _ = DeleteObject(info.hbmColor.into());
        let _ = DeleteObject(info.hbmMask.into());
        if rows != SIDE {
            return None;
        }
        // Ikon lama tidak punya kanal transparan sama sekali.
        if pixels.chunks_exact(4).all(|p| p[3] == 0) {
            pixels.chunks_exact_mut(4).for_each(|p| p[3] = 255);
        }
        // Flutter meminta warna yang sudah dikalikan transparansinya.
        for p in pixels.chunks_exact_mut(4) {
            let alpha = u16::from(p[3]);
            p[..3].iter_mut().for_each(|c| *c = (u16::from(*c) * alpha / 255) as u8);
        }
        Some(pixels)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nama_dan_ikon_explorer() {
        let path = r"C:\Windows\explorer.exe";
        assert_eq!(product_name(path).as_deref(), Some("Windows Explorer"));
        let icon = pixels(path).unwrap();
        assert_eq!(icon.len(), (SIDE * SIDE * 4) as usize / 3 * 4);
        assert_eq!(product_name(r"C:\tidak\ada.exe"), None);
        assert_eq!(pixels(r"C:\tidak\ada.exe"), None);
    }
}
