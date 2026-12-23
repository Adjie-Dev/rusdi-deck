mod editor;
mod lan;
mod screen;
pub mod share;

use crate::{
    agenda, automation, backup, brightness, discord, hub::Hub, limits, live, lyrics, studio,
    timers, todo, weather,
};
use axum::body::{Body, Bytes};
use std::{net::IpAddr, sync::Arc};
use tokio::{fs::File, io::AsyncReadExt};

pub const LAN_PORT: u16 = 47800;
pub const EDITOR_PORT: u16 = 47801;
pub const SHARE_PORT: u16 = 47802;

const CHUNK: usize = 64 * 1024;

pub async fn run(hub: Arc<Hub>) -> std::io::Result<()> {
    todo::show(&hub);
    tokio::try_join!(
        lan::serve(hub.clone()),
        editor::serve(hub.clone()),
        share::serve(hub.clone()),
        hub.watch_sounds(),
        hub.watch_system(),
        limits::watch(hub.clone()),
        agenda::watch(hub.clone()),
        discord::watch(hub.clone()),
        studio::watch(hub.clone()),
        live::watch(hub.clone()),
        lyrics::watch(hub.clone()),
        weather::watch(hub.clone()),
        timers::watch(hub.clone()),
        brightness::watch(hub.clone()),
        automation::watch(hub.clone()),
        backup::watch(hub.clone()),
    )?;
    Ok(())
}

/// Sambungan dari luar jaringan rumah langsung ditutup.
fn is_local(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => ip.is_private() || ip.is_loopback() || ip.is_link_local(),
        IpAddr::V6(_) => false,
    }
}

/// Dikirim per potongan supaya berkas besar tidak ikut menambah RAM.
fn file_body(file: File) -> Body {
    Body::from_stream(futures_util::stream::try_unfold(file, |mut file| async move {
        let mut chunk = vec![0; CHUNK];
        let n = file.read(&mut chunk).await?;
        chunk.truncate(n);
        Ok::<_, std::io::Error>((n > 0).then(|| (Bytes::from(chunk), file)))
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hanya_jaringan_lokal() {
        assert!(is_local("192.168.18.2".parse().unwrap()));
        assert!(is_local("10.0.0.5".parse().unwrap()));
        assert!(!is_local("8.8.8.8".parse().unwrap()));
        assert!(!is_local("2001:db8::1".parse().unwrap()));
    }
}
