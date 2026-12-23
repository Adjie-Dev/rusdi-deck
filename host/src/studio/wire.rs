//! Percakapan dengan aplikasi lain: pertanyaan dijawab berurutan, kabar yang datang
//! di sela-selanya disimpan dulu.

use futures_util::{SinkExt, StreamExt};
use serde_json::Value;
use std::{collections::VecDeque, time::Duration};
use tokio::{
    io::{AsyncBufReadExt, AsyncRead, AsyncWrite, AsyncWriteExt, BufReader},
    sync::mpsc::{Receiver, Sender, UnboundedSender, channel, unbounded_channel},
    task::JoinHandle,
    time::timeout,
};
use tokio_tungstenite::{WebSocketStream, tungstenite::Message};

pub const CLOSED: &str = "sambungannya terputus";
const PATIENCE: Duration = Duration::from_secs(8);

pub trait Pipe: AsyncRead + AsyncWrite + Send + Unpin + 'static {}
impl<S: AsyncRead + AsyncWrite + Send + Unpin + 'static> Pipe for S {}

type Frame = Result<Value, String>;

pub struct Wire {
    out: UnboundedSender<String>,
    frames: Receiver<Frame>,
    later: VecDeque<Value>,
    tasks: [JoinHandle<()>; 2],
}

impl Drop for Wire {
    fn drop(&mut self) {
        self.tasks.iter().for_each(JoinHandle::abort);
    }
}

impl Wire {
    /// Satu pesan per baris.
    pub fn lines(pipe: impl Pipe) -> Self {
        let (reader, mut writer) = tokio::io::split(pipe);
        let (out, mut sending) = unbounded_channel::<String>();
        let (push, frames) = channel(64);
        let read = tokio::spawn(async move {
            let mut lines = BufReader::new(reader).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                if !hand(&push, &line).await {
                    return;
                }
            }
            let _ = push.send(Err(CLOSED.into())).await;
        });
        let write = tokio::spawn(async move {
            while let Some(mut line) = sending.recv().await {
                line.push('\n');
                if writer.write_all(line.as_bytes()).await.is_err() {
                    return;
                }
            }
        });
        Self { out, frames, later: VecDeque::new(), tasks: [read, write] }
    }

    pub fn socket(socket: WebSocketStream<impl Pipe>) -> Self {
        let (mut writer, mut reader) = socket.split();
        let (out, mut sending) = unbounded_channel::<String>();
        let (push, frames) = channel(64);
        let read = tokio::spawn(async move {
            let mut why = String::new();
            while let Some(Ok(message)) = reader.next().await {
                match message {
                    Message::Text(text) if !hand(&push, &text).await => return,
                    Message::Close(Some(close)) => why = close.reason.to_string(),
                    _ => {}
                }
            }
            let _ = push.send(Err(if why.is_empty() { CLOSED.into() } else { why })).await;
        });
        let write = tokio::spawn(async move {
            while let Some(text) = sending.recv().await {
                if writer.send(Message::text(text)).await.is_err() {
                    return;
                }
            }
        });
        Self { out, frames, later: VecDeque::new(), tasks: [read, write] }
    }

    pub fn send(&self, message: &Value) {
        let _ = self.out.send(message.to_string());
    }

    /// Kabar berikutnya. Aman dibatalkan kapan saja.
    pub async fn next(&mut self) -> Frame {
        match self.later.pop_front() {
            Some(message) => Ok(message),
            None => self.frames.recv().await.ok_or(CLOSED)?,
        }
    }

    pub async fn ask(&mut self, message: &Value, mine: impl Fn(&Value) -> bool) -> Frame {
        self.send(message);
        let answer = timeout(PATIENCE, async {
            loop {
                let message = self.frames.recv().await.ok_or(CLOSED)??;
                if mine(&message) {
                    return Ok(message);
                }
                self.later.push_back(message);
            }
        });
        answer.await.map_err(|_| "tidak ada jawaban")?
    }
}

/// `false` kalau tidak ada lagi yang menunggu.
async fn hand(push: &Sender<Frame>, text: &str) -> bool {
    match serde_json::from_str(text) {
        Ok(message) => push.send(Ok(message)).await.is_ok(),
        Err(_) => true,
    }
}
