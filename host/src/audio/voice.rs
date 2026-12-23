use std::{fs::File, path::Path};
use symphonia::core::{
    codecs::audio::AudioDecoder,
    errors::Error,
    formats::{FormatReader, TrackType, probe::Hint},
    io::MediaSourceStream,
};

pub const RATE: u32 = 48_000;

/// Batas kencang suara yang masih dianggap hening di awal berkas (sekitar -45 dB).
const QUIET: f32 = 0.0056;
const MAX_SKIP_SECONDS: usize = 5;

/// Satu suara yang sedang diputar. Berkas dibaca sedikit demi sedikit, tidak dimuat sekaligus.
pub struct Voice {
    source: Source,
    frames: Vec<[f32; 2]>,
    position: f64,
    step: f64,
    gain: f32,
    ended: bool,
}

impl Voice {
    pub fn open(path: &Path, gain: f32) -> Result<Self, String> {
        let source = Source::open(path)?;
        let mut voice =
            Self { source, frames: Vec::new(), position: 0.0, step: 1.0, gain, ended: false };
        voice.skip_silence()?;
        voice.step = f64::from(voice.source.rate) / f64::from(RATE);
        Ok(voice)
    }

    fn skip_silence(&mut self) -> Result<(), String> {
        let mut skipped = 0;
        loop {
            if !self.source.read(&mut self.frames) {
                return Err("tidak ada suara di dalam berkas".into());
            }
            let loud = self.frames.iter().position(|f| f[0].abs().max(f[1].abs()) > QUIET);
            if let Some(start) = loud {
                self.frames.drain(..start);
                return Ok(());
            }
            skipped += self.frames.len();
            if skipped > MAX_SKIP_SECONDS * self.source.rate as usize {
                return Ok(());
            }
            self.frames.clear();
        }
    }

    /// Menambahkan suara ini ke `out` (stereo selang-seling). `false` berarti sudah habis.
    pub fn mix(&mut self, out: &mut [f32]) -> bool {
        for pair in out.chunks_exact_mut(2) {
            let mut index = self.position as usize;
            while !self.ended && index + 2 >= self.frames.len() {
                index = self.refill();
            }
            if index >= self.frames.len() {
                return false;
            }
            let at = |i: usize| self.frames.get(i).copied().unwrap_or_default();
            let before = at(index.saturating_sub(1));
            let (a, b, after) = (at(index), at(index + 1), at(index + 2));
            let t = (self.position - index as f64) as f32;
            for (side, sample) in pair.iter_mut().enumerate() {
                *sample += self.gain * curve(before[side], a[side], b[side], after[side], t);
            }
            self.position += self.step;
        }
        true
    }

    /// Membuang bagian yang sudah lewat, lalu membaca lanjutannya.
    fn refill(&mut self) -> usize {
        let passed = (self.position as usize).saturating_sub(1).min(self.frames.len());
        self.frames.drain(..passed);
        self.position -= passed as f64;
        self.ended = !self.source.read(&mut self.frames);
        self.position as usize
    }
}

/// Interpolasi Catmull-Rom, untuk berkas yang laju sampelnya bukan 48 kHz.
fn curve(p0: f32, p1: f32, p2: f32, p3: f32, t: f32) -> f32 {
    let a = -0.5 * p0 + 1.5 * p1 - 1.5 * p2 + 0.5 * p3;
    let b = p0 - 2.5 * p1 + 2.0 * p2 - 0.5 * p3;
    let c = 0.5 * (p2 - p0);
    ((a * t + b) * t + c) * t + p1
}

struct Source {
    format: Box<dyn FormatReader>,
    decoder: Box<dyn AudioDecoder>,
    track: u32,
    rate: u32,
    packet: Vec<f32>,
}

impl Source {
    fn open(path: &Path) -> Result<Self, String> {
        let file = File::open(path).map_err(|e| e.to_string())?;
        let stream = MediaSourceStream::new(Box::new(file), Default::default());
        let mut hint = Hint::new();
        if let Some(extension) = path.extension().and_then(|e| e.to_str()) {
            hint.with_extension(extension);
        }
        let format = symphonia::default::get_probe()
            .probe(&hint, stream, Default::default(), Default::default())
            .map_err(|e| e.to_string())?;
        let track = format.default_track(TrackType::Audio).ok_or("tidak ada jalur suara")?;
        let params =
            track.codec_params.as_ref().and_then(|p| p.audio()).ok_or("codec tidak jelas")?;
        let decoder = symphonia::default::get_codecs()
            .make_audio_decoder(params, &Default::default())
            .map_err(|e| e.to_string())?;
        let (track, rate) = (track.id, params.sample_rate.unwrap_or(RATE));
        Ok(Self { format, decoder, track, rate, packet: Vec::new() })
    }

    /// Menambahkan satu paket ke `out`. `false` berarti berkas sudah habis.
    fn read(&mut self, out: &mut Vec<[f32; 2]>) -> bool {
        loop {
            let packet = match self.format.next_packet() {
                Ok(Some(packet)) if packet.track_id == self.track => packet,
                Ok(Some(_)) => continue,
                _ => return false,
            };
            match self.decoder.decode(&packet) {
                Ok(audio) if audio.frames() > 0 => {
                    self.rate = audio.spec().rate();
                    let channels = audio.num_planes().max(1);
                    audio.copy_to_vec_interleaved(&mut self.packet);
                    out.extend(self.packet.chunks_exact(channels).map(|f| match f {
                        [mono] => [*mono, *mono],
                        [left, right, ..] => [*left, *right],
                        [] => [0.0, 0.0],
                    }));
                    return true;
                }
                // Paket rusak dilewati, sisa berkas biasanya masih bisa diputar.
                Ok(_) | Err(Error::DecodeError(_)) => {}
                Err(_) => return false,
            }
        }
    }
}

/// Meredam puncak supaya beberapa suara sekaligus tidak pecah.
pub fn limit(samples: &mut [f32]) {
    const KNEE: f32 = 0.8;
    for s in samples {
        let level = s.abs();
        if level > KNEE {
            let over = (level - KNEE) / (1.0 - KNEE);
            *s = s.signum() * (KNEE + (1.0 - KNEE) * over / (1.0 + over));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn wav(name: &str, rate: u32, channels: u16, samples: &[i16]) -> PathBuf {
        let data: Vec<u8> = samples.iter().flat_map(|s| s.to_le_bytes()).collect();
        let mut bytes = Vec::new();
        bytes.extend(b"RIFF");
        bytes.extend((36 + data.len() as u32).to_le_bytes());
        bytes.extend(b"WAVEfmt ");
        bytes.extend(16u32.to_le_bytes());
        bytes.extend(1u16.to_le_bytes());
        bytes.extend(channels.to_le_bytes());
        bytes.extend(rate.to_le_bytes());
        bytes.extend((rate * u32::from(channels) * 2).to_le_bytes());
        bytes.extend((channels * 2).to_le_bytes());
        bytes.extend(16u16.to_le_bytes());
        bytes.extend(b"data");
        bytes.extend((data.len() as u32).to_le_bytes());
        bytes.extend(data);
        let path = std::env::temp_dir().join(format!("rusdi-{name}-{}.wav", std::process::id()));
        std::fs::write(&path, bytes).unwrap();
        path
    }

    fn play_all(voice: &mut Voice) -> Vec<f32> {
        let mut all = Vec::new();
        loop {
            let mut block = vec![0.0; 960];
            let more = voice.mix(&mut block);
            all.extend(block);
            if !more {
                return all;
            }
        }
    }

    #[test]
    fn mono_44100_jadi_stereo_48000() {
        let tone: Vec<i16> = (0..44_100)
            .map(|i| {
                ((i as f32 * 440.0 * std::f32::consts::TAU / 44_100.0).sin() * 16_000.0) as i16
            })
            .collect();
        let path = wav("mono", 44_100, 1, &tone);
        let out = play_all(&mut Voice::open(&path, 1.0).unwrap());
        let _ = std::fs::remove_file(path);

        let frames = out.len() / 2;
        assert!((48_000 - 100..=48_000 + 500).contains(&frames), "{frames}");
        assert!(out.chunks_exact(2).all(|f| f[0] == f[1]));
        let crossings = out.chunks_exact(2).map(|f| f[0]).collect::<Vec<_>>();
        let crossings = crossings.windows(2).filter(|w| w[0] < 0.0 && w[1] >= 0.0).count();
        assert!((438..=441).contains(&crossings), "nada bergeser: {crossings}");
        let peak = out.iter().fold(0f32, |m, s| m.max(s.abs()));
        assert!((0.47..0.50).contains(&peak), "{peak}");
    }

    #[test]
    fn hening_di_awal_dilewati() {
        let mut samples = vec![3i16; 48_000 * 2];
        samples.extend(vec![12_000i16; 4_800 * 2]);
        let path = wav("hening", 48_000, 2, &samples);
        let mut voice = Voice::open(&path, 0.5).unwrap();
        let mut first = vec![0.0; 2];
        assert!(voice.mix(&mut first));
        let _ = std::fs::remove_file(path);
        assert!((first[0] - 12_000.0 / 32_768.0 * 0.5).abs() < 0.001, "{}", first[0]);
    }

    #[test]
    fn berkas_bukan_suara_ditolak() {
        let path = std::env::temp_dir().join(format!("rusdi-bukan-{}.mp3", std::process::id()));
        std::fs::write(&path, b"catatan belanja").unwrap();
        assert!(Voice::open(&path, 1.0).is_err());
        let _ = std::fs::remove_file(path);
    }

    #[test]
    fn puncak_tidak_melewati_batas() {
        let mut samples = [0.5, -0.5, 0.8, 1.5, -4.0];
        limit(&mut samples);
        assert_eq!(samples[..3], [0.5, -0.5, 0.8]);
        assert!(samples[3] > 0.8 && samples[3] < 1.0);
        assert!(samples[4] < -samples[3] && samples[4] > -1.0);
    }
}
