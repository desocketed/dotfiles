//! Bridges MPRIS to Home Assistant over MQTT: "pause" pauses every playing
//! player and remembers which, "resume" plays exactly those again.

mod held;
mod mpris;

use std::path::Path;
use std::path::PathBuf;
use std::time::Duration;

use anyhow::Context;
use anyhow::Result;
use clap::Parser;
use held::Held;
use rumqttc::AsyncClient;
use rumqttc::Event;
use rumqttc::LastWill;
use rumqttc::MqttOptions;
use rumqttc::Packet;
use rumqttc::QoS;
use serde_json::json;
use zbus::Connection;

#[derive(Parser)]
struct Args {
    #[arg(long)]
    host: String,
    #[arg(long, default_value_t = 1883)]
    port: u16,
    /// File holding `username:password` on one line.
    #[arg(long)]
    credentials_file: Option<PathBuf>,
    /// Name of the device in Home Assistant, also the MQTT client id.
    #[arg(long, default_value = "mpris-ha")]
    id: String,
}

fn credentials(path: &Path) -> Result<(String, String)> {
    let text =
        std::fs::read_to_string(path).with_context(|| format!("reading {}", path.display()))?;
    let (user, pass) = text
        .trim_end_matches('\n')
        .split_once(':')
        .context("credentials file must hold username:password")?;
    Ok((user.to_string(), pass.to_string()))
}

async fn publish_state(
    mqtt: &AsyncClient,
    topic: &str,
    held: &Held,
) -> Result<()> {
    let names = held.names();
    let payload = json!({
        "state": if names.is_empty() { "idle" } else { "paused" },
        "players": names,
    });
    mqtt.publish(topic, QoS::AtLeastOnce, true, payload.to_string())
        .await?;
    Ok(())
}

/// Home Assistant MQTT discovery: a device with a pause and a resume button
/// and a sensor for what is held.
async fn discover(
    mqtt: &AsyncClient,
    id: &str,
    base: &str,
) -> Result<()> {
    let device = json!({ "identifiers": [id], "name": id });
    for (action, name) in [("pause", "Pause media"), ("resume", "Resume media")] {
        let config = json!({
            "name": name,
            "unique_id": format!("{id}_{action}"),
            "command_topic": format!("{base}/command"),
            "payload_press": action,
            "availability_topic": format!("{base}/availability"),
            "device": device,
        });
        mqtt.publish(
            format!("homeassistant/button/{id}/{action}/config"),
            QoS::AtLeastOnce,
            true,
            config.to_string(),
        )
        .await?;
    }
    let sensor = json!({
        "name": "Media held",
        "unique_id": format!("{id}_state"),
        "state_topic": format!("{base}/state"),
        "value_template": "{{ value_json.state }}",
        "json_attributes_topic": format!("{base}/state"),
        "availability_topic": format!("{base}/availability"),
        "device": device,
    });
    mqtt.publish(
        format!("homeassistant/sensor/{id}/state/config"),
        QoS::AtLeastOnce,
        true,
        sensor.to_string(),
    )
    .await?;
    mqtt.publish(
        format!("{base}/availability"),
        QoS::AtLeastOnce,
        true,
        "online",
    )
    .await?;
    Ok(())
}

async fn apply(
    conn: &Connection,
    held: &mut Held,
    command: &str,
) -> Result<()> {
    let players = mpris::list(conn).await?;
    match command {
        "pause" => {
            for name in held.pause(&players) {
                mpris::call(conn, &name, "Pause").await?;
            }
        }
        "resume" => {
            for name in held.resume(&players) {
                mpris::call(conn, &name, "Play").await?;
            }
        }
        other => eprintln!("ignoring unknown command {other:?}"),
    }
    Ok(())
}

#[tokio::main(flavor = "current_thread")]
async fn main() -> Result<()> {
    let args = Args::parse();
    let base = format!("mpris-ha/{}", args.id);
    let conn = Connection::session().await?;

    let mut options = MqttOptions::new(&args.id, &args.host, args.port);
    options.set_keep_alive(Duration::from_secs(30));
    options.set_last_will(LastWill::new(
        format!("{base}/availability"),
        "offline",
        QoS::AtLeastOnce,
        true,
    ));
    if let Some(path) = &args.credentials_file {
        let (user, pass) = credentials(path)?;
        options.set_credentials(user, pass);
    }
    let (mqtt, mut events) = AsyncClient::new(options, 16);
    let mut held = Held::default();
    let command_topic = format!("{base}/command");
    let state_topic = format!("{base}/state");

    loop {
        tokio::select! {
            _ = tokio::signal::ctrl_c() => return Ok(()),
            event = events.poll() => match event {
                Ok(Event::Incoming(Packet::ConnAck(_))) => {
                    mqtt.subscribe(&command_topic, QoS::AtLeastOnce).await?;
                    discover(&mqtt, &args.id, &base).await?;
                    publish_state(&mqtt, &state_topic, &held).await?;
                }
                Ok(Event::Incoming(Packet::Publish(msg)))
                    if msg.topic == command_topic =>
                {
                    let command = String::from_utf8_lossy(&msg.payload);
                    let command = command.trim();
                    if let Err(e) = apply(&conn, &mut held, command).await {
                        eprintln!("{command}: {e:#}");
                    }
                    publish_state(&mqtt, &state_topic, &held).await?;
                }
                Ok(_) => {}
                Err(e) => {
                    // rumqttc reconnects on the next poll
                    eprintln!("mqtt: {e}");
                    tokio::time::sleep(Duration::from_secs(5)).await;
                }
            }
        }
    }
}
