//! Memindah, mengecilkan, dan menutup jendela, serta berganti sekumpulan program sekaligus.

use crate::{desktop, helper};
use std::{collections::HashSet, ffi::c_void, thread::sleep, time::Duration};
use windows::Win32::{
    Foundation::{HWND, LPARAM, RECT, WPARAM},
    Graphics::{
        Dwm::{DWMWA_EXTENDED_FRAME_BOUNDS, DwmGetWindowAttribute},
        Gdi::{
            EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITOR_DEFAULTTONEAREST,
            MONITORINFO, MonitorFromWindow,
        },
    },
    System::Threading::{AttachThreadInput, GetCurrentThreadId},
    UI::WindowsAndMessaging::{
        BringWindowToTop, GWL_EXSTYLE, GetForegroundWindow, GetWindowLongPtrW, GetWindowRect,
        GetWindowThreadProcessId, HWND_NOTOPMOST, HWND_TOPMOST, IsIconic, IsZoomed, PostMessageW,
        SW_MAXIMIZE, SW_MINIMIZE, SW_RESTORE, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER,
        SetForegroundWindow, SetWindowPos, ShowWindow, WM_CLOSE, WS_EX_TOPMOST,
    },
};
use windows::core::BOOL;

/// Bagian Windows yang tidak pernah ikut ditutup.
const NEVER_CLOSED: [&str; 4] = ["explorer", "applicationframehost", "systemsettings", "taskmgr"];

fn why(error: windows::core::Error) -> String {
    match error.code().0 as u32 {
        0x8007_0005 => "Windows menolak; program itu mungkin berjalan sebagai administrator".into(),
        _ => error.message(),
    }
}

fn find(app: &str) -> Result<HWND, String> {
    if app.is_empty() {
        let window = unsafe { GetForegroundWindow() };
        return if window.is_invalid() {
            Err("tidak ada jendela yang aktif".into())
        } else {
            Ok(window)
        };
    }
    let all = desktop::windows();
    let found = all.iter().find(|(_, name)| name.eq_ignore_ascii_case(app));
    found.map(|(window, _)| *window).ok_or_else(|| format!("jendela {app} tidak terbuka"))
}

/// `app` kosong berarti jendela yang sedang dipakai.
pub fn act(app: &str, what: &str) -> Result<(), String> {
    let window = find(app)?;
    let show = |how| {
        let _ = unsafe { ShowWindow(window, how) };
        Ok(())
    };
    match what {
        "focus" => focus(window),
        "minimize" => show(SW_MINIMIZE),
        "maximize" => show(SW_MAXIMIZE),
        "restore" => show(SW_RESTORE),
        "close" => close(window),
        "top" => unsafe {
            let on = GetWindowLongPtrW(window, GWL_EXSTYLE) as u32 & WS_EX_TOPMOST.0 != 0;
            let place = if on { HWND_NOTOPMOST } else { HWND_TOPMOST };
            SetWindowPos(window, Some(place), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)
                .map_err(why)
        },
        "left" | "right" | "center" => {
            let area = area_of(unsafe { MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST) })?;
            place(window, part(area, what))
        }
        "next" => next_monitor(window),
        other => Err(format!("pilihan '{other}' tidak dikenal")),
    }
}

fn focus(window: HWND) -> Result<(), String> {
    unsafe {
        if IsIconic(window).as_bool() {
            let _ = ShowWindow(window, SW_RESTORE);
        }
        if SetForegroundWindow(window).as_bool() && GetForegroundWindow() == window {
            return Ok(());
        }
        // Windows hanya mengizinkan program yang sedang dipakai memindah fokus, jadi izinnya dipinjam.
        let front = GetWindowThreadProcessId(GetForegroundWindow(), None);
        let me = GetCurrentThreadId();
        let _ = AttachThreadInput(me, front, true);
        let _ = BringWindowToTop(window);
        let done = SetForegroundWindow(window).as_bool();
        let _ = AttachThreadInput(me, front, false);
        if done { Ok(()) } else { Err("Windows menolak memindah fokus".into()) }
    }
}

/// Sama seperti menekan tombol X, jadi program masih bisa menawarkan untuk menyimpan.
fn close(window: HWND) -> Result<(), String> {
    unsafe { PostMessageW(Some(window), WM_CLOSE, WPARAM(0), LPARAM(0)) }.map_err(why)
}

/// Bidang monitor tanpa taskbar.
fn area_of(monitor: HMONITOR) -> Result<RECT, String> {
    let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    if unsafe { GetMonitorInfoW(monitor, &mut info) }.as_bool() {
        Ok(info.rcWork)
    } else {
        Err("monitornya tidak terbaca".into())
    }
}

fn part(area: RECT, which: &str) -> RECT {
    let (width, height) = (area.right - area.left, area.bottom - area.top);
    match which {
        "left" => RECT { right: area.left + width / 2, ..area },
        "right" => RECT { left: area.left + width / 2, ..area },
        _ => RECT {
            left: area.left + width / 6,
            top: area.top + height / 12,
            right: area.right - width / 6,
            bottom: area.bottom - height / 12,
        },
    }
}

/// Tepi yang tidak kelihatan di sekeliling jendela ikut dihitung, supaya tidak ada celah.
fn place(window: HWND, to: RECT) -> Result<(), String> {
    unsafe {
        if IsZoomed(window).as_bool() || IsIconic(window).as_bool() {
            let _ = ShowWindow(window, SW_RESTORE);
        }
        let (mut outer, mut seen) = (RECT::default(), RECT::default());
        GetWindowRect(window, &mut outer).map_err(why)?;
        let size = size_of::<RECT>() as u32;
        let space = (&raw mut seen).cast::<c_void>();
        if DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, space, size).is_err() {
            seen = outer;
        }
        let left = to.left - (seen.left - outer.left);
        let top = to.top - (seen.top - outer.top);
        let right = to.right + (outer.right - seen.right);
        let bottom = to.bottom + (outer.bottom - seen.bottom);
        SetWindowPos(
            window,
            None,
            left,
            top,
            right - left,
            bottom - top,
            SWP_NOZORDER | SWP_NOACTIVATE,
        )
        .map_err(why)
    }
}

pub fn monitors() -> Vec<HMONITOR> {
    unsafe extern "system" fn each(monitor: HMONITOR, _: HDC, _: *mut RECT, all: LPARAM) -> BOOL {
        unsafe { &mut *(all.0 as *mut Vec<HMONITOR>) }.push(monitor);
        true.into()
    }
    let mut all: Vec<HMONITOR> = Vec::new();
    let _ = unsafe { EnumDisplayMonitors(None, None, Some(each), LPARAM(&raw mut all as isize)) };
    all
}

fn next_monitor(window: HWND) -> Result<(), String> {
    let all = monitors();
    let here = unsafe { MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST) };
    let at = all.iter().position(|m| *m == here).unwrap_or_default();
    let there = all[(at + 1) % all.len().max(1)];
    if there == here {
        return Err("hanya ada satu monitor".into());
    }
    let (from, to) = (area_of(here)?, area_of(there)?);
    let mut now = RECT::default();
    let full = unsafe { IsZoomed(window) }.as_bool();
    if full {
        let _ = unsafe { ShowWindow(window, SW_RESTORE) };
    }
    unsafe { GetWindowRect(window, &mut now) }.map_err(why)?;
    let moved = moved(now, from, to);
    let (width, height) = (moved.right - moved.left, moved.bottom - moved.top);
    let how = SWP_NOZORDER | SWP_NOACTIVATE;
    unsafe { SetWindowPos(window, None, moved.left, moved.top, width, height, how) }
        .map_err(why)?;
    if full {
        let _ = unsafe { ShowWindow(window, SW_MAXIMIZE) };
    }
    Ok(())
}

/// Letak dan ukuran yang sebanding di monitor lain.
fn moved(now: RECT, from: RECT, to: RECT) -> RECT {
    let along = |v: i32, a: i32, b: i32, c: i32, d: i32| {
        c + ((i64::from(v - a) * i64::from(d - c)) / i64::from((b - a).max(1))) as i32
    };
    RECT {
        left: along(now.left, from.left, from.right, to.left, to.right),
        right: along(now.right, from.left, from.right, to.left, to.right),
        top: along(now.top, from.top, from.bottom, to.top, to.bottom),
        bottom: along(now.bottom, from.top, from.bottom, to.top, to.bottom),
    }
}

/// Membuka sekumpulan program dan menutup yang lain dengan baik-baik.
///
/// `close` berisi nama program yang ditutup. Kalau `others` benar, semua yang tidak dibuka di sini
/// dan tidak ada di `keep` ikut ditutup.
pub fn gather(
    open: &[String],
    close_these: &[String],
    others: bool,
    keep: &[String],
) -> Result<(), String> {
    let wanted = helper::programs(open)?;
    let windows = desktop::windows();
    let names: Vec<&str> = windows.iter().map(|(_, name)| name.as_str()).collect();
    for i in leaving(&names, &wanted, close_these, others, keep) {
        // Satu jendela yang menolak tidak menghentikan yang lain.
        if let Err(e) = close(windows[i].0) {
            crate::log!("{} tidak bisa ditutup: {e}", windows[i].1);
        }
    }
    let here: HashSet<String> = names.iter().map(|n| n.to_lowercase()).collect();
    let mut problems = Vec::new();
    for (target, program) in open.iter().zip(&wanted) {
        if !program.is_empty() && here.contains(&program.to_lowercase()) {
            continue;
        }
        if let Err(e) = helper::open(target, "") {
            problems.push(e);
        }
        sleep(Duration::from_millis(150));
    }
    if problems.is_empty() { Ok(()) } else { Err(problems.join("; ")) }
}

/// Urutan jendela yang harus ditutup.
fn leaving(
    names: &[&str],
    wanted: &[String],
    close_these: &[String],
    others: bool,
    keep: &[String],
) -> Vec<usize> {
    let has = |list: &[String], name: &str| list.iter().any(|x| x.eq_ignore_ascii_case(name));
    let safe = |name: &str| {
        let own = desktop::OWN.iter().chain(&NEVER_CLOSED).any(|x| x.eq_ignore_ascii_case(name));
        own || has(wanted, name) || has(keep, name)
    };
    let goes = |name: &str| !safe(name) && (others || has(close_these, name));
    names.iter().enumerate().filter(|(_, name)| goes(name)).map(|(i, _)| i).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list(names: &[&str]) -> Vec<String> {
        names.iter().map(|n| n.to_string()).collect()
    }

    #[test]
    fn yang_ditutup_hanya_yang_diminta() {
        let open =
            ["Code", "chrome", "Discord", "explorer", "rusdi-editor", "ACValhalla", "chrome"];
        let (wanted, keep) = (list(&["code"]), list(&["discord"]));
        assert_eq!(leaving(&open, &wanted, &[], false, &[]), Vec::<usize>::new());
        assert_eq!(leaving(&open, &wanted, &list(&["Chrome", "Code"]), false, &[]), [1, 6]);
        assert_eq!(leaving(&open, &wanted, &[], true, &keep), [1, 5, 6]);
    }

    #[test]
    fn letak_di_monitor_lain_sebanding() {
        let rect = |left, top, right, bottom| RECT { left, top, right, bottom };
        let (small, large) = (rect(0, 0, 1920, 1040), rect(1920, 0, 4480, 1400));
        assert_eq!(moved(rect(0, 0, 960, 520), small, large), rect(1920, 0, 3200, 700));
        assert_eq!(part(small, "left"), rect(0, 0, 960, 1040));
        assert_eq!(part(large, "right"), rect(3200, 0, 4480, 1400));
        assert!(!monitors().is_empty());
        assert!(act("program yang tidak ada", "close").unwrap_err().contains("tidak terbuka"));
    }

    #[test]
    #[ignore = "menampilkan jendela kecil sekejap di layar"]
    fn jendela_sungguhan_dipindah_dan_ditutup() {
        use windows::Win32::UI::WindowsAndMessaging::{
            CreateWindowExW, SW_SHOWNOACTIVATE, WS_EX_NOACTIVATE, WS_OVERLAPPEDWINDOW,
        };
        use windows::core::w;
        let seen = |window: HWND| {
            let mut at = RECT::default();
            let (space, size) = ((&raw mut at).cast::<c_void>(), size_of::<RECT>() as u32);
            unsafe { DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, space, size) }
                .unwrap();
            at
        };
        let window = unsafe {
            let (title, class) = (w!("Uji letak"), w!("STATIC"));
            CreateWindowExW(
                WS_EX_NOACTIVATE,
                class,
                title,
                WS_OVERLAPPEDWINDOW,
                200,
                200,
                500,
                300,
                None,
                None,
                None,
                None,
            )
        }
        .unwrap();
        let _ = unsafe { ShowWindow(window, SW_SHOWNOACTIVATE) };
        let monitor = || unsafe { MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST) };
        let area = area_of(monitor()).unwrap();
        for side in ["left", "right", "center"] {
            place(window, part(area, side)).unwrap();
            assert_eq!(seen(window), part(area, side), "{side}");
        }
        let first = monitor();
        if monitors().len() > 1 {
            next_monitor(window).unwrap();
            assert_ne!(monitor(), first);
        }
        assert!(desktop::windows().iter().any(|(w, _)| *w == window));
        close(window).unwrap();
        println!("{} monitor, bidang {area:?}", monitors().len());
    }
}
