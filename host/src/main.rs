#![windows_subsystem = "windows"]

mod actions;
mod agenda;
mod apps;
mod assets;
mod audio;
mod automation;
mod autostart;
mod backup;
mod brightness;
mod deck;
mod desktop;
mod devices;
mod discord;
mod discovery;
mod dpapi;
mod editor_app;
mod feeds;
mod google;
mod helper;
mod http;
mod hub;
mod icon;
mod identity;
mod limits;
mod live;
mod log;
mod lyrics;
mod metrics;
mod mixer;
mod music;
mod picture;
mod projects;
mod search;
mod sensors;
mod server;
mod sounds;
mod store;
mod studio;
mod timers;
mod todo;
mod tray;
mod util;
mod vars;
mod weather;

use std::{sync::Arc, time::Duration};
use windows::{
    Win32::{
        Foundation::{ERROR_ALREADY_EXISTS, GetLastError},
        System::Threading::CreateMutexW,
    },
    core::w,
};

fn main() {
    if helper::ran() {
        return;
    }
    let _lock = unsafe { CreateMutexW(None, true, w!("Local\\RusdiDeck")) };
    if unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
        tray::show_running();
        return;
    }
    if let Err(e) = start() {
        log!("berhenti: {e}");
        tray::fatal(&format!("Rusdi Deck tidak bisa jalan.\n\n{e}"));
    }
}

fn start() -> Result<(), Box<dyn std::error::Error>> {
    let store = store::Store::open(store::Store::default_dir())?;
    log::init(store.dir());
    let identity = identity::Identity::load(&store)?;
    let hub = Arc::new(hub::Hub::new(store, identity)?);

    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .max_blocking_threads(8)
        .thread_keep_alive(Duration::from_secs(5))
        .build()?;
    let serving = hub.clone();
    std::thread::Builder::new().name("server".into()).spawn(move || {
        if let Err(e) = runtime.block_on(server::run(serving)) {
            log!("server berhenti: {e}");
            tray::fatal(&format!("Port Rusdi Deck tidak bisa dipakai.\n\n{e}"));
            std::process::exit(1);
        }
    })?;

    let (stop, stopped) = std::sync::mpsc::channel();
    let (name, id) = (hub.host_name.clone(), hub.identity.id.clone());
    let announcing = std::thread::Builder::new()
        .name("mdns".into())
        .spawn(move || discovery::run(name, id, server::LAN_PORT, stopped))?;

    log!("mulai");
    // Dijalankan otomatis saat login memakai --diam, supaya jendela tidak ikut muncul.
    tray::run(hub, !std::env::args().any(|a| a == "--diam"))?;
    drop(stop);
    let _ = announcing.join();
    log!("selesai");
    Ok(())
}
