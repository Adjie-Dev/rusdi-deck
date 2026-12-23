//! Permintaan HTTP dan WebSocket buatan sendiri.

use crate::http::{self, Socket};
use serde_json::Value;
use std::time::Duration;

const WAIT: Duration = Duration::from_secs(10);

/// `headers` berisi satu header tiap baris, misalnya `Authorization: Bearer ...`.
pub fn request(method: &str, url: &str, headers: &str, body: &str) -> Result<String, String> {
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return Err("alamatnya diawali http:// atau https://".into());
    }
    let method = if method.is_empty() { "GET" } else { method };
    let mut lines: Vec<(&str, &str)> = headers
        .lines()
        .filter(|line| !line.trim().is_empty())
        .map(|line| {
            let (name, value) =
                line.split_once(':').ok_or_else(|| format!("header '{line}' tanpa titik dua"))?;
            Ok((name.trim(), value.trim()))
        })
        .collect::<Result<_, String>>()?;
    let typed = lines.iter().any(|(name, _)| name.eq_ignore_ascii_case("content-type"));
    if !typed && !body.is_empty() {
        let json = serde_json::from_str::<Value>(body).is_ok();
        lines.push((
            "Content-Type",
            if json { "application/json" } else { "text/plain; charset=utf-8" },
        ));
    }
    let reply = http::send(method, url, &lines, body.as_bytes())?;
    let text = String::from_utf8_lossy(&reply.body).into_owned();
    match reply.status {
        200..=299 => Ok(text),
        status => {
            let start: String = text.trim().chars().take(120).collect();
            Err(format!("server menjawab {status} {start}").trim_end().into())
        }
    }
}

/// Bagian jawaban JSON, misalnya `data.0.suhu`. Tanpa jalur berarti seluruh jawabannya.
pub fn pick(text: &str, path: &str) -> Result<Value, String> {
    let path = path.trim();
    if path.is_empty() {
        return Ok(text.trim().into());
    }
    let whole: Value = serde_json::from_str(text).map_err(|_| "jawabannya bukan JSON")?;
    let found = path.split('.').try_fold(&whole, |at, key| match at {
        Value::Array(all) => all.get(key.parse::<usize>().ok()?),
        _ => at.get(key),
    });
    found.cloned().ok_or_else(|| format!("{path} tidak ada di jawabannya"))
}

/// Mengirim satu pesan. Kalau `answer`, menunggu satu jawaban.
pub fn socket(url: &str, text: &str, answer: bool) -> Result<Option<String>, String> {
    let socket = Socket::open(url, &[], WAIT)?;
    if !text.is_empty() {
        socket.send(text)?;
    }
    answer.then(|| socket.receive()).transpose()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::tests::{echo, serve};
    use serde_json::json;

    #[test]
    fn permintaan_dan_bagian_jawabannya() {
        let answer = json!({ "data": [{ "suhu": 31 }], "nama": "Kamar" }).to_string();
        let (url, server) = serve(vec![(200, answer.clone()), (404, "tidak ada".into())]);
        let text = request("POST", &url, "X-Kunci: abc\n\n", r#"{"a":1}"#).unwrap();
        assert_eq!(pick(&text, "data.0.suhu"), Ok(json!(31)));
        assert_eq!(pick(&text, "nama"), Ok(json!("Kamar")));
        assert_eq!(pick("  42\n", ""), Ok(json!("42")));
        assert!(pick(&text, "data.5.suhu").unwrap_err().contains("tidak ada"));
        assert_eq!(request("", &url, "", ""), Err("server menjawab 404 tidak ada".into()));
        let seen = server.join().unwrap();
        assert!(seen[0].starts_with("POST ") && seen[0].contains("X-Kunci: abc"));
        assert!(seen[0].contains("application/json"));
        assert!(request("GET", "file:///c:/x", "", "").is_err());
        assert!(request("GET", "http://127.0.0.1", "tanpa titik dua", "").is_err());
    }

    #[test]
    fn websocket_dengan_jawaban() {
        assert_eq!(socket(&echo(vec![]), "halo", true), Ok(Some("halo".into())));
        assert_eq!(socket(&echo(vec![]), "halo", false), Ok(None));
        assert!(socket("http://127.0.0.1", "x", false).is_err());
    }
}
