//! The status strip: states you would otherwise look away to check, one key
//! each on the right half's top row. Every source is optional: when its
//! program or files are missing the slot stays off.
//!
//! | slot | state                               | look          |
//! | ---- | ----------------------------------- | ------------- |
//! | 0    | microphone muted                    | magenta       |
//! | 1    | screencast (blink) or recording     | red           |
//! | 2    | a Homun agent is busy               | amber, pulse  |
//! | 3    | Homun waits for an answer from Cal  | red           |
//! | 4    | a notification arrived recently     | cyan, blink   |

use std::io::BufRead;
use std::io::BufReader;
use std::path::Path;
use std::path::PathBuf;
use std::process::Command;
use std::process::Stdio;
use std::time::Duration;
use std::time::Instant;
use std::time::SystemTime;

use crossbeam_channel::Sender;
use log::info;
use log::warn;

use crate::RETRY;
use crate::Update;
use crate::protocol::Rgb;
use crate::protocol::STATUS_SLOTS;
use crate::protocol::Status;
use crate::protocol::StatusMode;

const POLL: Duration = Duration::from_secs(1);
/// A notification lights its key for this long.
const NOTIFIED_FOR: Duration = Duration::from_secs(60);

const MUTED: Rgb = Rgb([0xff, 0x00, 0x80]);
const RECORDING: Rgb = Rgb([0xff, 0x00, 0x00]);
const BUSY: Rgb = Rgb([0xff, 0xa0, 0x00]);
const WAITING: Rgb = Rgb([0xff, 0x00, 0x00]);
const NOTIFIED: Rgb = Rgb([0x00, 0xc0, 0xff]);

/// The flags the polled sources report; the notification and screencast
/// sources have their own fields in `Signals`.
#[derive(Copy, Clone, Debug, Eq, PartialEq)]
pub enum Flag {
    Muted,
    Recording,
    Busy,
    Waiting,
}

#[derive(Default)]
pub struct Signals {
    pub muted: bool,
    pub recording: bool,
    pub casting: bool,
    pub busy: bool,
    pub waiting: bool,
    pub notified: Option<Instant>,
}

impl Signals {
    pub fn set(
        &mut self,
        flag: Flag,
        on: bool,
    ) {
        match flag {
            Flag::Muted => self.muted = on,
            Flag::Recording => self.recording = on,
            Flag::Busy => self.busy = on,
            Flag::Waiting => self.waiting = on,
        }
    }

    fn notifying(
        &self,
        now: Instant,
    ) -> bool {
        self.notified
            .is_some_and(|at| now.saturating_duration_since(at) < NOTIFIED_FOR)
    }

    pub fn slots(
        &self,
        now: Instant,
    ) -> [Status; STATUS_SLOTS] {
        let status = |on: bool, color, mode| {
            if on {
                Status { color, mode }
            } else {
                Status::default()
            }
        };
        let mut slots = [Status::default(); STATUS_SLOTS];
        slots[0] = status(self.muted, MUTED, StatusMode::Solid);
        slots[1] = if self.casting {
            status(true, RECORDING, StatusMode::Blink)
        } else {
            status(self.recording, RECORDING, StatusMode::Solid)
        };
        slots[2] = status(self.busy, BUSY, StatusMode::Pulse);
        slots[3] = status(self.waiting, WAITING, StatusMode::Solid);
        slots[4] = status(self.notifying(now), NOTIFIED, StatusMode::Blink);
        slots
    }

    pub fn describe(
        &self,
        now: Instant,
    ) -> String {
        let yes = |on| if on { "yes" } else { "no" };
        format!(
            "microphone muted: {}\nscreencast: {}\nrecording: {}\nagent busy: {}\nwaiting on you: {}\nnotification: {}\n",
            yes(self.muted),
            yes(self.casting),
            yes(self.recording),
            yes(self.busy),
            yes(self.waiting),
            yes(self.notifying(now)),
        )
    }
}

/// Sends `flag` whenever `read` says it changed.
fn poll(
    flag: Flag,
    tx: &Sender<Update>,
    mut read: impl FnMut() -> bool,
) {
    let mut last = None;
    loop {
        let now = read();
        if last != Some(now) {
            last = Some(now);
            if tx.send(Update::Flag(flag, now)).is_err() {
                return;
            }
        }
        std::thread::sleep(POLL);
    }
}

/// Whether `wpctl get-volume` reports a muted device.
fn is_muted(text: &str) -> bool {
    text.contains("[MUTED]")
}

/// The default microphone's mute state, through WirePlumber's `wpctl`.
pub fn mic_source(tx: Sender<Update>) {
    poll(Flag::Muted, &tx, || {
        Command::new("wpctl")
            .args(["get-volume", "@DEFAULT_AUDIO_SOURCE@"])
            .output()
            .is_ok_and(|output| is_muted(&String::from_utf8_lossy(&output.stdout)))
    });
}

/// Screen recorders; `comm` holds 15 characters at most.
fn is_recorder(comm: &str) -> bool {
    matches!(
        comm.trim_end(),
        "wf-recorder" | "wl-screenrec" | "gpu-screen-reco"
    )
}

pub fn recording_source(tx: Sender<Update>) {
    poll(Flag::Recording, &tx, || {
        crate::lock::any_process(is_recorder)
    });
}

/// The directory holding Neomoon's `.services`.
fn homun_root() -> Option<PathBuf> {
    std::env::var_os("NEOMOON_ROOT")
        .map(PathBuf::from)
        .or_else(|| Some(PathBuf::from(std::env::var_os("HOME")?).join("claude")))
}

/// Whether the busy counter file (the number of busy agents) is above zero.
fn is_busy(counter: &str) -> bool {
    counter.trim().parse::<u32>().is_ok_and(|busy| busy > 0)
}

/// Whether a request file (`since` and `timeout` in seconds) still waits for
/// an answer at `now` (seconds since the epoch). A file that cannot be read
/// counts as waiting.
fn is_pending(
    request: &str,
    now: u64,
) -> bool {
    let Ok(request) = serde_json::from_str::<serde_json::Value>(request) else {
        return true;
    };
    let number = |key| request.get(key).and_then(serde_json::Value::as_u64);
    match (number("since"), number("timeout")) {
        (Some(since), Some(timeout)) => since + timeout > now,
        _ => true,
    }
}

fn waiting(root: &Path) -> bool {
    let Ok(requests) = std::fs::read_dir(root.join(".services/approve/requests")) else {
        return false;
    };
    let now = SystemTime::now()
        .duration_since(SystemTime::UNIX_EPOCH)
        .map_or(0, |since| since.as_secs());
    requests
        .flatten()
        .filter(|entry| entry.path().extension().is_some_and(|ext| ext == "json"))
        .filter_map(|entry| std::fs::read_to_string(entry.path()).ok())
        .any(|request| is_pending(&request, now))
}

/// Homun's agent counter and pending approvals, when its services directory
/// is visible.
pub fn homun_source(tx: Sender<Update>) {
    let Some(root) = homun_root() else {
        return;
    };
    let busy_tx = tx.clone();
    let busy_root = root.clone();
    std::thread::spawn(move || {
        poll(Flag::Busy, &busy_tx, || {
            std::fs::read_to_string(busy_root.join(".services/manager/busy"))
                .is_ok_and(|counter| is_busy(&counter))
        });
    });
    poll(Flag::Waiting, &tx, || waiting(&root));
}

/// A `busctl monitor` line of a Notify call.
fn is_notify(line: &str) -> bool {
    line.split_whitespace().any(|word| word == "Member=Notify")
}

/// Notifications, whichever daemon shows them: watches the session bus for
/// calls to `org.freedesktop.Notifications.Notify`.
pub fn notification_source(tx: Sender<Update>) {
    loop {
        let child = Command::new("busctl")
            .args([
                "--user",
                "monitor",
                "--match",
                "type='method_call',interface='org.freedesktop.Notifications',member='Notify'",
            ])
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn();
        match child {
            Ok(mut child) => {
                info!("watching notifications");
                let stdout = child.stdout.take().unwrap();
                for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                    if is_notify(&line) && tx.send(Update::Notified(Instant::now())).is_err() {
                        let _ = child.kill();
                        return;
                    }
                }
                let _ = child.wait();
            }
            Err(err) => warn!("cannot run busctl: {err}"),
        }
        std::thread::sleep(RETRY);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_is_muted() {
        assert!(is_muted("Volume: 1.00 [MUTED]\n"));
        assert!(!is_muted("Volume: 0.40\n"));
        assert!(!is_muted(""));
    }

    #[test]
    fn test_is_recorder() {
        assert!(is_recorder("wf-recorder\n"));
        assert!(is_recorder("gpu-screen-reco\n"));
        assert!(!is_recorder("obs\n"));
    }

    #[test]
    fn test_is_busy() {
        assert!(is_busy("6\n"));
        assert!(!is_busy("0\n"));
        assert!(!is_busy(""));
        assert!(!is_busy("many"));
    }

    #[test]
    fn test_is_pending() {
        let request = r#"{"id":"1","since":1000,"timeout":300}"#;
        assert!(is_pending(request, 1299));
        assert!(!is_pending(request, 1300));
        assert!(is_pending("{}", 5000));
        assert!(is_pending("not json", 5000));
    }

    #[test]
    fn test_is_notify() {
        assert!(is_notify(
            "  Sender=:1.5  Destination=org.freedesktop.Notifications  Member=Notify"
        ));
        assert!(!is_notify("  Member=NotificationClosed"));
    }

    #[test]
    fn test_slots() {
        let now = Instant::now();
        assert_eq!(
            Signals::default().slots(now),
            [Status::default(); STATUS_SLOTS]
        );
        let mut signals = Signals::default();
        signals.set(Flag::Recording, true);
        assert_eq!(signals.slots(now)[1].mode, StatusMode::Solid);
        // A screencast takes the slot over from a recording.
        signals.casting = true;
        assert_eq!(signals.slots(now)[1].mode, StatusMode::Blink);
        signals.set(Flag::Waiting, true);
        signals.set(Flag::Busy, true);
        let slots = signals.slots(now);
        assert_eq!(slots[2].mode, StatusMode::Pulse);
        assert_eq!(slots[3].color, WAITING);
        assert_eq!(slots[0], Status::default());
        // A notification lights its key for a minute.
        signals.notified = Some(now);
        assert_eq!(signals.slots(now)[4].mode, StatusMode::Blink);
        assert_eq!(signals.slots(now + NOTIFIED_FOR)[4], Status::default());
    }
}
