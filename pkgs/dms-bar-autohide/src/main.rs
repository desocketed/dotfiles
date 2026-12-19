//! Hides a DMS bar while the active workspace of its output has no windows
//! (OLED burn-in), and shows it again otherwise. Follows Niri's event stream;
//! no polling.
//!
//! Usage: dms-bar-autohide BARS.json, where BARS.json maps an output name to
//! the index of the DMS bar shown on it, e.g. `{"DP-1": 0, "DP-2": 0}`. A bar
//! on several outputs hides only while all of them are empty. Outputs not in
//! the map are left alone.

use std::collections::BTreeMap;
use std::collections::HashMap;
use std::io::BufRead;
use std::io::BufReader;
use std::process::Command;
use std::process::Stdio;

use anyhow::Context;
use anyhow::Result;
use anyhow::bail;
use serde::Deserialize;

#[derive(Deserialize, Debug)]
struct Workspace {
    id: u64,
    output: Option<String>,
    is_active: bool,
}

#[derive(Deserialize, Debug)]
struct Window {
    id: u64,
    workspace_id: Option<u64>,
}

#[derive(Deserialize, Debug)]
enum Event {
    WorkspacesChanged { workspaces: Vec<Workspace> },
    WorkspaceActivated { id: u64 },
    WindowsChanged { windows: Vec<Window> },
    WindowOpenedOrChanged { window: Window },
    WindowClosed { id: u64 },
}

#[derive(Default)]
struct State {
    workspaces: HashMap<u64, Workspace>,
    /// Window ID to its workspace.
    windows: HashMap<u64, Option<u64>>,
    /// Niri's initial window list has arrived (it follows the workspaces).
    windows_known: bool,
}

impl State {
    fn apply(
        &mut self,
        event: Event,
    ) {
        match event {
            Event::WorkspacesChanged { workspaces } => {
                self.workspaces = workspaces.into_iter().map(|ws| (ws.id, ws)).collect();
            }
            Event::WorkspaceActivated { id } => {
                let output = self.workspaces.get(&id).map(|ws| ws.output.clone());
                if let Some(output) = output {
                    for ws in self
                        .workspaces
                        .values_mut()
                        .filter(|ws| ws.output == output)
                    {
                        ws.is_active = ws.id == id;
                    }
                }
            }
            Event::WindowsChanged { windows } => {
                self.windows_known = true;
                self.windows = windows
                    .into_iter()
                    .map(|w| (w.id, w.workspace_id))
                    .collect();
            }
            Event::WindowOpenedOrChanged { window } => {
                self.windows.insert(window.id, window.workspace_id);
            }
            Event::WindowClosed { id } => {
                self.windows.remove(&id);
            }
        }
    }

    /// Whether the bar of `output` should show: its active workspace has a
    /// window. None while Niri has not told us the output's workspaces.
    fn bar_visible(
        &self,
        output: &str,
    ) -> Option<bool> {
        if !self.windows_known {
            return None;
        }
        let active = self
            .workspaces
            .values()
            .find(|ws| ws.is_active && ws.output.as_deref() == Some(output))?;
        Some(self.windows.values().any(|&ws| ws == Some(active.id)))
    }
}

/// Bar index to the outputs it is shown on.
type Bars = BTreeMap<u32, Vec<String>>;

fn bars_of(outputs: BTreeMap<String, u32>) -> Bars {
    let mut bars = Bars::new();
    for (output, bar) in outputs {
        bars.entry(bar).or_default().push(output);
    }
    bars
}

/// Bars to switch: those whose wanted visibility differs from `applied`. A
/// bar shows while any of its known outputs has a window; an output Niri has
/// not told us about (or that is gone) does not count.
fn changes(
    state: &State,
    bars: &Bars,
    applied: &HashMap<u32, bool>,
) -> Vec<(u32, bool)> {
    bars.iter()
        .filter_map(|(&bar, outputs)| {
            let known: Vec<bool> = outputs.iter().filter_map(|o| state.bar_visible(o)).collect();
            let visible = (!known.is_empty()).then(|| known.contains(&true))?;
            (applied.get(&bar) != Some(&visible)).then_some((bar, visible))
        })
        .collect()
}

fn set_visible(
    bar: u32,
    visible: bool,
) -> bool {
    let verb = if visible { "reveal" } else { "hide" };
    Command::new("dms")
        .args(["ipc", "call", "bar", verb, "index", &bar.to_string()])
        .stdout(Stdio::null())
        .status()
        .is_ok_and(|status| status.success())
}

fn main() -> Result<()> {
    let Some(path) = std::env::args().nth(1) else {
        bail!("usage: dms-bar-autohide BARS.json");
    };
    let bars = bars_of(
        serde_json::from_str(
            &std::fs::read_to_string(&path).with_context(|| format!("reading {path}"))?,
        )
        .with_context(|| format!("parsing {path}"))?,
    );

    let mut child = Command::new("niri")
        .args(["msg", "--json", "event-stream"])
        .stdout(Stdio::piped())
        .spawn()
        .context("starting niri msg event-stream")?;
    let stdout = child.stdout.take().context("event-stream stdout")?;
    let mut state = State::default();
    let mut applied = HashMap::new();
    for line in BufReader::new(stdout).lines() {
        let Ok(event) = serde_json::from_str::<Event>(&line?) else {
            continue;
        };
        state.apply(event);
        for (bar, visible) in changes(&state, &bars, &applied) {
            // A failed call (DMS not up yet) is retried on the next event.
            if set_visible(bar, visible) {
                applied.insert(bar, visible);
            } else {
                eprintln!("dms ipc call bar for {bar} failed");
            }
        }
    }
    bail!("niri event-stream ended: {}", child.wait()?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn event(json: &str) -> Event {
        serde_json::from_str(json).unwrap()
    }

    fn workspaces() -> Event {
        event(
            r#"{"WorkspacesChanged":{"workspaces":[
                {"id":1,"output":"DP-1","is_active":true},
                {"id":2,"output":"DP-1","is_active":false},
                {"id":3,"output":"DP-2","is_active":true}]}}"#,
        )
    }

    fn window(
        id: u64,
        ws: u64,
    ) -> Event {
        event(&format!(
            r#"{{"WindowOpenedOrChanged":{{"window":{{"id":{id},"workspace_id":{ws}}}}}}}"#
        ))
    }

    #[test]
    fn test_unknown_until_workspaces_arrive() {
        assert_eq!(State::default().bar_visible("DP-1"), None);
    }

    #[test]
    fn test_startup_sends_every_bar_once_both_lists_arrive() {
        let bars = bars_of(BTreeMap::from([
            ("DP-1".to_string(), 0),
            ("DP-2".to_string(), 1),
        ]));
        let mut state = State::default();
        let applied = HashMap::new();
        state.apply(workspaces());
        // No window list yet: nothing is sent, so no wrong hide.
        assert!(changes(&state, &bars, &applied).is_empty());
        state.apply(event(
            r#"{"WindowsChanged":{"windows":[{"id":10,"workspace_id":3}]}}"#,
        ));
        // Both bars are sent whatever state DMS was left in.
        assert_eq!(
            changes(&state, &bars, &applied),
            vec![(0, false), (1, true)]
        );
    }

    #[test]
    fn test_follows_active_workspace_and_windows() {
        let mut state = State::default();
        state.apply(workspaces());
        state.apply(event(r#"{"WindowsChanged":{"windows":[]}}"#));
        assert_eq!(state.bar_visible("DP-1"), Some(false));
        state.apply(window(10, 2));
        // The window is on the inactive workspace.
        assert_eq!(state.bar_visible("DP-1"), Some(false));
        state.apply(event(r#"{"WorkspaceActivated":{"id":2,"focused":true}}"#));
        assert_eq!(state.bar_visible("DP-1"), Some(true));
        // The other output is untouched.
        assert_eq!(state.bar_visible("DP-2"), Some(false));
        state.apply(event(r#"{"WindowClosed":{"id":10}}"#));
        assert_eq!(state.bar_visible("DP-1"), Some(false));
        // A window moved to another workspace.
        state.apply(window(11, 3));
        state.apply(window(11, 1));
        assert_eq!(state.bar_visible("DP-2"), Some(false));
        // Workspace 1 is not the active one on DP-1 (2 is).
        assert_eq!(state.bar_visible("DP-1"), Some(false));
        state.apply(event(r#"{"WorkspaceActivated":{"id":1,"focused":true}}"#));
        assert_eq!(state.bar_visible("DP-1"), Some(true));
    }

    #[test]
    fn test_changes_only_unapplied_and_mapped() {
        let mut state = State::default();
        state.apply(workspaces());
        state.apply(event(r#"{"WindowsChanged":{"windows":[]}}"#));
        state.apply(window(10, 3));
        let bars = bars_of(BTreeMap::from([("DP-1".to_string(), 0)]));
        let mut applied = HashMap::new();
        assert_eq!(changes(&state, &bars, &applied), vec![(0, false)]);
        applied.insert(0, false);
        assert!(changes(&state, &bars, &applied).is_empty());
    }

    #[test]
    fn test_a_bar_on_two_outputs_hides_only_when_both_are_empty() {
        let mut state = State::default();
        state.apply(workspaces());
        state.apply(event(r#"{"WindowsChanged":{"windows":[]}}"#));
        let bars = bars_of(BTreeMap::from([
            ("DP-1".to_string(), 0),
            ("DP-2".to_string(), 0),
            ("HDMI-1".to_string(), 0),
        ]));
        let mut applied = HashMap::new();
        // Both empty (HDMI-1 is unknown and does not count): hide.
        assert_eq!(changes(&state, &bars, &applied), vec![(0, false)]);
        applied.insert(0, false);
        // A window on DP-2 alone: show.
        state.apply(window(10, 3));
        assert_eq!(changes(&state, &bars, &applied), vec![(0, true)]);
        applied.insert(0, true);
        state.apply(event(r#"{"WindowClosed":{"id":10}}"#));
        assert_eq!(changes(&state, &bars, &applied), vec![(0, false)]);
    }
}
