//! Pemakaian limit Claude Code dan Codex. Angkanya diminta lewat programnya masing-masing;
//! berkas login tidak pernah dibuka.

use crate::{hub::Hub, util};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    fs,
    io::{BufRead, BufReader, Write},
    os::windows::{io::AsRawHandle, process::CommandExt},
    path::PathBuf,
    process::{Child, Command, Stdio},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
        mpsc::{RecvTimeoutError, channel},
    },
    time::{Duration, Instant},
};
use tokio::sync::Notify;
use windows::Win32::{
    Foundation::{CloseHandle, HANDLE},
    System::{
        JobObjects::{
            AssignProcessToJobObject, CreateJobObjectW, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JobObjectExtendedLimitInformation,
            SetInformationJobObject,
        },
        Threading::CREATE_NO_WINDOW,
    },
};

pub const KIND: &str = "limits";
/// Tiap pengambilan menyalakan program aslinya beberapa detik, jadi tidak dilakukan terus-menerus.
const FRESH: i64 = 600;
const LONGEST_PAUSE: i64 = 1800;
const SOONEST: Duration = Duration::from_secs(15);
const LOOK: Duration = Duration::from_secs(5);
const GIVE_UP: Duration = Duration::from_secs(40);

#[derive(Default)]
pub struct Limits {
    wake: Notify,
    forced: AtomicBool,
}

impl Limits {
    /// Widget baru terlihat: periksa sekarang, tidak menunggu giliran.
    pub fn look(&self) {
        self.wake.notify_one();
    }

    /// Widget diketuk: ambil angka baru walau yang lama belum kedaluwarsa.
    pub fn refresh(&self) {
        self.forced.store(true, Ordering::Relaxed);
        self.wake.notify_one();
    }
}

/// Satu jatah: persen terpakai dan kapan dihitung ulang.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Window {
    used: f64,
    resets: Option<i64>,
}

#[derive(Clone, Debug, PartialEq)]
struct Usage {
    five: Option<Window>,
    week: Option<Window>,
    at: i64,
}

type Answer = Result<Usage, String>;
/// Angka yang umurnya masih di bawah sekian detik boleh dipakai lagi.
type Read = fn(i64) -> Answer;

struct Source {
    name: &'static str,
    read: Read,
    last: Option<Usage>,
    problem: Option<String>,
    busy: bool,
    next: i64,
    failures: u32,
}

impl Source {
    fn new(name: &'static str, read: Read) -> Self {
        Self { name, read, last: None, problem: None, busy: false, next: 0, failures: 0 }
    }

    fn take(&mut self, answer: Answer) {
        let now = util::now();
        match answer {
            Ok(usage) => {
                self.next = now + FRESH;
                self.last = Some(usage);
                self.problem = None;
                self.failures = 0;
            }
            Err(e) => {
                self.failures += 1;
                self.next = now + (FRESH * i64::from(self.failures)).min(LONGEST_PAUSE);
                self.problem = Some(e);
            }
        }
    }

    fn json(&self, now: i64) -> Value {
        let window = |w: Option<Window>| {
            w.map(|w| {
                // Jatah yang waktunya sudah lewat tidak boleh tampil dengan angka lama.
                let over = w.resets.is_some_and(|at| at <= now);
                json!({ "used": if over { 0.0 } else { w.used }, "resets": w.resets, "over": over })
            })
        };
        let last = self.last.as_ref();
        json!({
            "five": last.and_then(|u| window(u.five)),
            "week": last.and_then(|u| window(u.week)),
            "at": last.map(|u| u.at),
            "problem": self.problem,
            "busy": self.busy,
        })
    }
}

pub async fn watch(hub: Arc<Hub>) -> std::io::Result<()> {
    let mut sources = [Source::new("claude", claude), Source::new("codex", codex)];
    let mut asked: Option<Instant> = None;
    loop {
        let _ = tokio::time::timeout(LOOK, hub.limits.wake.notified()).await;
        let now_please = hub.limits.forced.swap(false, Ordering::Relaxed);
        let wanted: Vec<_> =
            sources.iter().map(|s| hub.feeds.wanted(KIND) || hub.uses_prefix(s.name)).collect();
        if !wanted.contains(&true) {
            continue;
        }
        let now = util::now();
        // Ketukan beruntun tidak menyalakan programnya berkali-kali.
        let forced = now_please && asked.is_none_or(|at| at.elapsed() >= SOONEST);
        for i in 0..sources.len() {
            let source = &mut sources[i];
            if !wanted[i] || !(forced || now >= source.next) {
                continue;
            }
            asked = Some(Instant::now());
            source.busy = true;
            let read = source.read;
            hub.feed(KIND, all(&sources));
            let answer = tokio::task::spawn_blocking(move || read(if forced { 0 } else { FRESH }))
                .await
                .map_err(|e| e.to_string());
            let source = &mut sources[i];
            source.busy = false;
            source.take(answer.and_then(|a| a));
            if let Some(e) = &source.problem {
                crate::log!("limit {}: {e}", source.name);
            }
            hub.feed(KIND, all(&sources));
        }
        hub.feed(KIND, all(&sources));
        sources.iter().for_each(|s| publish(&hub, s));
    }
}

fn all(sources: &[Source]) -> Value {
    let now = util::now();
    sources
        .iter()
        .map(|s| (s.name.to_string(), s.json(now)))
        .collect::<serde_json::Map<_, _>>()
        .into()
}

/// Nilai yang bisa dipakai di tombol mana pun, misalnya `{{claude_5jam}}%`.
fn publish(hub: &Hub, source: &Source) {
    let now = util::now();
    let shown = source.json(now);
    let percent = |key: &str| shown[key]["used"].as_f64().map(|p| json!(p.round() as i64));
    let left = |key: &str| shown[key]["resets"].as_i64().map(|at| json!(util::time_left(at - now)));
    let name = source.name;
    for (var, value) in [
        ("5jam", percent("five")),
        ("mingguan", percent("week")),
        ("reset", left("five")),
        ("reset_mingguan", left("week")),
    ] {
        if let Some(value) = value {
            hub.vars.set(&format!("{name}_{var}"), value);
        }
    }
}

/// Hanya bagian pemakaian yang diartikan. Isi lain berkas ini langsung dibuang.
#[derive(Deserialize)]
struct ClaudeFile {
    #[serde(rename = "cachedUsageUtilization")]
    usage: Option<ClaudeUsage>,
}

#[derive(Deserialize)]
struct ClaudeUsage {
    #[serde(rename = "fetchedAtMs")]
    at: f64,
    utilization: ClaudeWindows,
}

#[derive(Deserialize)]
struct ClaudeWindows {
    five_hour: Option<ClaudeWindow>,
    seven_day: Option<ClaudeWindow>,
}

#[derive(Deserialize)]
struct ClaudeWindow {
    utilization: f64,
    resets_at: Option<String>,
}

fn claude(enough: i64) -> Answer {
    let home = std::env::var_os("USERPROFILE").map(PathBuf::from).unwrap_or_default();
    let read = || {
        let text = fs::read(home.join(".claude.json")).map_err(|_| "Claude Code belum dipakai")?;
        claude_usage(&text)
    };
    if let Ok(usage) = read()
        && util::now() - usage.at < enough
    {
        return Ok(usage);
    }
    let program = find("claude", &[home.join(r".local\bin")]).ok_or("Claude Code tidak ada")?;
    // Tanpa hook dan MCP: perintahnya cuma membaca pemakaian, tidak bertanya ke model.
    let mut running = Helper::start(Command::new(program).args([
        "-p",
        "/usage",
        "--no-session-persistence",
        "--settings",
        r#"{"disableAllHooks":true}"#,
        "--strict-mcp-config",
        "--mcp-config",
        r#"{"mcpServers":{}}"#,
    ]))?;
    running.finish()?;
    let usage = read()?;
    if util::now() - usage.at > FRESH {
        return Err("Claude Code belum memberi angka baru".into());
    }
    Ok(usage)
}

fn claude_usage(text: &[u8]) -> Answer {
    let file: ClaudeFile = serde_json::from_slice(text).map_err(|e| e.to_string())?;
    let usage = file.usage.ok_or("Claude Code belum mencatat pemakaian")?;
    let window = |w: Option<ClaudeWindow>| {
        w.map(|w| Window {
            used: w.utilization,
            resets: w.resets_at.as_deref().and_then(util::unix_time),
        })
    };
    Ok(Usage {
        five: window(usage.utilization.five_hour),
        week: window(usage.utilization.seven_day),
        at: (usage.at / 1000.0) as i64,
    })
}

fn codex(_: i64) -> Answer {
    let program = find("codex", &[]).ok_or("Codex tidak ada")?;
    let mut running = Helper::start(Command::new(program).arg("app-server"))?;
    running.say(&json!({ "id": 1, "method": "initialize",
        "params": { "clientInfo": { "name": "rusdi-deck", "version": env!("CARGO_PKG_VERSION") } } }))?;
    running.answer(1)?;
    running.say(&json!({ "method": "initialized" }))?;
    running.say(&json!({ "id": 2, "method": "account/rateLimits/read" }))?;
    codex_usage(&running.answer(2)?, util::now())
}

fn codex_usage(answer: &Value, now: i64) -> Answer {
    if let Some(problem) = answer["error"]["message"].as_str() {
        let login = ["401", "auth", "login"].iter().any(|w| problem.contains(w));
        return Err(if login { "Login Codex dulu: codex login" } else { "Codex menolak" }.into());
    }
    let limits = &answer["result"]["rateLimits"];
    let found: Vec<_> = ["primary", "secondary"]
        .iter()
        .filter_map(|key| {
            let window = &limits[key];
            let used = window["usedPercent"].as_f64()?;
            let resets = window["resetsAt"].as_i64();
            Some((window["windowDurationMins"].as_i64(), Window { used, resets }))
        })
        .collect();
    // Dibedakan dari panjangnya, karena paket tertentu hanya punya jatah mingguan.
    let pick = |week: bool| {
        found.iter().find(|(m, _)| m.is_some_and(|m| (m > 1440) == week)).map(|(_, w)| *w)
    };
    let usage = Usage { five: pick(false), week: pick(true), at: now };
    if usage.five.is_none() && usage.week.is_none() {
        return Err("Codex tidak memberi angka limit".into());
    }
    Ok(usage)
}

fn find(name: &str, more: &[PathBuf]) -> Option<PathBuf> {
    let path = std::env::var_os("PATH").unwrap_or_default();
    let dirs: Vec<_> = more.iter().cloned().chain(std::env::split_paths(&path)).collect();
    ["exe", "cmd"]
        .iter()
        .find_map(|e| dirs.iter().map(|d| d.join(name).with_extension(e)).find(|p| p.is_file()))
}

/// Program yang dijalankan sebentar tanpa jendela. Ikut mati beserta anak-anaknya saat dilepas.
struct Helper {
    child: Child,
    job: HANDLE,
    started: Instant,
}

impl Helper {
    fn start(command: &mut Command) -> Result<Self, String> {
        let child = command
            .current_dir(std::env::temp_dir())
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .creation_flags(CREATE_NO_WINDOW.0)
            .spawn()
            .map_err(|e| e.to_string())?;
        unsafe {
            let job = CreateJobObjectW(None, None).map_err(|e| e.message())?;
            let helper = Self { child, job, started: Instant::now() };
            let mut rule = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
            rule.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            let size = size_of_val(&rule) as u32;
            let kind = JobObjectExtendedLimitInformation;
            SetInformationJobObject(job, kind, (&raw const rule).cast(), size)
                .and_then(|()| AssignProcessToJobObject(job, HANDLE(helper.child.as_raw_handle())))
                .map_err(|e| e.message())?;
            Ok(helper)
        }
    }

    fn say(&mut self, message: &Value) -> Result<(), String> {
        let input = self.child.stdin.as_mut().ok_or("masukan tertutup")?;
        writeln!(input, "{message}").and_then(|()| input.flush()).map_err(|e| e.to_string())
    }

    /// Menunggu baris JSON dengan nomor yang diminta, melewati pemberitahuan lain.
    fn answer(&mut self, id: i64) -> Result<Value, String> {
        let output = self.child.stdout.take().ok_or("keluaran tertutup")?;
        let (send, lines) = channel();
        let reader = std::thread::spawn(move || {
            let mut output = BufReader::new(output);
            let mut line = String::new();
            while output.read_line(&mut line).is_ok_and(|n| n > 0) {
                if let Ok(message) = serde_json::from_str::<Value>(&line)
                    && message["id"] == id
                {
                    let _ = send.send(message);
                    break;
                }
                line.clear();
            }
            output.into_inner()
        });
        let left = GIVE_UP.saturating_sub(self.started.elapsed());
        match lines.recv_timeout(left) {
            Ok(message) => {
                self.child.stdout = reader.join().ok();
                Ok(message)
            }
            Err(RecvTimeoutError::Timeout) => Err("tidak menjawab".into()),
            Err(RecvTimeoutError::Disconnected) => Err("berhenti sebelum menjawab".into()),
        }
    }

    fn finish(&mut self) -> Result<(), String> {
        drop(self.child.stdin.take());
        drop(self.child.stdout.take());
        while self.started.elapsed() < GIVE_UP {
            if let Some(status) = self.child.try_wait().map_err(|e| e.to_string())? {
                return if status.success() { Ok(()) } else { Err("berhenti dengan galat".into()) };
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        Err("terlalu lama".into())
    }
}

impl Drop for Helper {
    fn drop(&mut self) {
        let _ = unsafe { CloseHandle(self.job) };
        let _ = self.child.wait();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hanya_bagian_pemakaian_yang_dibaca() {
        let text = br#"{"oauthAccount":{"emailAddress":"x"},"cachedUsageUtilization":{
            "fetchedAtMs":1797960000123,"accountUuid":"x","utilization":{
            "five_hour":{"utilization":27,"resets_at":"2026-12-22T19:30:00.12+00:00"},
            "seven_day":{"utilization":12,"resets_at":null},"seven_day_opus":null}}}"#;
        let usage = claude_usage(text).unwrap();
        assert_eq!(usage.five, Some(Window { used: 27.0, resets: Some(1_797_967_800) }));
        assert_eq!(usage.week, Some(Window { used: 12.0, resets: None }));
        assert_eq!(usage.at, 1_797_960_000);
        assert!(claude_usage(b"{}").is_err());
    }

    #[test]
    fn jatah_codex_dibedakan_dari_panjangnya() {
        let answer = json!({ "id": 2, "result": { "rateLimits": {
            "primary": { "usedPercent": 40, "windowDurationMins": 10080, "resetsAt": 1_797_967_800 },
            "secondary": null } } });
        let usage = codex_usage(&answer, 5).unwrap();
        assert_eq!((usage.five, usage.week.map(|w| w.used)), (None, Some(40.0)));
        let refused =
            json!({ "id": 2, "error": { "message": "GET usage failed: 401 Unauthorized" } });
        assert_eq!(codex_usage(&refused, 5), Err("Login Codex dulu: codex login".into()));
        assert!(codex_usage(&json!({ "result": { "rateLimits": {} } }), 5).is_err());
    }

    #[test]
    fn angka_lama_tidak_ditampilkan_setelah_reset() {
        let mut source = Source::new("claude", claude);
        let five = Some(Window { used: 90.0, resets: Some(100) });
        source.take(Ok(Usage { five, week: None, at: 1 }));
        assert_eq!(source.json(99)["five"]["used"], 90.0);
        assert_eq!(source.json(100)["five"], json!({ "used": 0.0, "resets": 100, "over": true }));
        source.take(Err("terlalu lama".into()));
        assert_eq!(source.json(99)["five"]["used"], 90.0);
        assert_eq!(source.json(99)["problem"], "terlalu lama");
        assert!(source.next >= util::now() + FRESH);
    }

    /// Menyalakan program aslinya: `cargo test limit_asli -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn limit_asli() {
        for (name, read) in [("claude", claude as Read), ("codex", codex)] {
            let start = Instant::now();
            println!("{name}: {:?} dalam {:?}", read(0), start.elapsed());
        }
    }
}
