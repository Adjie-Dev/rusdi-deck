use crate::{audio, editor_app, helper, hub::Hub, server::share, util::wide};
use std::{
    sync::{
        Arc, Mutex, OnceLock,
        atomic::{AtomicIsize, AtomicU32, AtomicUsize, Ordering},
    },
    time::Instant,
};
use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, POINT, WPARAM},
        System::{
            Com::{COINIT_APARTMENTTHREADED, CoInitializeEx},
            LibraryLoader::GetModuleHandleW,
            Threading::GetCurrentThreadId,
        },
        UI::{
            Shell::{
                NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE, NIM_MODIFY, NOTIFYICONDATAW,
                Shell_NotifyIconW,
            },
            WindowsAndMessaging::*,
        },
    },
    core::{BOOL, PCWSTR, w},
};

const TRAY: u32 = WM_APP + 1;
const REFRESH: u32 = WM_APP + 2;

const OPEN_EDITOR: usize = 1;
const ADD_PHONE: usize = 2;
const QUIT: usize = 3;
const OPEN_SOUNDS: usize = 4;
const SHARE_APP: usize = 5;
const DEFAULT_SPEAKER: usize = 100;

static WINDOW: AtomicIsize = AtomicIsize::new(0);
static CONNECTED: AtomicUsize = AtomicUsize::new(0);
static EXPLORER_RESTARTED: AtomicUsize = AtomicUsize::new(0);
static HUB: OnceLock<Arc<Hub>> = OnceLock::new();
/// Urutan speaker saat menu terakhir dibuka.
static SPEAKERS: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// Berjalan di thread utama sampai pengguna memilih Keluar.
pub fn run(hub: Arc<Hub>, show_editor: bool) -> windows::core::Result<()> {
    let _ = HUB.set(hub);
    unsafe {
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
        let module = GetModuleHandleW(None)?;
        let class = w!("RusdiDeck");
        RegisterClassW(&WNDCLASSW {
            lpfnWndProc: Some(on_message),
            hInstance: module.into(),
            lpszClassName: class,
            ..Default::default()
        });
        EXPLORER_RESTARTED
            .store(RegisterWindowMessageW(w!("TaskbarCreated")) as usize, Ordering::Relaxed);
        let window = CreateWindowExW(
            Default::default(),
            class,
            w!("Rusdi Deck"),
            Default::default(),
            0,
            0,
            0,
            0,
            None,
            None,
            Some(module.into()),
            None,
        )?;
        WINDOW.store(window.0 as isize, Ordering::Release);
        update(window, NIM_ADD);
        if show_editor {
            open_editor();
        }

        let mut message = MSG::default();
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            DispatchMessageW(&message);
        }
        update(window, NIM_DELETE);
    }
    Ok(())
}

pub fn set_connected(count: usize) {
    CONNECTED.store(count, Ordering::Relaxed);
    let window = WINDOW.load(Ordering::Acquire);
    if window != 0 {
        let _ = unsafe { PostMessageW(Some(HWND(window as _)), REFRESH, WPARAM(0), LPARAM(0)) };
    }
}

/// Dialog bawaan Windows. Pilihan awalnya Tidak, supaya Enter yang tak sengaja tidak memberi izin.
/// Kalau penunggunya berhenti menunggu, dialognya ikut tertutup.
pub async fn ask_pairing(name: String, code: String) -> bool {
    let (answer, wait) = tokio::sync::oneshot::channel();
    let owner = Arc::new(AtomicU32::new(0));
    let _dialog = OpenDialog(owner.clone());
    std::thread::spawn(move || {
        owner.store(unsafe { GetCurrentThreadId() }, Ordering::Release);
        let text = wide(&format!(
            "{name} mau mengendalikan PC ini.\n\nKode: {} {}\n\nIzinkan kalau kode di HP sama.",
            &code[..3],
            &code[3..]
        ));
        let choice = unsafe {
            MessageBoxW(
                None,
                PCWSTR(text.as_ptr()),
                w!("Rusdi Deck: izinkan HP ini?"),
                MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2 | MB_TOPMOST | MB_SETFOREGROUND,
            )
        };
        // Nomor thread dipakai ulang oleh Windows, jadi harus dilupakan begitu dialognya selesai.
        owner.store(0, Ordering::Release);
        let _ = answer.send(choice == IDYES);
    });
    wait.await.unwrap_or(false)
}

/// Thread yang sedang menampilkan dialog. Nol berarti belum mulai.
struct OpenDialog(Arc<AtomicU32>);

impl Drop for OpenDialog {
    fn drop(&mut self) {
        unsafe extern "system" fn refuse(window: HWND, _: LPARAM) -> BOOL {
            let _ = unsafe {
                PostMessageW(Some(window), WM_COMMAND, WPARAM(IDNO.0 as usize), LPARAM(0))
            };
            true.into()
        }
        let thread = self.0.load(Ordering::Acquire);
        if thread != 0 {
            let _ = unsafe { EnumThreadWindows(thread, Some(refuse), LPARAM(0)) };
        }
    }
}

pub fn fatal(text: &str) {
    let text = wide(text);
    unsafe { MessageBoxW(None, PCWSTR(text.as_ptr()), w!("Rusdi Deck"), MB_OK | MB_ICONERROR) };
}

fn status() -> String {
    match CONNECTED.load(Ordering::Relaxed) {
        0 => "Rusdi Deck: belum ada HP tersambung".into(),
        n => format!("Rusdi Deck: {n} HP tersambung"),
    }
}

unsafe fn update(window: HWND, action: windows::Win32::UI::Shell::NOTIFY_ICON_MESSAGE) {
    unsafe {
        let mut data = NOTIFYICONDATAW {
            cbSize: size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: window,
            uID: 1,
            uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
            uCallbackMessage: TRAY,
            hIcon: GetModuleHandleW(None)
                .and_then(|m| LoadIconW(Some(m.into()), PCWSTR(1 as _)))
                .or_else(|_| LoadIconW(None, IDI_APPLICATION))
                .unwrap_or_default(),
            ..Default::default()
        };
        for (slot, unit) in data.szTip.iter_mut().zip(wide(&status())) {
            *slot = unit;
        }
        let _ = Shell_NotifyIconW(action, &data);
    }
}

unsafe fn show_menu(window: HWND) {
    unsafe {
        let Ok(menu) = CreatePopupMenu() else { return };
        let title = wide(&status());
        let _ = AppendMenuW(menu, MF_STRING | MF_GRAYED, 0, PCWSTR(title.as_ptr()));
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, None);
        let _ = AppendMenuW(menu, MF_STRING, OPEN_EDITOR, w!("Atur tombol"));
        let _ = AppendMenuW(menu, MF_STRING, OPEN_SOUNDS, w!("Buka folder Soundboard"));
        if let Some(speakers) = speaker_menu() {
            let _ = AppendMenuW(menu, MF_POPUP, speakers.0 as usize, w!("Speaker soundboard"));
        }
        let _ = AppendMenuW(menu, MF_STRING, SHARE_APP, w!("Pasang aplikasi di HP"));
        let _ = AppendMenuW(menu, MF_STRING, ADD_PHONE, w!("Tambah HP (2 menit)"));
        let _ = AppendMenuW(menu, MF_SEPARATOR, 0, None);
        let _ = AppendMenuW(menu, MF_STRING, QUIT, w!("Keluar"));
        let _ = SetMenuDefaultItem(menu, OPEN_EDITOR as u32, 0);
        let mut at = POINT::default();
        let _ = GetCursorPos(&mut at);
        // Tanpa ini menu tidak tertutup saat pengguna mengklik tempat lain.
        let _ = SetForegroundWindow(window);
        let _ = TrackPopupMenu(menu, TPM_RIGHTBUTTON, at.x, at.y, None, window, None);
        let _ = DestroyMenu(menu);
    }
}

unsafe fn speaker_menu() -> Option<HMENU> {
    let hub = HUB.get()?;
    let chosen = hub.speaker();
    let found = audio::speakers().inspect_err(|e| crate::log!("daftar speaker gagal: {e}")).ok()?;
    unsafe {
        let menu = CreatePopupMenu().ok()?;
        let mark = |on: bool| if on { MF_STRING | MF_CHECKED } else { MF_STRING };
        let label = w!("Ikuti Windows");
        let _ = AppendMenuW(menu, mark(chosen.is_none()), DEFAULT_SPEAKER, label);
        for (i, speaker) in found.iter().enumerate() {
            let name = wide(&speaker.name);
            let on = chosen.as_ref() == Some(&speaker.id);
            let _ = AppendMenuW(menu, mark(on), DEFAULT_SPEAKER + 1 + i, PCWSTR(name.as_ptr()));
        }
        *SPEAKERS.lock().unwrap() = found.into_iter().map(|s| s.id).collect();
        Some(menu)
    }
}

fn share_app() {
    let Some(hub) = HUB.get() else { return };
    let text = share::open(hub).map_or_else(
        |e| e,
        |address| {
            format!(
                "Buka alamat ini di browser HP:\n\n{address}\n\n\
                 Berlaku 10 menit, hanya untuk HP di WiFi yang sama."
            )
        },
    );
    std::thread::spawn(move || {
        let text = wide(&text);
        let style = MB_OK | MB_ICONINFORMATION | MB_TOPMOST | MB_SETFOREGROUND;
        unsafe { MessageBoxW(None, PCWSTR(text.as_ptr()), w!("Pasang Rusdi Deck di HP"), style) };
    });
}

fn open_editor() {
    if let Some(hub) = HUB.get()
        && let Err(e) = editor_app::open(hub)
    {
        crate::log!("editor gagal dibuka: {e}");
        std::thread::spawn(move || fatal(&format!("Editor tidak bisa dibuka.\n\n{e}")));
    }
}

/// Rusdi Deck dijalankan lagi padahal sudah jalan: tampilkan editornya saja.
pub fn show_running() {
    unsafe {
        let _ = AllowSetForegroundWindow(ASFW_ANY);
        if let Ok(window) = FindWindowW(w!("RusdiDeck"), None) {
            let _ = PostMessageW(Some(window), WM_COMMAND, WPARAM(OPEN_EDITOR), LPARAM(0));
        }
    }
}

extern "system" fn on_message(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    unsafe {
        match message {
            TRAY => match l.0 as u32 {
                WM_RBUTTONUP => show_menu(window),
                WM_LBUTTONUP => open_editor(),
                _ => {}
            },
            REFRESH => update(window, NIM_MODIFY),
            WM_COMMAND => match w.0 & 0xffff {
                OPEN_EDITOR => open_editor(),
                ADD_PHONE => {
                    if let Some(hub) = HUB.get() {
                        hub.devices.lock().unwrap().open_pairing(Instant::now());
                    }
                }
                SHARE_APP => share_app(),
                OPEN_SOUNDS => {
                    if let Some(hub) = HUB.get() {
                        let _ = helper::open(&hub.sounds_dir.to_string_lossy(), "");
                    }
                }
                item @ DEFAULT_SPEAKER.. => {
                    let id = item
                        .checked_sub(DEFAULT_SPEAKER + 1)
                        .and_then(|i| SPEAKERS.lock().unwrap().get(i).cloned());
                    if let Some(hub) = HUB.get() {
                        hub.use_speaker(id);
                    }
                }
                QUIT => {
                    let _ = DestroyWindow(window);
                }
                _ => {}
            },
            WM_DESTROY => {
                editor_app::close();
                PostQuitMessage(0);
            }
            _ if message as usize == EXPLORER_RESTARTED.load(Ordering::Relaxed) => {
                update(window, NIM_ADD);
            }
            _ => return DefWindowProcW(window, message, w, l),
        }
    }
    LRESULT(0)
}
