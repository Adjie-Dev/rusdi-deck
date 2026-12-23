use super::{SHARE_PORT, file_body, is_local};
use crate::{discovery, hub::Hub};
use axum::{
    Router,
    extract::{ConnectInfo, Request},
    http::{StatusCode, header},
    middleware::{self, Next},
    response::{IntoResponse, Response},
    routing::get,
};
use std::{
    net::{Ipv4Addr, SocketAddr},
    path::PathBuf,
    sync::Arc,
    time::Duration,
};
use tokio::{fs::File, net::TcpListener, time::timeout};

const OPEN_FOR: Duration = Duration::from_secs(600);

/// Membagikan APK ke HP di WiFi yang sama. Baru terbuka saat diminta dari tray.
pub async fn serve(hub: Arc<Hub>) -> std::io::Result<()> {
    loop {
        hub.share.notified().await;
        let listener = match TcpListener::bind((Ipv4Addr::UNSPECIFIED, SHARE_PORT)).await {
            Ok(listener) => listener,
            Err(e) => {
                crate::log!("berbagi aplikasi gagal: {e}");
                continue;
            }
        };
        let app = Router::new()
            .route("/", get(apk))
            .layer(middleware::from_fn(local_only))
            .into_make_service_with_connect_info::<SocketAddr>();
        crate::log!("berbagi aplikasi dibuka");
        let _ = timeout(OPEN_FOR, async { axum::serve(listener, app).await }).await;
        crate::log!("berbagi aplikasi ditutup");
    }
}

/// Membuka unduhan dan mengembalikan alamatnya.
pub fn open(hub: &Hub) -> Result<String, String> {
    if apk_path().is_none() {
        return Err("Berkas rusdi-deck.apk tidak ada di folder program.".into());
    }
    let lans = discovery::lan_addresses();
    let lan = lans.first().ok_or("PC belum tersambung ke jaringan.")?;
    hub.share.notify_one();
    Ok(format!("http://{}:{SHARE_PORT}", lan.address))
}

fn apk_path() -> Option<PathBuf> {
    let path = std::env::current_exe().ok()?.parent()?.join("rusdi-deck.apk");
    path.is_file().then_some(path)
}

async fn local_only(
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    request: Request,
    next: Next,
) -> Response {
    if is_local(peer.ip()) {
        next.run(request).await
    } else {
        StatusCode::FORBIDDEN.into_response()
    }
}

async fn apk() -> Response {
    let Some(path) = apk_path() else { return StatusCode::NOT_FOUND.into_response() };
    let Ok(file) = File::open(path).await else { return StatusCode::NOT_FOUND.into_response() };
    let size = file.metadata().await.map(|m| m.len()).unwrap_or_default();
    let headers = [
        (header::CONTENT_TYPE, "application/vnd.android.package-archive".to_string()),
        (header::CONTENT_DISPOSITION, "attachment; filename=\"rusdi-deck.apk\"".to_string()),
        (header::CONTENT_LENGTH, size.to_string()),
    ];
    (headers, file_body(file)).into_response()
}
