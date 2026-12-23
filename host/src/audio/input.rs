use super::output::{FORMAT, device_id, find};
use windows::{
    Win32::{Media::Audio::*, System::Com::CLSCTX_ALL},
    core::Result,
};

const BUFFER: i64 = 1_000_000; // 100 ms dalam satuan 100 ns

/// Mic yang terbuka lewat WASAPI, sudah diubah Windows ke stereo 48 kHz.
pub struct Input {
    client: IAudioClient,
    capture: IAudioCaptureClient,
}

impl Input {
    /// `None` memakai mic bawaan Windows. `not` adalah mic yang tidak boleh dipakai.
    pub fn open(wanted: Option<&str>, not: Option<&str>) -> Result<Option<Self>> {
        unsafe {
            let device = find(eCapture, wanted)?;
            if not.is_some_and(|not| device_id(&device).is_ok_and(|id| id == not)) {
                return Ok(None);
            }
            Self::start(&device, 0).map(Some)
        }
    }

    /// Merekam apa yang sedang diputar ke sebuah speaker.
    #[cfg(test)]
    pub fn listen(speaker: &str) -> Result<Self> {
        unsafe { Self::start(&find(eRender, Some(speaker))?, AUDCLNT_STREAMFLAGS_LOOPBACK) }
    }

    unsafe fn start(device: &IMMDevice, how: u32) -> Result<Self> {
        unsafe {
            let client: IAudioClient = device.Activate(CLSCTX_ALL, None)?;
            client.Initialize(
                AUDCLNT_SHAREMODE_SHARED,
                how | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY,
                BUFFER,
                0,
                &FORMAT,
                None,
            )?;
            let capture = client.GetService()?;
            client.Start()?;
            Ok(Self { client, capture })
        }
    }

    /// Mengambil semua yang sudah terekam sejak pemanggilan terakhir.
    pub fn drain(&self, mut take: impl FnMut(&[f32])) -> Result<()> {
        const SILENT: u32 = AUDCLNT_BUFFERFLAGS_SILENT.0 as u32;
        unsafe {
            while self.capture.GetNextPacketSize()? > 0 {
                let (mut data, mut frames, mut flags) = (std::ptr::null_mut(), 0, 0);
                self.capture.GetBuffer(&mut data, &mut frames, &mut flags, None, None)?;
                let samples = frames as usize * 2;
                if flags & SILENT != 0 {
                    take(&vec![0.0; samples]);
                } else if samples > 0 {
                    take(std::slice::from_raw_parts(data.cast(), samples));
                }
                self.capture.ReleaseBuffer(frames)?;
            }
        }
        Ok(())
    }
}

impl Drop for Input {
    fn drop(&mut self) {
        let _ = unsafe { self.client.Stop() };
    }
}
