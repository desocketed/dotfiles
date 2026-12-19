//! MPRIS players on the session bus.

use anyhow::Context;
use anyhow::Result;
use zbus::Connection;
use zbus::Proxy;
use zbus::fdo::DBusProxy;

use crate::held::Status;

const PREFIX: &str = "org.mpris.MediaPlayer2.";
const PATH: &str = "/org/mpris/MediaPlayer2";
const IFACE: &str = "org.mpris.MediaPlayer2.Player";

async fn player(
    conn: &Connection,
    name: &str,
) -> Result<Proxy<'static>> {
    Ok(Proxy::new(conn, name.to_owned(), PATH, IFACE).await?)
}

async fn status(
    conn: &Connection,
    name: &str,
) -> Result<Status> {
    let status: String = player(conn, name)
        .await?
        .get_property("PlaybackStatus")
        .await?;
    Ok(match status.as_str() {
        "Playing" => Status::Playing,
        "Paused" => Status::Paused,
        _ => Status::Stopped,
    })
}

/// Every MPRIS player on the bus with its playback status. A player that
/// does not answer is skipped.
pub async fn list(conn: &Connection) -> Result<Vec<(String, Status)>> {
    let names = DBusProxy::new(conn).await?.list_names().await?;
    let mut out = Vec::new();
    for name in names.iter().filter(|n| n.starts_with(PREFIX)) {
        match status(conn, name).await {
            Ok(s) => out.push((name.to_string(), s)),
            Err(e) => eprintln!("skipping {name}: {e:#}"),
        }
    }
    Ok(out)
}

pub async fn call(
    conn: &Connection,
    name: &str,
    method: &str,
) -> Result<()> {
    player(conn, name)
        .await?
        .call_method(method, &())
        .await
        .with_context(|| format!("{method} on {name}"))?;
    Ok(())
}
