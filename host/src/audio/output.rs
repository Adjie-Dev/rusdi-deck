use crate::util::wide;
use std::ffi::c_void;
use windows::{
    Win32::{
        Devices::FunctionDiscovery::PKEY_Device_FriendlyName,
        Foundation::{CloseHandle, HANDLE},
        Media::Audio::*,
        System::{
            Com::{
                CLSCTX_ALL, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree,
                STGM_READ,
            },
            Threading::{CreateEventW, WaitForSingleObject},
        },
    },
    core::{PCWSTR, Result},
};

use super::voice::RATE;

/// Stereo 32-bit float, satu-satunya format yang dicampur di sini.
pub const FORMAT: WAVEFORMATEX = WAVEFORMATEX {
    wFormatTag: 3,
    nChannels: 2,
    nSamplesPerSec: RATE,
    nAvgBytesPerSec: RATE * 8,
    nBlockAlign: 8,
    wBitsPerSample: 32,
    cbSize: 0,
};
const BUFFER: i64 = 200_000; // 20 ms dalam satuan 100 ns

pub fn init_com() {
    let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
}

/// Pengeras suara yang terbuka lewat WASAPI. Windows yang menyesuaikan format perangkatnya.
pub struct Output {
    pub id: String,
    client: IAudioClient,
    render: IAudioRenderClient,
    ready: HANDLE,
    capacity: u32,
    running: bool,
}

impl Output {
    /// `None` memakai pengeras suara bawaan Windows.
    pub fn open(wanted: Option<&str>) -> Result<Self> {
        unsafe {
            let device = find(eRender, wanted)?;
            let id = device_id(&device)?;
            let client: IAudioClient = device.Activate(CLSCTX_ALL, None)?;
            client.Initialize(
                AUDCLNT_SHAREMODE_SHARED,
                AUDCLNT_STREAMFLAGS_EVENTCALLBACK
                    | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM
                    | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                BUFFER,
                0,
                &FORMAT,
                None,
            )?;
            let ready = CreateEventW(None, false, false, None)?;
            let output = Self {
                id,
                render: client.GetService()?,
                capacity: client.GetBufferSize()?,
                client,
                ready,
                running: false,
            };
            output.client.SetEventHandle(ready)?;
            Ok(output)
        }
    }

    pub fn current_id(wanted: Option<&str>) -> Result<String> {
        unsafe { device_id(&find(eRender, wanted)?) }
    }

    /// Mengisi ruang kosong di buffer. Mulai berputar pada pengisian pertama.
    pub fn fill(&mut self, mix: impl FnOnce(&mut [f32])) -> Result<()> {
        unsafe {
            if self.running {
                WaitForSingleObject(self.ready, 100);
            }
            let frames = self.capacity - self.client.GetCurrentPadding()?;
            if frames > 0 {
                let data = self.render.GetBuffer(frames)?.cast::<f32>();
                let samples = std::slice::from_raw_parts_mut(data, frames as usize * 2);
                samples.fill(0.0);
                mix(samples);
                self.render.ReleaseBuffer(frames, 0)?;
            }
            if !self.running {
                self.client.Start()?;
                self.running = true;
            }
        }
        Ok(())
    }

    pub fn stop(&mut self) {
        if self.running {
            self.running = false;
            unsafe {
                let _ = self.client.Stop();
                let _ = self.client.Reset();
            }
        }
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        self.stop();
        let _ = unsafe { CloseHandle(self.ready) };
    }
}

#[derive(Clone)]
pub struct Device {
    pub id: String,
    pub name: String,
}

pub fn speakers() -> Result<Vec<Device>> {
    list(eRender)
}

pub fn microphones() -> Result<Vec<Device>> {
    list(eCapture)
}

fn list(flow: EDataFlow) -> Result<Vec<Device>> {
    unsafe {
        let all = enumerator()?.EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE)?;
        let mut found = Vec::new();
        for i in 0..all.GetCount()? {
            let device = all.Item(i)?;
            let store = device.OpenPropertyStore(STGM_READ)?;
            let name = store.GetValue(&PKEY_Device_FriendlyName)?.to_string();
            found.push(Device { id: device_id(&device)?, name });
        }
        Ok(found)
    }
}

fn enumerator() -> Result<IMMDeviceEnumerator> {
    unsafe { CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL) }
}

pub unsafe fn find(flow: EDataFlow, wanted: Option<&str>) -> Result<IMMDevice> {
    unsafe {
        let all = enumerator()?;
        if let Some(id) = wanted {
            let id = wide(id);
            if let Ok(device) = all.GetDevice(PCWSTR(id.as_ptr()))
                && device.GetState()? == DEVICE_STATE_ACTIVE
            {
                return Ok(device);
            }
        }
        // Pilihan sedang dicabut: lebih baik tetap bunyi di perangkat bawaan.
        all.GetDefaultAudioEndpoint(flow, eMultimedia)
    }
}

pub unsafe fn device_id(device: &IMMDevice) -> Result<String> {
    unsafe {
        let raw = device.GetId()?;
        let id = raw.to_string().unwrap_or_default();
        CoTaskMemFree(Some(raw.0 as *const c_void));
        Ok(id)
    }
}
