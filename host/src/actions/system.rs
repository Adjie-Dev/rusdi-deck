use std::{os::windows::process::CommandExt, process::Command};
use windows::Win32::{
    Media::Audio::{
        Endpoints::IAudioEndpointVolume, IMMDeviceEnumerator, MMDeviceEnumerator, eMultimedia,
        eRender,
    },
    System::{
        Com::{CLSCTX_ALL, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx},
        Power::SetSuspendState,
        Shutdown::LockWorkStation,
        Threading::CREATE_NO_WINDOW,
    },
};

/// Perintah berjalan lewat cmd tanpa jendela.
pub fn command(line: &str) -> Result<(), String> {
    if line.is_empty() {
        return Err("perintah kosong".into());
    }
    run("cmd.exe", &format!("/d /s /c \"{line}\""))
}

fn run(program: &str, args: &str) -> Result<(), String> {
    Command::new(program)
        .raw_arg(args)
        .creation_flags(CREATE_NO_WINDOW.0)
        .spawn()
        .map(drop)
        .map_err(|e| e.to_string())
}

pub fn power(what: &str) -> Result<(), String> {
    let shutdown = |flag: &str| run("shutdown.exe", &format!("{flag} /t 0"));
    match what {
        "lock" => unsafe { LockWorkStation() }.map_err(|e| e.to_string()),
        "sleep" | "hibernate" => {
            if unsafe { SetSuspendState(u8::from(what == "hibernate"), 0, 0) } != 0 {
                Ok(())
            } else {
                Err("Windows menolak".into())
            }
        }
        "shutdown" => shutdown("/s"),
        "restart" => shutdown("/r"),
        "logoff" => run("shutdown.exe", "/l"),
        other => Err(format!("pilihan '{other}' tidak dikenal")),
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Volume {
    pub percent: u8,
    pub muted: bool,
}

/// Volume utama Windows.
pub fn volume() -> windows::core::Result<Volume> {
    unsafe {
        let endpoint = endpoint()?;
        Ok(Volume {
            percent: (endpoint.GetMasterVolumeLevelScalar()? * 100.0).round() as u8,
            muted: endpoint.GetMute()?.as_bool(),
        })
    }
}

pub fn set_volume(change: impl Fn(Volume) -> Volume) -> windows::core::Result<()> {
    let old = volume()?;
    let new = change(old);
    unsafe {
        let endpoint = endpoint()?;
        if new.percent != old.percent {
            let level = f32::from(new.percent.min(100)) / 100.0;
            endpoint.SetMasterVolumeLevelScalar(level, std::ptr::null())?;
        }
        if new.muted != old.muted {
            endpoint.SetMute(new.muted, std::ptr::null())?;
        }
    }
    Ok(())
}

fn endpoint() -> windows::core::Result<IAudioEndpointVolume> {
    unsafe {
        // Aman dipanggil berulang; tiap thread pekerja butuh ini sekali.
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let all: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        all.GetDefaultAudioEndpoint(eRender, eMultimedia)?.Activate(CLSCTX_ALL, None)
    }
}
