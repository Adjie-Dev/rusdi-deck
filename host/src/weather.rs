//! Cuaca dari Open-Meteo, tanpa akun. Yang dikirim hanya koordinat kota pilihan pengguna.

use crate::{http, hub::Hub, util};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use std::{
    collections::BTreeMap,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};
use tokio::sync::Notify;

pub const KIND: &str = "weather";
const FORECAST: &str = "https://api.open-meteo.com/v1/forecast";
const PLACES: &str = "https://geocoding-api.open-meteo.com/v1/search";
const FRESH: i64 = 15 * 60;
const LOOK: Duration = Duration::from_secs(5);
const HOURS: usize = 24;

/// Kota yang ditampilkan sebuah widget.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Place {
    pub id: String,
    pub name: String,
    pub lat: f64,
    pub lon: f64,
}

#[derive(Default)]
pub struct Weather {
    wake: Notify,
    forced: AtomicBool,
}

impl Weather {
    pub fn look(&self) {
        self.wake.notify_one();
    }

    pub fn refresh(&self) {
        self.forced.store(true, Ordering::Relaxed);
        self.wake.notify_one();
    }
}

pub async fn watch(hub: Arc<Hub>) -> std::io::Result<()> {
    let mut known = Map::new();
    // Kapan tiap kota boleh diambil lagi, dan sudah gagal berapa kali.
    let mut next: BTreeMap<String, (i64, i64)> = BTreeMap::new();
    loop {
        let _ = tokio::time::timeout(LOOK, hub.weather.wake.notified()).await;
        let forced = hub.weather.forced.swap(false, Ordering::Relaxed);
        if !hub.feeds.wanted(KIND) && !hub.uses_prefix("cuaca") {
            continue;
        }
        let places = hub.places();
        if places.is_empty() {
            hub.feed(KIND, json!({}));
            continue;
        }
        known.retain(|id, _| places.iter().any(|p| p.id == *id));
        for place in &places {
            let now = util::now();
            let (due, failures) = next.get(&place.id).copied().unwrap_or_default();
            if !forced && now < due {
                continue;
            }
            let (url, id) = (address(place), place.id.clone());
            let answer = tokio::task::spawn_blocking(move || read(&url))
                .await
                .map_err(|e| e.to_string())
                .and_then(|a| a);
            match answer {
                Ok(mut found) => {
                    found["at"] = now.into();
                    known.insert(id.clone(), found);
                    next.insert(id, (now + FRESH, 0));
                }
                Err(e) => {
                    crate::log!("cuaca {}: {e}", place.name);
                    let old = known.entry(id.clone()).or_insert_with(|| json!({}));
                    old["problem"] = e.into();
                    next.insert(id, (now + 60 * (failures + 1).min(30), failures + 1));
                }
            }
        }
        hub.feed(KIND, json!({ "main": places[0], "places": known }));
        if let Some(first) = places.first().and_then(|p| known.get(&p.id)) {
            publish(&hub, first);
        }
    }
}

fn publish(hub: &Hub, weather: &Value) {
    let now = &weather["now"];
    let soon = weather["hours"].as_array().into_iter().flatten().take(3);
    let rain = soon.filter_map(|h| h["rain"].as_f64()).fold(0.0, f64::max);
    hub.vars.set("cuaca_suhu", now["temp"].clone());
    hub.vars.set("cuaca_terasa", now["feels"].clone());
    hub.vars.set("cuaca_langit", now["text"].clone());
    hub.vars.set("cuaca_hujan", rain.into());
}

fn address(place: &Place) -> String {
    let (lat, lon) = (place.lat.to_string(), place.lon.to_string());
    let hours = (HOURS + 24).to_string();
    let fields = [
        ("latitude", lat.as_str()),
        ("longitude", &lon),
        (
            "current",
            "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,is_day,wind_speed_10m",
        ),
        ("hourly", "temperature_2m,weather_code,precipitation_probability,is_day"),
        (
            "daily",
            "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset",
        ),
        ("timeformat", "unixtime"),
        ("timezone", "auto"),
        ("forecast_days", "7"),
        ("forecast_hours", &hours),
    ];
    format!("{FORECAST}?{}", http::query(&fields))
}

fn read(url: &str) -> Result<Value, String> {
    let reply = http::get(url, &[])?;
    let found = reply.json()?;
    if reply.status != 200 {
        let reason = found["reason"].as_str().unwrap_or("tanpa alasan");
        return Err(format!("Open-Meteo menolak: {reason}"));
    }
    Ok(shape(&found, util::now()))
}

/// Kolom-kolom terpisah dari Open-Meteo dijadikan satu baris per jam dan per hari.
fn shape(found: &Value, now: i64) -> Value {
    let rows = |part: &str| {
        let count = found[part]["time"].as_array().map_or(0, Vec::len);
        let part = part.to_string();
        (0..count).map(move |i| {
            let part = part.clone();
            move |key: &str| found[&part][key][i].clone()
        })
    };
    let current = |key: &str| found["current"][key].clone();
    let hours: Vec<_> = rows("hourly")
        .filter(|row| row("time").as_i64().is_some_and(|at| at + 3600 > now))
        .take(HOURS)
        .map(|row| {
            json!({
                "at": row("time"),
                "temp": row("temperature_2m"),
                "code": row("weather_code"),
                "day": row("is_day") == 1,
                "rain": row("precipitation_probability"),
            })
        })
        .collect();
    let days: Vec<_> = rows("daily")
        .map(|row| {
            json!({
                "at": row("time"),
                "code": row("weather_code"),
                "max": row("temperature_2m_max"),
                "min": row("temperature_2m_min"),
                "rain": row("precipitation_probability_max"),
                "rise": row("sunrise"),
                "set": row("sunset"),
            })
        })
        .collect();
    json!({
        // Jam di kota itu bisa beda dengan jam PC.
        "offset": found["utc_offset_seconds"],
        "now": {
            "temp": current("temperature_2m"),
            "feels": current("apparent_temperature"),
            "humid": current("relative_humidity_2m"),
            "wind": current("wind_speed_10m"),
            "code": current("weather_code"),
            "day": current("is_day") == 1,
            "text": sky(current("weather_code").as_i64().unwrap_or(-1)),
        },
        "hours": hours,
        "days": days,
    })
}

/// Kode cuaca WMO yang dipakai Open-Meteo.
fn sky(code: i64) -> &'static str {
    match code {
        0 => "Cerah",
        1 => "Cerah berawan",
        2 => "Berawan",
        3 => "Mendung",
        45 | 48 => "Berkabut",
        51..=57 => "Gerimis",
        61 => "Hujan ringan",
        63 | 66 | 80 | 81 => "Hujan",
        65 | 67 | 82 => "Hujan lebat",
        71..=77 | 85 | 86 => "Salju",
        95..=99 => "Hujan petir",
        _ => "",
    }
}

/// Mencari kota menurut namanya.
pub fn find(words: &str) -> Result<Value, String> {
    find_at(PLACES, words)
}

fn find_at(site: &str, words: &str) -> Result<Value, String> {
    let fields = [("name", words), ("count", "8"), ("language", "id")];
    let reply = http::get(&format!("{site}?{}", http::query(&fields)), &[])?;
    if reply.status != 200 {
        return Err(format!("pencarian kota gagal, Open-Meteo menjawab {}", reply.status));
    }
    let found = reply.json()?;
    let places = found["results"].as_array().into_iter().flatten().filter_map(|p| {
        let (lat, lon) = (p["latitude"].as_f64()?, p["longitude"].as_f64()?);
        let region: Vec<_> = ["admin2", "admin1", "country"]
            .iter()
            .filter_map(|key| p[*key].as_str())
            .filter(|part| Some(*part) != p["name"].as_str())
            .collect();
        Some(json!({
            "id": format!("{lat:.2},{lon:.2}"),
            "name": p["name"],
            "region": region.join(", "),
            "lat": lat,
            "lon": lon,
        }))
    });
    Ok(places.collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn kolom_dijadikan_baris() {
        let found = json!({
            "utc_offset_seconds": 25200,
            "current": {
                "temperature_2m": 25.4, "apparent_temperature": 29.5, "relative_humidity_2m": 88,
                "weather_code": 3, "is_day": 0, "wind_speed_10m": 10.5,
            },
            "hourly": {
                "time": [1000, 4600, 8200],
                "temperature_2m": [25.0, 26.0, 27.0],
                "weather_code": [3, 61, 95],
                "precipitation_probability": [10, 40, 80],
                "is_day": [0, 1, 1],
            },
            "daily": {
                "time": [0], "weather_code": [95], "temperature_2m_max": [31.2],
                "temperature_2m_min": [24.0], "precipitation_probability_max": [90],
                "sunrise": [500], "sunset": [43000],
            },
        });
        let shaped = shape(&found, 5000);
        assert_eq!(shaped["now"]["text"], "Mendung");
        assert_eq!(shaped["now"]["day"], false);
        // Jam yang sudah lewat dibuang, jam yang sedang berjalan tetap ada.
        assert_eq!(shaped["hours"].as_array().unwrap().len(), 2);
        assert_eq!(
            shaped["hours"][0],
            json!({ "at": 4600, "temp": 26.0, "code": 61, "day": true, "rain": 40 })
        );
        assert_eq!(shaped["days"][0]["max"], 31.2);
        assert_eq!(shape(&json!({}), 0)["hours"], json!([]));
    }

    #[test]
    fn kota_dicari_menurut_nama() {
        let (site, asked) = http::tests::serve(vec![(
            200,
            r#"{"results":[{"name":"Jakarta Pusat","latitude":-6.1818,"longitude":106.8223,
                "country":"Indonesia","admin1":"Jakarta","admin2":"Kotamadya Jakarta Pusat"}]}"#
                .into(),
        )]);
        let found = find_at(&site, "jakarta pusat").unwrap();
        assert_eq!(found[0]["id"], "-6.18,106.82");
        assert_eq!(found[0]["region"], "Kotamadya Jakarta Pusat, Jakarta, Indonesia");
        assert!(asked.join().unwrap()[0].contains("name=jakarta%20pusat"));
        let (site, _asked) = http::tests::serve(vec![(200, "{}".into())]);
        assert_eq!(find_at(&site, "xq").unwrap(), json!([]));
    }

    #[test]
    #[ignore = "butuh internet"]
    fn cuaca_sekarang() {
        let place = Place { id: "x".into(), name: "Jakarta".into(), lat: -6.2, lon: 106.8 };
        let found = read(&address(&place)).unwrap();
        println!("{:#}", found["now"]);
        assert_eq!(found["hours"].as_array().unwrap().len(), HOURS);
        assert_eq!(found["days"].as_array().unwrap().len(), 7);
    }
}
