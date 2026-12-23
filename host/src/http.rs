//! Permintaan HTTP lewat WinHTTP milik Windows, jadi sertifikat dan proxy ikut setelan PC.
//! Semuanya menunggu jawaban, jadi panggil dari thread sendiri.

use crate::util;
use std::{
    ffi::c_void,
    sync::atomic::{AtomicPtr, Ordering},
    time::Duration,
};
use windows::{
    Win32::{
        Foundation::GetLastError,
        Networking::WinHttp::{
            URL_COMPONENTS, WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_FLAG_SECURE,
            WINHTTP_INTERNET_SCHEME_HTTPS, WINHTTP_OPEN_REQUEST_FLAGS,
            WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET, WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_QUERY_STATUS_CODE, WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE,
            WINHTTP_WEB_SOCKET_BUFFER_TYPE, WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE,
            WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE, WinHttpCloseHandle, WinHttpConnect,
            WinHttpCrackUrl, WinHttpOpen, WinHttpOpenRequest, WinHttpQueryDataAvailable,
            WinHttpQueryHeaders, WinHttpReadData, WinHttpReceiveResponse, WinHttpSendRequest,
            WinHttpSetOption, WinHttpSetTimeouts, WinHttpWebSocketCompleteUpgrade,
            WinHttpWebSocketReceive, WinHttpWebSocketSend,
        },
    },
    core::{HSTRING, PCWSTR, w},
};

const WAIT: i32 = 10_000;
const MOST: usize = 4 * 1024 * 1024;

#[derive(Debug)]
pub struct Reply {
    pub status: u32,
    pub body: Vec<u8>,
}

impl Reply {
    pub fn json(&self) -> Result<serde_json::Value, String> {
        serde_json::from_slice(&self.body).map_err(|_| "jawabannya bukan JSON".into())
    }
}

struct Handle(*mut c_void);

impl Handle {
    fn new(raw: *mut c_void) -> Result<Self, String> {
        if raw.is_null() { Err(problem(unsafe { GetLastError() }.0)) } else { Ok(Self(raw)) }
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        let _ = unsafe { WinHttpCloseHandle(self.0) };
    }
}

fn problem(code: u32) -> String {
    match code {
        12002 => "tidak menjawab".into(),
        12007 => "alamatnya tidak ditemukan. Cek internet PC".into(),
        12029 | 12030 => "tidak bisa disambungi. Cek internet PC".into(),
        12005 | 12006 => "alamatnya salah".into(),
        12175 => "sertifikatnya tidak dipercaya".into(),
        _ => format!("galat jaringan {code}"),
    }
}

fn failed(error: windows::core::Error) -> String {
    problem((error.code().0 & 0xFFFF) as u32)
}

pub fn get(url: &str, headers: &[(&str, &str)]) -> Result<Reply, String> {
    send("GET", url, headers, b"")
}

pub fn post_form(url: &str, fields: &[(&str, &str)]) -> Result<Reply, String> {
    let kind = [("Content-Type", "application/x-www-form-urlencoded")];
    send("POST", url, &kind, query(fields).as_bytes())
}

pub fn send(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: &[u8],
) -> Result<Reply, String> {
    let call = Call::start(method, url, headers, body, WAIT, false)?;
    let mut all = Vec::new();
    call.read(|part| {
        all.extend_from_slice(part);
        all.len() <= MOST
    })?;
    if all.len() > MOST {
        return Err("jawabannya terlalu besar".into());
    }
    Ok(Reply { status: call.status()?, body: all })
}

/// Jawaban yang datang sedikit demi sedikit. `part` mengembalikan `false` untuk berhenti.
/// Hasilnya kode status dari server.
pub fn stream(
    url: &str,
    headers: &[(&str, &str)],
    quiet: Duration,
    part: impl FnMut(&[u8]) -> bool,
) -> Result<u32, String> {
    let call = Call::start("GET", url, headers, b"", quiet.as_millis() as i32, false)?;
    let status = call.status()?;
    call.read(part)?;
    Ok(status)
}

/// Satu permintaan yang jawabannya sudah mulai datang. Urutannya penting: yang di dalam
/// ditutup lebih dulu.
struct Call {
    request: Handle,
    server: Handle,
    session: Handle,
}

impl Call {
    fn start(
        method: &str,
        url: &str,
        headers: &[(&str, &str)],
        body: &[u8],
        quiet: i32,
        socket: bool,
    ) -> Result<Self, String> {
        // Baris baru di dalam isian bisa menyelipkan header lain.
        if headers.iter().any(|(k, v)| k.contains(['\r', '\n']) || v.contains(['\r', '\n'])) {
            return Err("isi header tidak boleh berganti baris".into());
        }
        let address: Vec<u16> = url.encode_utf16().collect();
        let mut parts = URL_COMPONENTS {
            dwStructSize: size_of::<URL_COMPONENTS>() as u32,
            dwHostNameLength: u32::MAX,
            dwUrlPathLength: u32::MAX,
            dwExtraInfoLength: u32::MAX,
            ..Default::default()
        };
        unsafe {
            WinHttpCrackUrl(&address, 0, &mut parts).map_err(failed)?;
            let text = |from: windows::core::PWSTR, length: u32| {
                let part = if length == 0 {
                    &[][..]
                } else {
                    std::slice::from_raw_parts(from.0, length as usize)
                };
                util::wide(&String::from_utf16_lossy(part))
            };
            let host = text(parts.lpszHostName, parts.dwHostNameLength);
            // Jalur dan parameternya bersambung di alamat yang sama.
            let path = text(parts.lpszUrlPath, parts.dwUrlPathLength + parts.dwExtraInfoLength);
            let secure = parts.nScheme == WINHTTP_INTERNET_SCHEME_HTTPS;

            let session = Handle::new(WinHttpOpen(
                w!("deck/1.0"),
                WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                PCWSTR::null(),
                PCWSTR::null(),
                0,
            ))?;
            WinHttpSetTimeouts(session.0, WAIT, WAIT, WAIT, quiet).map_err(failed)?;
            let server =
                Handle::new(WinHttpConnect(session.0, PCWSTR(host.as_ptr()), parts.nPort, 0))?;
            let request = Handle::new(WinHttpOpenRequest(
                server.0,
                &HSTRING::from(method),
                PCWSTR(path.as_ptr()),
                PCWSTR::null(),
                PCWSTR::null(),
                std::ptr::null(),
                if secure { WINHTTP_FLAG_SECURE } else { WINHTTP_OPEN_REQUEST_FLAGS(0) },
            ))?;
            if socket {
                WinHttpSetOption(Some(request.0), WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET, None)
                    .map_err(failed)?;
            }
            let lines: String = headers.iter().map(|(k, v)| format!("{k}: {v}\r\n")).collect();
            let lines: Vec<u16> = lines.encode_utf16().collect();
            let size = body.len() as u32;
            WinHttpSendRequest(
                request.0,
                (!lines.is_empty()).then_some(&lines[..]),
                (size > 0).then_some(body.as_ptr().cast()),
                size,
                size,
                0,
            )
            .and_then(|()| WinHttpReceiveResponse(request.0, std::ptr::null_mut()))
            .map_err(failed)?;
            Ok(Self { request, server, session })
        }
    }

    fn status(&self) -> Result<u32, String> {
        let mut status = 0u32;
        let mut length = 4;
        unsafe {
            WinHttpQueryHeaders(
                self.request.0,
                WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                PCWSTR::null(),
                Some((&raw mut status).cast()),
                &mut length,
                std::ptr::null_mut(),
            )
        }
        .map_err(failed)?;
        Ok(status)
    }

    /// Bagian yang sudah tiba langsung diteruskan, tidak menunggu penyangganya penuh.
    fn read(&self, mut part: impl FnMut(&[u8]) -> bool) -> Result<(), String> {
        let mut space = vec![0u8; 16 * 1024];
        loop {
            let (mut ready, mut read) = (0, 0);
            unsafe {
                WinHttpQueryDataAvailable(self.request.0, &mut ready).map_err(failed)?;
                let most = (ready as usize).min(space.len()) as u32;
                WinHttpReadData(self.request.0, space.as_mut_ptr().cast(), most, &mut read)
                    .map_err(failed)?;
            }
            if read == 0 || !part(&space[..read as usize]) {
                return Ok(());
            }
        }
    }
}

/// WebSocket ke server luar. Boleh ditutup dari thread lain selagi `receive` menunggu.
pub struct Socket {
    raw: AtomicPtr<c_void>,
    _server: Handle,
    _session: Handle,
}

unsafe impl Send for Socket {}
unsafe impl Sync for Socket {}

impl Socket {
    /// `quiet` adalah lama paling panjang tanpa pesan sebelum sambungan dianggap putus.
    pub fn open(url: &str, headers: &[(&str, &str)], quiet: Duration) -> Result<Self, String> {
        let url = match url.split_once("://") {
            Some(("wss", rest)) => format!("https://{rest}"),
            Some(("ws", rest)) => format!("http://{rest}"),
            _ => return Err("alamat WebSocket diawali ws:// atau wss://".into()),
        };
        let quiet = quiet.as_millis().min(i32::MAX as u128) as i32;
        let call = Call::start("GET", &url, headers, b"", quiet, true)?;
        let status = call.status()?;
        if status != 101 {
            return Err(format!("server menjawab {status}, bukan WebSocket"));
        }
        let raw = unsafe { WinHttpWebSocketCompleteUpgrade(call.request.0, None) };
        if raw.is_null() {
            return Err(problem(unsafe { GetLastError() }.0));
        }
        let Call { server, session, .. } = call;
        Ok(Self { raw: AtomicPtr::new(raw), _server: server, _session: session })
    }

    fn raw(&self) -> Result<*mut c_void, String> {
        let raw = self.raw.load(Ordering::Acquire);
        if raw.is_null() { Err("sambungannya sudah ditutup".into()) } else { Ok(raw) }
    }

    pub fn send(&self, text: &str) -> Result<(), String> {
        let kind = WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE;
        match unsafe { WinHttpWebSocketSend(self.raw()?, kind, Some(text.as_bytes())) } {
            0 => Ok(()),
            code => Err(problem(code)),
        }
    }

    pub fn receive(&self) -> Result<String, String> {
        let mut whole = Vec::new();
        let mut part = vec![0u8; 16 * 1024];
        loop {
            let (mut read, mut kind) = (0, WINHTTP_WEB_SOCKET_BUFFER_TYPE(0));
            let space = part.as_mut_ptr().cast();
            let size = part.len() as u32;
            let code =
                unsafe { WinHttpWebSocketReceive(self.raw()?, space, size, &mut read, &mut kind) };
            if code != 0 {
                return Err(problem(code));
            }
            if kind == WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE {
                return Err("sambungannya ditutup server".into());
            }
            whole.extend_from_slice(&part[..read as usize]);
            if whole.len() > MOST {
                return Err("pesannya terlalu besar".into());
            }
            if kind == WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE
                || kind == WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE
            {
                return Ok(String::from_utf8_lossy(&whole).into_owned());
            }
        }
    }

    pub fn close(&self) {
        let raw = self.raw.swap(std::ptr::null_mut(), Ordering::AcqRel);
        if !raw.is_null() {
            let _ = unsafe { WinHttpCloseHandle(raw) };
        }
    }
}

impl Drop for Socket {
    fn drop(&mut self) {
        self.close();
    }
}

/// `a=1&b=dua%20kata`
pub fn query(fields: &[(&str, &str)]) -> String {
    let pairs: Vec<_> =
        fields.iter().map(|(k, v)| format!("{}={}", encode(k), encode(v))).collect();
    pairs.join("&")
}

pub fn encode(text: &str) -> String {
    text.bytes().fold(String::new(), |mut out, b| {
        if b.is_ascii_alphanumeric() || b"-._~".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
        out
    })
}

pub fn decode(text: &str) -> String {
    let raw = text.as_bytes();
    let mut out = Vec::with_capacity(raw.len());
    let mut i = 0;
    while i < raw.len() {
        let hex = (raw[i] == b'%').then(|| text.get(i + 1..i + 3)).flatten();
        if let Some(byte) = hex.and_then(|h| u8::from_str_radix(h, 16).ok()) {
            out.push(byte);
            i += 3;
        } else {
            out.push(if raw[i] == b'+' { b' ' } else { raw[i] });
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use std::{
        io::{Read, Write},
        net::TcpListener,
    };

    /// Server kecil yang menjawab satu per satu, lalu mengembalikan semua permintaan yang diterima.
    pub fn serve(answers: Vec<(u32, String)>) -> (String, std::thread::JoinHandle<Vec<String>>) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let work = std::thread::spawn(move || {
            answers
                .into_iter()
                .map(|(status, body)| {
                    let (mut stream, _) = listener.accept().unwrap();
                    let mut seen = Vec::new();
                    let mut part = [0u8; 4096];
                    loop {
                        let n = stream.read(&mut part).unwrap();
                        seen.extend_from_slice(&part[..n]);
                        let text = String::from_utf8_lossy(&seen).into_owned();
                        let Some((head, rest)) = text.split_once("\r\n\r\n") else { continue };
                        let length = head
                            .lines()
                            .find_map(|l| {
                                l.to_lowercase().strip_prefix("content-length: ")?.parse().ok()
                            })
                            .unwrap_or(0usize);
                        if n == 0 || rest.len() >= length {
                            break;
                        }
                    }
                    let head = format!(
                        "HTTP/1.1 {status} X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        body.len()
                    );
                    stream.write_all((head + &body).as_bytes()).unwrap();
                    String::from_utf8_lossy(&seen).into_owned()
                })
                .collect()
        });
        (address, work)
    }

    #[test]
    fn kirim_dan_terima() {
        let answers = vec![(200, r#"{"ok":true}"#.into()), (404, "tidak ada".into())];
        let (address, server) = serve(answers);
        let first = get(&format!("{address}/a/b?c=d%20e"), &[("X-Kunci", "rahasia")]).unwrap();
        assert_eq!((first.status, first.json().unwrap()["ok"].as_bool()), (200, Some(true)));
        let second = post_form(&address, &[("kata", "dua kata & lagi")]).unwrap();
        assert_eq!((second.status, second.body.as_slice()), (404, b"tidak ada".as_slice()));
        let seen = server.join().unwrap();
        assert!(
            seen[0].starts_with("GET /a/b?c=d%20e HTTP/1.1")
                && seen[0].contains("X-Kunci: rahasia")
        );
        assert!(seen[1].ends_with("kata=dua%20kata%20%26%20lagi"));
    }

    #[test]
    fn alamat_dan_header_yang_salah_ditolak() {
        assert!(get("bukan alamat", &[]).is_err());
        assert!(get("http://127.0.0.1:1/", &[("A", "b\r\nC: d")]).unwrap_err().contains("header"));
    }

    #[test]
    fn kode_alamat_bolak_balik() {
        let text = "kopi & susu: 100% é";
        assert_eq!(decode(&encode(text)), text);
        assert_eq!(decode("a+b%2"), "a b%2");
    }

    /// Server WebSocket di thread sendiri: mengirim `greet`, lalu memantulkan setiap pesan.
    pub fn echo(greet: Vec<String>) -> String {
        use futures_util::{SinkExt, StreamExt};
        use tokio_tungstenite::tungstenite::Message;
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = format!("ws://{}", listener.local_addr().unwrap());
        listener.set_nonblocking(true).unwrap();
        std::thread::spawn(move || {
            let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build();
            runtime.unwrap().block_on(async {
                let listener = tokio::net::TcpListener::from_std(listener).unwrap();
                let (stream, _) = listener.accept().await.unwrap();
                let mut socket = tokio_tungstenite::accept_async(stream).await.unwrap();
                for text in greet {
                    socket.send(Message::text(text)).await.unwrap();
                }
                while let Some(Ok(message)) = socket.next().await {
                    if message.is_text() && socket.send(message).await.is_err() {
                        return;
                    }
                }
            });
        });
        address
    }

    #[test]
    fn websocket_bolak_balik_dan_ditutup_dari_thread_lain() {
        let long = "chat panjang ".repeat(4000);
        let socket =
            Socket::open(&echo(vec!["halo".into()]), &[], Duration::from_secs(20)).unwrap();
        assert_eq!(socket.receive().unwrap(), "halo");
        socket.send(&long).unwrap();
        assert_eq!(socket.receive().unwrap(), long);
        let start = std::time::Instant::now();
        std::thread::scope(|threads| {
            let waiting = threads.spawn(|| socket.receive());
            std::thread::sleep(Duration::from_millis(100));
            socket.close();
            assert!(waiting.join().unwrap().is_err());
        });
        assert!(start.elapsed() < Duration::from_secs(5));
        assert!(socket.send("x").is_err());
    }

    #[test]
    fn jawaban_mengalir_diteruskan_begitu_tiba() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        std::thread::spawn(move || {
            let (mut stream, _) = listener.accept().unwrap();
            let _ = stream.read(&mut [0u8; 4096]);
            let head = "HTTP/1.1 200 X\r\nTransfer-Encoding: chunked\r\n\r\n";
            stream.write_all(head.as_bytes()).unwrap();
            for part in ["4\r\nsatu\r\n", "3\r\ndua\r\n", "0\r\n\r\n"] {
                stream.write_all(part.as_bytes()).unwrap();
                std::thread::sleep(Duration::from_millis(300));
            }
        });
        let start = std::time::Instant::now();
        let mut seen = Vec::new();
        let status = stream(&url, &[], Duration::from_secs(5), |part| {
            seen.push((String::from_utf8_lossy(part).into_owned(), start.elapsed().as_millis()));
            true
        });
        assert_eq!(status, Ok(200));
        assert_eq!((seen[0].0.as_str(), seen[1].0.as_str()), ("satu", "dua"));
        assert!(seen[0].1 < 250 && seen[1].1 >= 250, "{seen:?}");
    }
}
