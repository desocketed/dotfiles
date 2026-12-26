//! What the screen shows, read afresh for every picture. All of it only looks: a tmux session is read with
//! capture-pane, not attached to, so watching it can neither type into it nor change its size.
use std::{fs, process::Command};

#[derive(Debug)]
pub struct State {
    pub uptime_secs: u64,
    /// The tunnel's service runs; whether anyone can reach it also takes a network
    pub tunnel: bool,
    /// Logins that came in through the tunnel
    pub visitors: usize,
    pub links: Vec<Link>,
    pub disks: Vec<Disk>,
    pub sessions: Vec<Session>,
    /// Bytes of memory in use, and all of it
    pub memory: (u64, u64),
}

#[derive(Debug)]
pub struct Link {
    pub name: String,
    pub up: bool,
    /// IPv4 only: a machine has too many of the others to show
    pub addresses: Vec<String>,
}

#[derive(Debug, Default)]
pub struct Disk {
    pub name: String,
    pub model: String,
    pub serial: String,
    pub bytes: u64,
    pub parts: Vec<Part>,
}

#[derive(Debug, Default)]
pub struct Part {
    pub name: String,
    /// Its first byte on the disk
    pub start: u64,
    pub bytes: u64,
    pub fs: String,
    pub label: String,
    pub mount: String,
}

#[derive(Debug)]
pub struct Session {
    pub name: String,
    pub command: String,
    pub watched: bool,
    /// The visible lines of its active pane, with their colours as escape codes
    pub lines: Vec<String>,
}

impl State {
    pub fn read() -> Self {
        State {
            uptime_secs: fs::read_to_string("/proc/uptime")
                .ok()
                .and_then(|s| s.split('.').next()?.parse().ok())
                .unwrap_or(0),
            tunnel: run("systemctl", &["is-active", "call-home"]).trim() == "active",
            visitors: run(
                "ss",
                &[
                    "-Htn",
                    "state",
                    "established",
                    "sport",
                    "=",
                    ":22",
                    "and",
                    "src",
                    "127.0.0.1",
                ],
            )
            .lines()
            .count(),
            links: links(),
            disks: disks(&run(
                "lsblk",
                &[
                    "--pairs",
                    "--bytes",
                    "--output",
                    "NAME,TYPE,SIZE,START,FSTYPE,LABEL,MOUNTPOINT,MODEL,SERIAL",
                ],
            )),
            sessions: sessions(),
            memory: memory(&fs::read_to_string("/proc/meminfo").unwrap_or_default()),
        }
    }
}

/// The output of a program, empty when it is missing or fails: a part of the screen then stays blank.
fn run(program: &str, args: &[&str]) -> String {
    let out = Command::new(program).args(args).output();
    out.ok()
        .filter(|o| o.status.success() || !o.stdout.is_empty())
        .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
        .unwrap_or_default()
}

fn memory(meminfo: &str) -> (u64, u64) {
    let of = |key: &str| {
        let line = meminfo.lines().find(|l| l.starts_with(key));
        line.and_then(|l| l.split_whitespace().nth(1)?.parse::<u64>().ok())
            .unwrap_or(0)
            * 1024
    };
    let total = of("MemTotal:");
    (total.saturating_sub(of("MemAvailable:")), total)
}

fn links() -> Vec<Link> {
    // name state address...
    run("ip", &["-brief", "address"])
        .lines()
        .filter_map(|line| {
            let mut words = line.split_whitespace();
            let name = words.next()?.split('@').next()?.to_string();
            let up = words.next()? != "DOWN";
            let addresses = words
                .filter(|a| a.contains('/') && !a.contains(':'))
                .map(|a| a.split('/').next().unwrap().to_string())
                .collect();
            (name != "lo").then_some(Link {
                name,
                up,
                addresses,
            })
        })
        .collect()
}

fn disks(lsblk: &str) -> Vec<Disk> {
    let mut disks: Vec<Disk> = Vec::new();
    for line in lsblk.lines() {
        // KEY="value" KEY="value" ...
        let fields: Vec<&str> = line.split('"').collect();
        let get = |key: &str| {
            fields
                .chunks(2)
                .find(|kv| kv[0].trim().trim_end_matches('=') == key)
                .and_then(|kv| kv.get(1))
                .unwrap_or(&"")
                .trim()
                .to_string()
        };
        match get("TYPE").as_str() {
            // zram is memory
            "disk" if !get("NAME").starts_with("zram") => disks.push(Disk {
                name: get("NAME"),
                model: get("MODEL"),
                serial: get("SERIAL"),
                bytes: get("SIZE").parse().unwrap_or(0),
                parts: vec![],
            }),
            "part" => {
                if let Some(disk) = disks.last_mut() {
                    disk.parts.push(Part {
                        name: get("NAME"),
                        // Counted in sectors of 512 bytes, whatever the disk's own are
                        start: get("START").parse().unwrap_or(0) * 512,
                        bytes: get("SIZE").parse().unwrap_or(0),
                        fs: get("FSTYPE"),
                        label: get("LABEL"),
                        mount: get("MOUNTPOINT"),
                    });
                }
            }
            _ => {}
        }
    }
    disks
}

fn sessions() -> Vec<Session> {
    run(
        "tmux",
        &[
            "-u",
            "list-sessions",
            "-F",
            "#{session_name}\t#{pane_current_command}\t#{session_attached}",
        ],
    )
    .lines()
    .filter_map(|line| {
        let mut fields = line.split('\t');
        let (name, command, attached) = (
            fields.next()?.to_string(),
            fields.next()?.to_string(),
            fields.next()?,
        );
        let lines = run(
            "tmux",
            &["-u", "capture-pane", "-p", "-e", "-t", &format!("={name}:")],
        )
        .trim_end()
        .lines()
        .map(String::from)
        .collect();
        Some(Session {
            watched: attached != "0",
            name,
            command,
            lines,
        })
    })
    .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn partitions_belong_to_the_disk_above_them() {
        let d = disks(
            "NAME=\"nvme0n1\" TYPE=\"disk\" SIZE=\"4000\" FSTYPE=\"\" LABEL=\"\" MOUNTPOINT=\"\" MODEL=\"Some 990 \" SERIAL=\"S1\"\n\
            NAME=\"nvme0n1p1\" TYPE=\"part\" SIZE=\"1000\" START=\"2048\" FSTYPE=\"vfat\" LABEL=\"BOOT\" MOUNTPOINT=\"/mnt/boot\" MODEL=\"\" SERIAL=\"\"\n\
            NAME=\"loop0\" TYPE=\"loop\" SIZE=\"517\" FSTYPE=\"squashfs\" LABEL=\"\" MOUNTPOINT=\"\" MODEL=\"\" SERIAL=\"\"",
        );
        assert_eq!(d.len(), 1);
        assert_eq!(
            (d[0].model.as_str(), d[0].serial.as_str()),
            ("Some 990", "S1")
        );
        assert_eq!(
            (d[0].parts[0].label.as_str(), d[0].parts[0].mount.as_str()),
            ("BOOT", "/mnt/boot")
        );
        assert_eq!((d[0].bytes, d[0].parts[0].start), (4000, 2048 * 512));
        assert_eq!(d[0].parts.len(), 1);
    }
}
