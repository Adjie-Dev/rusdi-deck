mod input;
mod output;
mod relay;
mod voice;

use output::Output;
pub use output::{Device, init_com, microphones, speakers};
use relay::Feed;
pub use relay::{Relay, Route, cables};
use std::{
    path::PathBuf,
    sync::mpsc::{Receiver, Sender, channel},
};
use voice::Voice;

/// Hening penutup supaya ekor suara tidak terpotong saat perangkat dihentikan.
const TAIL_BLOCKS: u32 = 8;

enum Command {
    Play { id: String, voice: Box<Voice> },
    StopAll,
    Speaker(Option<String>),
}

pub struct Player {
    commands: Sender<Command>,
}

impl Player {
    /// `changed` dipanggil dengan id suara saat mulai dan saat selesai.
    pub fn new(
        speaker: Option<String>,
        feed: Feed,
        changed: impl Fn(&str, bool) + Send + 'static,
    ) -> std::io::Result<Self> {
        let (commands, receiver) = channel();
        std::thread::Builder::new()
            .name("audio".into())
            .spawn(move || run(receiver, speaker, feed, changed))?;
        Ok(Self { commands })
    }

    /// Berkas dibuka di sini, bukan di thread audio, supaya suara lain tidak tersendat.
    pub fn play(&self, id: String, path: PathBuf, gain: f32) -> Result<(), String> {
        let voice = Box::new(Voice::open(&path, gain)?);
        self.commands.send(Command::Play { id, voice }).map_err(|e| e.to_string())
    }

    pub fn stop_all(&self) {
        let _ = self.commands.send(Command::StopAll);
    }

    pub fn use_speaker(&self, id: Option<String>) {
        let _ = self.commands.send(Command::Speaker(id));
    }
}

fn run(
    commands: Receiver<Command>,
    mut speaker: Option<String>,
    feed: Feed,
    changed: impl Fn(&str, bool),
) {
    init_com();
    let mut output: Option<Output> = None;
    let mut playing: Vec<(String, Box<Voice>)> = Vec::new();
    let mut tail = 0;
    loop {
        let idle = playing.is_empty() && tail == 0;
        if idle && let Some(output) = &mut output {
            output.stop();
        }
        let mut next = if idle {
            let Ok(command) = commands.recv() else { return };
            // Perangkat bawaan bisa berganti selama diam, misalnya headset dicabut.
            let current = Output::current_id(speaker.as_deref()).ok();
            if output.as_ref().map(|o| &o.id) != current.as_ref() {
                output = None;
            }
            Some(command)
        } else {
            commands.try_recv().ok()
        };
        while let Some(command) = next {
            match command {
                Command::Play { id, voice } => {
                    // Menekan tombol yang sama mengulang suaranya dari awal.
                    playing.retain(|(known, _)| *known != id);
                    changed(&id, true);
                    playing.push((id, voice));
                    tail = TAIL_BLOCKS;
                }
                Command::StopAll => {
                    for (id, _) in playing.drain(..) {
                        changed(&id, false);
                    }
                }
                Command::Speaker(id) => {
                    speaker = id;
                    output = None;
                }
            }
            next = commands.try_recv().ok();
        }
        if playing.is_empty() && tail == 0 {
            continue;
        }

        let result = match &mut output {
            Some(output) => output.fill(|samples| {
                playing.retain_mut(|(id, voice)| {
                    let more = voice.mix(samples);
                    if !more {
                        changed(id, false);
                    }
                    more
                });
                voice::limit(samples);
                feed.push(samples);
            }),
            None => Output::open(speaker.as_deref()).map(|opened| output = Some(opened)),
        };
        match result {
            Ok(()) if playing.is_empty() => tail -= 1,
            Ok(()) => tail = TAIL_BLOCKS,
            Err(e) => {
                crate::log!("speaker bermasalah: {e}");
                output = None;
                // Coba perangkat bawaan sekali; kalau tetap gagal, suara dibatalkan.
                if Output::current_id(None).is_err() || tail <= 1 {
                    for (id, _) in playing.drain(..) {
                        changed(&id, false);
                    }
                    tail = 0;
                } else {
                    tail -= 1;
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    /// Butuh perangkat suara sungguhan: `cargo test bunyi -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn bunyi_di_speaker_dan_jedanya() {
        init_com();
        for speaker in speakers().unwrap() {
            println!("speaker: {}", speaker.name);
        }
        let (events, seen) = channel();
        let relay = Relay::new(Route::default()).unwrap();
        let player = Player::new(None, relay.feed, move |_, on| {
            let _ = events.send((on, Instant::now()));
        })
        .unwrap();
        let path = PathBuf::from(r"C:\Windows\Media\tada.wav");
        for round in ["pertama", "kedua"] {
            let start = Instant::now();
            player.play("tada".into(), path.clone(), 0.03).unwrap();
            let (on, at) = seen.recv_timeout(Duration::from_secs(2)).unwrap();
            assert!(on);
            println!("{round}: berkas siap {:?}", at - start);
            let (on, at) = seen.recv_timeout(Duration::from_secs(10)).unwrap();
            assert!(!on);
            println!("{round}: selesai setelah {:?}", at - start);
            std::thread::sleep(Duration::from_millis(300));
        }

        let start = Instant::now();
        let mut output = Output::open(None).unwrap();
        let opened = start.elapsed();
        output.fill(|_| {}).unwrap();
        println!("membuka speaker {opened:?}, sampai mulai berputar {:?}", start.elapsed());
        output.stop();
        let start = Instant::now();
        output.fill(|_| {}).unwrap();
        println!("mulai lagi saat speaker sudah terbuka {:?}", start.elapsed());
    }
}
