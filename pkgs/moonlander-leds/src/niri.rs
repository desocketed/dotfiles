//! Workspace state from `niri msg --json event-stream`.
//!
//! The 8 keys are Niri's 8 named workspaces Q W E R A S D F (the names in
//! modules/wm/niri/workspaces.kdl), in key order. Unnamed workspaces and other
//! names are ignored.

use std::collections::HashMap;

use serde::Deserialize;

use crate::protocol::Slot;
use crate::protocol::WORKSPACE_COUNT;
use crate::protocol::WorkspaceState;

pub const NAMES: [&str; WORKSPACE_COUNT] = ["Q", "W", "E", "R", "A", "S", "D", "F"];

#[derive(Deserialize, Debug)]
pub struct Workspace {
    pub id: u64,
    pub name: Option<String>,
    pub output: Option<String>,
    pub is_urgent: bool,
    pub is_active: bool,
    pub is_focused: bool,
}

#[derive(Deserialize, Debug)]
pub struct Window {
    pub id: u64,
    pub workspace_id: Option<u64>,
}

/// A screencast (niri-ipc `Cast`); one that is paused does not count as sharing.
#[derive(Deserialize, Debug)]
pub struct Cast {
    pub stream_id: u64,
    pub is_active: bool,
}

#[derive(Deserialize, Debug)]
pub enum Event {
    CastsChanged { casts: Vec<Cast> },
    CastStartedOrChanged { cast: Cast },
    CastStopped { stream_id: u64 },
    WorkspacesChanged { workspaces: Vec<Workspace> },
    WorkspaceActivated { id: u64, focused: bool },
    WorkspaceUrgencyChanged { id: u64, urgent: bool },
    WindowsChanged { windows: Vec<Window> },
    WindowOpenedOrChanged { window: Window },
    WindowClosed { id: u64 },
}

/// None for events we do not track (serde's `other` only covers unit variants).
pub fn parse(line: &str) -> Option<Event> {
    serde_json::from_str(line).ok()
}

#[derive(Default)]
pub struct Tracker {
    workspaces: HashMap<u64, Workspace>,
    windows: HashMap<u64, Option<u64>>,
    focused: Option<u64>,
    /// Whether each screencast, by stream ID, is streaming frames.
    casts: HashMap<u64, bool>,
}

impl Tracker {
    /// Whether a screencast is streaming frames.
    pub fn casting(&self) -> bool {
        self.casts.values().any(|&active| active)
    }

    pub fn apply(
        &mut self,
        event: Event,
    ) {
        match event {
            Event::CastsChanged { casts } => {
                self.casts = casts
                    .into_iter()
                    .map(|cast| (cast.stream_id, cast.is_active))
                    .collect();
            }
            Event::CastStartedOrChanged { cast } => {
                self.casts.insert(cast.stream_id, cast.is_active);
            }
            Event::CastStopped { stream_id } => {
                self.casts.remove(&stream_id);
            }
            Event::WorkspacesChanged { workspaces } => {
                self.focused = workspaces.iter().find(|ws| ws.is_focused).map(|ws| ws.id);
                self.workspaces = workspaces.into_iter().map(|ws| (ws.id, ws)).collect();
            }
            Event::WorkspaceActivated { id, focused } => {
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
                if focused {
                    self.focused = Some(id);
                }
            }
            Event::WorkspaceUrgencyChanged { id, urgent } => {
                if let Some(ws) = self.workspaces.get_mut(&id) {
                    ws.is_urgent = urgent;
                }
            }
            Event::WindowsChanged { windows } => {
                self.windows.clear();
                for window in windows {
                    self.add_window(window);
                }
            }
            Event::WindowOpenedOrChanged { window } => self.add_window(window),
            Event::WindowClosed { id } => {
                self.windows.remove(&id);
            }
        }
    }

    fn add_window(
        &mut self,
        window: Window,
    ) {
        self.windows.insert(window.id, window.workspace_id);
    }

    pub fn states(&self) -> [Slot; WORKSPACE_COUNT] {
        let focused_output = self
            .focused
            .and_then(|id| self.workspaces.get(&id))
            .map(|ws| &ws.output);
        let mut states = [Slot {
            state: WorkspaceState::Empty,
            dim: false,
        }; WORKSPACE_COUNT];
        for ws in self.workspaces.values() {
            let Some(name) = &ws.name else {
                continue;
            };
            let Some(key) = NAMES.iter().position(|n| n.eq_ignore_ascii_case(name)) else {
                continue;
            };
            let state = if ws.is_urgent {
                WorkspaceState::Urgent
            } else if self.focused == Some(ws.id) {
                WorkspaceState::Focused
            } else if ws.is_active {
                WorkspaceState::Visible
            } else if self.windows.values().any(|w| *w == Some(ws.id)) {
                WorkspaceState::Occupied
            } else {
                WorkspaceState::Empty
            };
            let dim = focused_output.is_some_and(|output| *output != ws.output);
            states[key] = Slot { state, dim };
        }
        states
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn replay(stream: &str) -> Tracker {
        let mut tracker = Tracker::default();
        for line in stream.lines() {
            if let Some(event) = parse(line) {
                tracker.apply(event);
            }
        }
        tracker
    }

    #[test]
    fn test_casts() {
        let mut tracker = Tracker::default();
        let casts =
            |json: &str| parse(&format!(r#"{{"CastsChanged":{{"casts":{json}}}}}"#)).unwrap();
        let cast = |active| {
            format!(
                r#"[{{"stream_id":1,"session_id":1,"kind":"PipeWire","target":{{"Output":{{"name":"DP-1"}}}},"is_dynamic_target":false,"is_active":{active},"pid":null,"pw_node_id":42}}]"#
            )
        };
        tracker.apply(casts(&cast(true)));
        assert!(tracker.casting());
        tracker.apply(casts(&cast(false)));
        assert!(!tracker.casting());
        tracker.apply(casts(&cast(true)));
        tracker.apply(casts("[]"));
        assert!(!tracker.casting());
        // Started and stopped one at a time, as niri sends them after the first list
        let one = cast(true);
        let one = one.trim_start_matches('[').trim_end_matches(']');
        tracker.apply(parse(&format!(r#"{{"CastStartedOrChanged":{{"cast":{one}}}}}"#)).unwrap());
        assert!(tracker.casting());
        tracker.apply(parse(r#"{"CastStopped":{"stream_id":1}}"#).unwrap());
        assert!(!tracker.casting());
    }

    #[test]
    fn test_event_stream_fixture() {
        use WorkspaceState::*;
        let slot = |state, dim| Slot { state, dim };
        let tracker = replay(include_str!("../tests/fixtures/event-stream.jsonl"));
        // Q focused (has a window), W occupied, E urgent, R empty,
        // A visible (active on DP-2, window closed), S..F absent; the unnamed workspace is ignored.
        // Everything on DP-2 (unfocused display) is dimmed.
        assert_eq!(
            tracker.states(),
            [
                slot(Focused, false),
                slot(Occupied, false),
                slot(Urgent, false),
                slot(Empty, false),
                slot(Visible, true),
                slot(Empty, false),
                slot(Empty, false),
                slot(Empty, false),
            ]
        );
    }
}
