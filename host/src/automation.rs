//! Aksi yang berjalan sendiri: menurut jam, nilai, HP, program yang dipakai, atau kalender.

use crate::{
    actions::{self, Origin, compare},
    agenda,
    deck::{Automation, Deck, When},
    desktop,
    hub::Hub,
    util,
};
use serde_json::{Value, json};
use std::{
    collections::{BTreeSet, HashMap, HashSet},
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::{sync::mpsc::unbounded_channel, task::JoinHandle};

const LOOK: Duration = Duration::from_millis(250);
const LIST_APPS: Duration = Duration::from_secs(3);
/// Program harus dipakai selama ini dulu, supaya sekadar lewat dengan Alt+Tab tidak dihitung.
const SETTLED: Duration = Duration::from_millis(600);
const OFTEN: Duration = Duration::from_secs(10);
const MOST: usize = 20;
const PAUSE: Duration = Duration::from_secs(60);

/// Keadaan PC saat dilihat, dipisah dari pengecekannya supaya mudah diuji.
#[derive(Default)]
struct Now {
    /// Senin = 1 sampai Minggu = 7.
    day: u8,
    clock: String,
    unix: i64,
    phones: usize,
    app: Option<String>,
    running: Option<Arc<HashSet<String>>>,
    agenda: Value,
}

/// Yang diingat dari satu automation di antara dua pengecekan.
struct Memory {
    when: When,
    armed: Option<bool>,
    value: Option<Value>,
    since: Instant,
    clock: String,
    told: HashSet<String>,
    runs: Vec<Instant>,
    paused: Option<Instant>,
    work: Option<JoinHandle<()>>,
}

impl Memory {
    fn new(when: When, at: Instant) -> Self {
        Self {
            when,
            armed: None,
            value: None,
            since: at,
            clock: String::new(),
            told: HashSet::new(),
            runs: Vec::new(),
            paused: None,
            work: None,
        }
    }

    /// `true` tepat saat syaratnya baru terpenuhi. Keadaan saat pertama dilihat tidak dihitung.
    fn begins(&mut self, met: bool) -> bool {
        self.armed.replace(met) == Some(false) && met
    }

    fn due(&mut self, now: &Now, at: Instant, var: &dyn Fn(&str) -> Value) -> bool {
        match self.when.clone() {
            When::Start => self.armed.replace(true).is_none(),
            When::Time { at: wanted, days } => {
                let new = self.clock != now.clock;
                let first = self.clock.is_empty();
                self.clock.clone_from(&now.clock);
                let today = days.is_empty() || days.contains(&now.day);
                new && !first && today && wanted == now.clock
            }
            When::Every { minutes } => {
                let gap = Duration::from_secs_f64(minutes.clamp(0.05, 10_080.0) * 60.0);
                let due = at.duration_since(self.since) >= gap;
                if due {
                    self.since = at;
                }
                due
            }
            When::Var { var: name, is, value } => {
                let met = compare(&var(&name), &is, &value).unwrap_or(false);
                self.begins(met)
            }
            When::Change { var: name } => {
                let new = var(&name);
                let old = self.value.replace(new.clone());
                old.is_some_and(|old| old != new && !old.is_null())
            }
            When::Phone { on } => self.begins((now.phones > 0) == on),
            When::App { name, state } => {
                let name = name.to_lowercase();
                let met = match state.as_str() {
                    "open" | "close" => {
                        let Some(running) = &now.running else { return false };
                        running.contains(&name) == (state == "open")
                    }
                    _ => now.app.as_ref().is_some_and(|app| app.to_lowercase() == name),
                };
                self.begins(met)
            }
            When::Event { minutes } => {
                let events = now.agenda["events"].as_array().into_iter().flatten();
                let mut due = false;
                for event in events.filter(|e| e["day"].is_null()) {
                    let (Some(id), Some(start)) = (event["id"].as_str(), event["start"].as_i64())
                    else {
                        continue;
                    };
                    let ring = start - minutes * 60;
                    // Yang sudah lama lewat, misalnya karena PC tidur, tidak disusulkan.
                    if (ring..ring + 120).contains(&now.unix) {
                        due |= self.told.insert(format!("{id}/{start}"));
                    }
                }
                due
            }
            When::Unknown => false,
        }
    }

    /// Dua automation bisa saling memicu tanpa henti. Yang terlalu sering dijeda dulu.
    fn allowed(&mut self, at: Instant) -> Result<bool, ()> {
        if self.paused.is_some_and(|since| at.duration_since(since) < PAUSE) {
            return Ok(false);
        }
        self.paused = None;
        self.runs.retain(|run| at.duration_since(*run) < OFTEN);
        if self.runs.len() >= MOST {
            self.runs.clear();
            self.paused = Some(at);
            return Err(());
        }
        self.runs.push(at);
        Ok(true)
    }
}

/// Bagian deck yang bisa jalan atau berpindah sendiri.
#[derive(Default)]
pub struct Automatic {
    active: Vec<Automation>,
    /// Profil dan program yang memunculkannya.
    follows: Vec<(String, Vec<String>)>,
}

impl Automatic {
    pub fn of(deck: &Deck) -> Self {
        let follows = deck.profiles.iter().filter(|p| !p.apps.is_empty());
        Self {
            active: deck.automations.iter().filter(|a| !a.off).cloned().collect(),
            follows: follows.map(|p| (p.id.clone(), p.apps.clone())).collect(),
        }
    }

    /// Nilai yang harus tetap diukur walau tidak ada HP atau jendela yang terbuka.
    pub fn vars(&self) -> BTreeSet<String> {
        let awaited = self.active.iter().filter_map(|a| match &a.when {
            When::Var { var, .. } | When::Change { var } => Some(var.clone()),
            When::Event { .. } => Some("acara_lagi".into()),
            _ => None,
        });
        awaited.collect()
    }

    fn profile_for(&self, app: &str) -> Option<String> {
        let uses =
            |(_, apps): &&(String, Vec<String>)| apps.iter().any(|a| a.eq_ignore_ascii_case(app));
        self.follows.iter().find(uses).map(|(id, _)| id.clone())
    }

    fn any_app(&self, states: &[&str]) -> bool {
        self.active
            .iter()
            .any(|a| matches!(&a.when, When::App { state, .. } if states.contains(&state.as_str())))
    }
}

pub async fn watch(hub: Arc<Hub>) -> std::io::Result<()> {
    // Aksi yang jalan sendiri tidak punya HP asal, jadi pesannya ke semua layar.
    let (everyone, mut messages) = unbounded_channel::<Value>();
    let sender = hub.clone();
    tokio::spawn(async move {
        while let Some(mut message) = messages.recv().await {
            message["auto"] = true.into();
            sender.broadcast(message);
        }
    });
    let origin = Origin { hub: hub.clone(), phone: everyone, depth: 0 };

    let mut memories = HashMap::<String, Memory>::new();
    let mut listed: Option<Instant> = None;
    let mut running = None;
    let mut candidate: Option<(String, Instant)> = None;
    let mut app: Option<String> = None;
    let (mut showing, mut phones) = (None::<String>, 0);
    let mut tick = tokio::time::interval(LOOK);
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        tick.tick().await;
        let automatic = hub.automatic();
        let at = Instant::now();
        memories.retain(|id, _| automatic.active.iter().any(|a| a.id == *id));

        let follows = !automatic.follows.is_empty();
        if follows || automatic.any_app(&["focus"]) || hub.uses("aplikasi") {
            let seen = desktop::active().filter(|a| !desktop::OWN.contains(&a.as_str()));
            if let Some(name) = seen {
                match &candidate {
                    Some((old, since)) if *old == name => {
                        if at.duration_since(*since) >= SETTLED && app.as_ref() != Some(&name) {
                            hub.vars.set("aplikasi", name.clone().into());
                            app = Some(name);
                        }
                    }
                    _ => candidate = Some((name, at)),
                }
            }
        }
        if automatic.any_app(&["open", "close"])
            && listed.is_none_or(|l| at.duration_since(l) >= LIST_APPS)
        {
            listed = Some(at);
            running = Some(Arc::new(desktop::running().into_iter().collect()));
        }

        let connected = hub.phones();
        let wanted = app.as_deref().and_then(|a| automatic.profile_for(a));
        if wanted != showing || (wanted.is_some() && connected > phones) {
            let go = match &wanted {
                Some(id) => json!({ "t": "go", "profile": id }),
                None => json!({ "t": "go", "back": true }),
            };
            let _ = origin.phone.send(go);
            showing = wanted;
        }
        phones = connected;

        if automatic.active.is_empty() {
            continue;
        }
        let (day, clock) = util::local_clock();
        let now = Now {
            day,
            clock,
            unix: util::now(),
            phones,
            app: app.clone(),
            running: running.clone(),
            agenda: hub.feeds.get(agenda::KIND),
        };
        for automation in &automatic.active {
            let memory = memories
                .entry(automation.id.clone())
                .or_insert_with(|| Memory::new(automation.when.clone(), at));
            if memory.when != automation.when {
                *memory = Memory::new(automation.when.clone(), at);
            }
            if !memory.due(&now, at, &|name| hub.vars.get(name)) {
                continue;
            }
            // Yang masih berjalan diselesaikan dulu, bukan ditumpuk.
            if memory.work.as_ref().is_some_and(|w| !w.is_finished()) {
                continue;
            }
            match memory.allowed(at) {
                Ok(true) => {
                    let steps = actions::run(automation.steps.clone(), origin.clone());
                    memory.work = Some(tokio::spawn(steps));
                }
                Ok(false) => {}
                Err(()) => {
                    let text = format!(
                        "Automation {} berjalan terlalu sering, jadi dijeda 1 menit",
                        automation.name
                    );
                    crate::log!("{text}");
                    let _ = origin.phone.send(json!({ "t": "notice", "text": text }));
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn memory(when: Value, at: Instant) -> Memory {
        Memory::new(serde_json::from_value(when).unwrap(), at)
    }

    fn none(_: &str) -> Value {
        Value::Null
    }

    #[test]
    fn jam_hanya_sekali_dan_menurut_hari() {
        let at = Instant::now();
        let clock = |day, clock: &str| Now { day, clock: clock.into(), ..Now::default() };
        let mut m = memory(json!({ "kind": "time", "at": "07:30", "days": [1, 3] }), at);
        assert!(!m.due(&clock(3, "07:29"), at, &none));
        assert!(m.due(&clock(3, "07:30"), at, &none));
        assert!(!m.due(&clock(3, "07:30"), at, &none));
        assert!(!m.due(&clock(4, "07:29"), at, &none));
        assert!(!m.due(&clock(4, "07:30"), at, &none));
        // Baru dibuat di menit yang sama: tidak langsung jalan.
        let mut new = memory(json!({ "kind": "time", "at": "07:30" }), at);
        assert!(!new.due(&clock(3, "07:30"), at, &none));
    }

    #[test]
    fn nilai_memicu_saat_baru_terpenuhi() {
        let at = Instant::now();
        let now = Now::default();
        let mut m =
            memory(json!({ "kind": "var", "var": "cpu", "is": "above", "value": "90" }), at);
        let results: Vec<_> =
            [95, 50, 91, 99, 20, 92].iter().map(|v| m.due(&now, at, &|_| json!(v))).collect();
        assert_eq!(results, [false, false, true, false, false, true]);
        let mut change = memory(json!({ "kind": "change", "var": "mode" }), at);
        let results: Vec<_> =
            ["a", "a", "b"].iter().map(|v| change.due(&now, at, &|_| json!(v))).collect();
        assert_eq!(results, [false, false, true]);
    }

    #[test]
    fn hp_program_dan_selang_waktu() {
        let at = Instant::now();
        let phones = |phones| Now { phones, ..Now::default() };
        let mut m = memory(json!({ "kind": "phone", "on": true }), at);
        assert!(!m.due(&phones(0), at, &none) && m.due(&phones(1), at, &none));

        let app = |app: &str| Now { app: Some(app.into()), ..Now::default() };
        let mut m = memory(json!({ "kind": "app", "name": "discord", "state": "focus" }), at);
        assert!(!m.due(&app("Code"), at, &none) && m.due(&app("Discord"), at, &none));

        let run = |names: &[&str]| Now {
            running: Some(Arc::new(names.iter().map(|n| n.to_string()).collect())),
            ..Now::default()
        };
        let mut m = memory(json!({ "kind": "app", "name": "OBS64", "state": "close" }), at);
        assert!(!m.due(&run(&["obs64"]), at, &none) && m.due(&run(&["code"]), at, &none));

        let mut m = memory(json!({ "kind": "every", "minutes": 2 }), at);
        assert!(!m.due(&Now::default(), at + Duration::from_secs(119), &none));
        assert!(m.due(&Now::default(), at + Duration::from_secs(120), &none));
        assert!(!m.due(&Now::default(), at + Duration::from_secs(121), &none));
    }

    #[test]
    fn acara_diingatkan_sekali() {
        let at = Instant::now();
        let agenda = json!({ "events": [
            { "id": "a", "start": 10_000 }, { "id": "b", "start": 10_000, "day": "2026-12-23" } ] });
        let now = |unix| Now { unix, agenda: agenda.clone(), ..Now::default() };
        let mut m = memory(json!({ "kind": "event", "minutes": 5 }), at);
        let results: Vec<_> =
            [9_699, 9_700, 9_701, 9_900].iter().map(|t| m.due(&now(*t), at, &none)).collect();
        assert_eq!(results, [false, true, false, false]);
    }

    #[test]
    fn yang_terlalu_sering_dijeda() {
        let at = Instant::now();
        let mut m = memory(json!({ "kind": "start" }), at);
        assert!((0..MOST).all(|_| m.allowed(at) == Ok(true)));
        assert_eq!(m.allowed(at), Err(()));
        assert_eq!(m.allowed(at + Duration::from_secs(30)), Ok(false));
        assert_eq!(m.allowed(at + PAUSE), Ok(true));
    }

    #[test]
    fn profil_mengikuti_program() {
        let deck: Deck = serde_json::from_value(json!({ "profiles": [
            { "id": "a", "name": "Utama", "cols": 5, "rows": 3, "folders": [] },
            { "id": "b", "name": "Game", "cols": 5, "rows": 3, "folders": [], "apps": ["ACValhalla"] },
        ], "automations": [
            { "id": "c", "name": "Panas", "when": { "kind": "var", "var": "cpu", "is": "above", "value": "90" } },
            { "id": "d", "name": "Mati", "off": true, "when": { "kind": "change", "var": "gpu" } },
            { "id": "e", "name": "Dari versi baru", "when": { "kind": "bulan", "fase": 1 } },
        ] }))
        .unwrap();
        let automatic = Automatic::of(&deck);
        assert_eq!(automatic.profile_for("acvalhalla").as_deref(), Some("b"));
        assert_eq!(automatic.profile_for("Code"), None);
        assert_eq!(automatic.vars(), BTreeSet::from(["cpu".to_string()]));
    }

    /// Automation, script, perulangan, dan cabang dijalankan di inti yang sesungguhnya.
    #[tokio::test]
    async fn rangkaian_jalan_sendiri() {
        let store = crate::store::temp_store("otomatis");
        let sounds = store.dir().join("suara");
        store.write("settings.json", &json!({ "sounds_dir": sounds })).unwrap();
        let identity = crate::identity::Identity::load(&store).unwrap();
        let folder = store.dir().to_path_buf();
        let hub = Arc::new(Hub::new(store, identity).unwrap());
        let step = |action: &str, args: Value| json!({ "action": action, "args": args });
        let deck = json!({
            "profiles": [{ "id": "p", "name": "Utama", "cols": 5, "rows": 3, "folders": [
                { "id": "f", "name": "Beranda", "tiles": [] } ] }],
            "scripts": [
                { "id": "naik", "name": "Naikkan skor", "steps": [
                    step("repeat", json!({ "times": 3, "steps": [step("add", json!({ "var": "skor", "by": 2 }))] })),
                ] },
                { "id": "putar", "name": "Memanggil diri sendiri", "steps": [step("script", json!({ "id": "putar" }))] },
            ],
            "automations": [
                { "id": "a", "name": "Mode kerja", "when": { "kind": "change", "var": "mode" }, "steps": [
                    step("script", json!({ "id": "naik" })),
                    step("switch", json!({ "var": "mode", "cases": [
                        { "value": "kerja", "steps": [step("set", json!({ "var": "hasil", "value": "{{mode}} {{skor}}" }))] },
                        { "value": "main", "steps": [step("set", json!({ "var": "hasil", "value": "salah" }))] },
                    ] })),
                    step("while", json!({ "var": "skor", "is": "below", "value": "9", "steps": [
                        step("add", json!({ "var": "skor", "by": 1 })) ] })),
                    step("script", json!({ "id": "putar" })),
                    step("set", json!({ "var": "hasil", "value": "tidak boleh sampai sini" })),
                ] },
            ],
        });
        hub.save_deck(serde_json::from_value(deck).unwrap()).unwrap();
        hub.set_var("mode", json!("santai")).unwrap();
        let mut notices = hub.subscribe();
        tokio::spawn(watch(hub.clone()));
        tokio::time::sleep(LOOK * 2).await;
        assert_eq!(hub.vars.get("skor"), Value::Null);
        hub.set_var("mode", json!("kerja")).unwrap();
        let notice = tokio::time::timeout(Duration::from_secs(5), async {
            loop {
                let message: Value = serde_json::from_str(&notices.recv().await.unwrap()).unwrap();
                if message["t"] == "notice" {
                    break message;
                }
            }
        });
        let notice = notice.await.unwrap();
        assert!(notice["text"].as_str().unwrap().contains("tanpa henti") && notice["auto"] == true);
        assert_eq!((hub.vars.get("skor"), hub.vars.get("hasil")), (json!(9), json!("kerja 6")));
        // HP tidak perlu tahu isi automation dan script.
        assert!(!hub.welcome().contains("Memanggil diri sendiri"));
        let _ = std::fs::remove_dir_all(folder);
    }
}
