//! Focus hold for Niri: while a window matching a hold rule is open, focus
//! stays on it. Focus that moves to another window (focus-follows-mouse, a
//! stray click or bind) is moved back with `focus-window`. Focus that leaves
//! all windows (a layer-shell launcher or dialog) is left alone.
//!
//! Usage: focus-hold RULES.json, where RULES.json is a list of
//! `{"app_id": REGEX, "title": REGEX}`, either key optional, both must match
//! (regexes search, as in Niri's window rules).
//!
//! Two guards keep a hold from trapping the user. A rule whose windows open
//! `max_opens` times within `window_secs` stops being enforced for
//! `pause_secs` (defaults 3, 30, 300; all optional rule fields). SIGUSR1
//! toggles a global pause in which nothing is enforced.

use std::io::BufRead;
use std::io::BufReader;
use std::process::Command;
use std::process::Stdio;
use std::sync::mpsc;
use std::thread;
use std::time::Duration;
use std::time::Instant;

use anyhow::Context;
use anyhow::Result;
use anyhow::bail;
use regex::Regex;
use serde::Deserialize;
use signal_hook::consts::SIGUSR1;
use signal_hook::iterator::Signals;

fn default_max_opens() -> usize {
    3
}

fn default_window_secs() -> u64 {
    30
}

fn default_pause_secs() -> u64 {
    300
}

#[derive(Deserialize)]
struct RuleSpec {
    app_id: Option<String>,
    title: Option<String>,
    #[serde(default = "default_max_opens")]
    max_opens: usize,
    #[serde(default = "default_window_secs")]
    window_secs: u64,
    #[serde(default = "default_pause_secs")]
    pause_secs: u64,
}

/// Whether a rule is enforced: armed while counting recent opens, or
/// suspended after a respawn loop until a deadline.
enum Guard {
    Armed { opens: Vec<Instant> },
    Suspended { until: Instant },
}

struct Rule {
    app_id: Option<Regex>,
    title: Option<Regex>,
    max_opens: usize,
    window: Duration,
    pause: Duration,
    guard: Guard,
}

impl Rule {
    fn new(spec: RuleSpec) -> Result<Self> {
        let compile = |re: Option<String>| re.map(|re| Regex::new(&re)).transpose();
        Ok(Self {
            app_id: compile(spec.app_id)?,
            title: compile(spec.title)?,
            max_opens: spec.max_opens,
            window: Duration::from_secs(spec.window_secs),
            pause: Duration::from_secs(spec.pause_secs),
            guard: Guard::Armed { opens: Vec::new() },
        })
    }

    fn matches(
        &self,
        window: &Window,
    ) -> bool {
        let hit = |re: &Option<Regex>, text: &Option<String>| match re {
            Some(re) => text.as_deref().is_some_and(|text| re.is_match(text)),
            None => true,
        };
        hit(&self.app_id, &window.app_id) && hit(&self.title, &window.title)
    }

    /// Whether the rule is enforced at `now`, re-arming it once its pause is over.
    fn enforced(
        &mut self,
        now: Instant,
    ) -> bool {
        if let Guard::Suspended { until } = self.guard {
            if now < until {
                return false;
            }
            self.guard = Guard::Armed { opens: Vec::new() };
        }
        true
    }

    /// Records a window opening; true when this open trips the backoff.
    fn opened(
        &mut self,
        now: Instant,
    ) -> bool {
        let Guard::Armed { opens } = &mut self.guard else {
            return false;
        };
        opens.retain(|at| now.duration_since(*at) < self.window);
        opens.push(now);
        if opens.len() < self.max_opens {
            return false;
        }
        self.guard = Guard::Suspended {
            until: now + self.pause,
        };
        true
    }
}

#[derive(Deserialize, Debug)]
struct Window {
    id: u64,
    app_id: Option<String>,
    title: Option<String>,
    #[serde(default)]
    is_focused: bool,
}

#[derive(Deserialize, Debug)]
enum Event {
    WindowsChanged { windows: Vec<Window> },
    WindowOpenedOrChanged { window: Window },
    WindowClosed { id: u64 },
    WindowFocusChanged { id: Option<u64> },
}

/// Whether holds are enforced at all (SIGUSR1 toggles it).
#[derive(Clone, Copy, PartialEq, Debug)]
enum Mode {
    Active,
    Paused,
}

/// Held windows (id, rule index), the most recently held last; the last one
/// keeps focus.
struct Hold {
    rules: Vec<Rule>,
    held: Vec<(u64, usize)>,
    focused: Option<u64>,
    mode: Mode,
}

impl Hold {
    fn new(rules: Vec<Rule>) -> Self {
        Self {
            rules,
            held: Vec::new(),
            focused: None,
            mode: Mode::Active,
        }
    }

    fn holder(&self) -> Option<u64> {
        self.held.last().map(|(id, _)| *id)
    }

    /// Toggles the global pause; returns the window to focus when resuming.
    fn toggle_pause(&mut self) -> Option<u64> {
        self.mode = match self.mode {
            Mode::Active => Mode::Paused,
            Mode::Paused => Mode::Active,
        };
        eprintln!("focus-hold: {:?}", self.mode);
        self.refocus()
    }

    fn update(
        &mut self,
        window: Window,
        now: Instant,
    ) {
        let known = self.held.iter().any(|(id, _)| *id == window.id);
        let rule = (0..self.rules.len())
            .find(|at| self.rules[*at].matches(&window) && self.rules[*at].enforced(now));
        match rule {
            Some(at) if !known => {
                if self.rules[at].opened(now) {
                    eprintln!(
                        "focus-hold: rule {at} respawned too fast, not enforced for {:?}",
                        self.rules[at].pause
                    );
                    self.held.retain(|(_, held)| *held != at);
                } else {
                    self.held.push((window.id, at));
                }
            }
            None if known => self.held.retain(|(id, _)| *id != window.id),
            _ => {}
        }
        if window.is_focused {
            self.focus(Some(window.id));
        }
    }

    fn focus(
        &mut self,
        id: Option<u64>,
    ) {
        self.focused = id;
        // Focusing one held window over another hands it the hold.
        if let Some(id) = id
            && let Some(at) = self.held.iter().position(|(held, _)| *held == id)
        {
            let entry = self.held.remove(at);
            self.held.push(entry);
        }
    }

    /// Applies an event; returns the window to focus again, if any.
    fn apply(
        &mut self,
        event: Event,
        now: Instant,
    ) -> Option<u64> {
        match event {
            Event::WindowsChanged { windows } => {
                self.held.clear();
                for window in windows {
                    self.update(window, now);
                }
            }
            Event::WindowOpenedOrChanged { window } => self.update(window, now),
            Event::WindowClosed { id } => {
                self.held.retain(|(held, _)| *held != id);
                if self.focused == Some(id) {
                    self.focused = None;
                }
            }
            Event::WindowFocusChanged { id } => self.focus(id),
        }
        self.refocus()
    }

    fn refocus(&self) -> Option<u64> {
        if self.mode == Mode::Paused {
            return None;
        }
        let holder = self.holder()?;
        let focused = self.focused?;
        (focused != holder).then_some(holder)
    }
}

enum Input {
    Event(Event),
    TogglePause,
    /// The event stream ended (the signal thread keeps the channel open).
    StreamEnded,
}

fn focus_window(id: u64) -> Result<()> {
    let status = Command::new("niri")
        .args(["msg", "action", "focus-window", "--id", &id.to_string()])
        .stdout(Stdio::null())
        .status()?;
    if !status.success() {
        eprintln!("focus-window {id} failed: {status}");
    }
    Ok(())
}

fn main() -> Result<()> {
    let Some(path) = std::env::args().nth(1) else {
        bail!("usage: focus-hold RULES.json");
    };
    let specs: Vec<RuleSpec> = serde_json::from_str(
        &std::fs::read_to_string(&path).with_context(|| format!("reading {path}"))?,
    )
    .with_context(|| format!("parsing {path}"))?;
    let rules = specs.into_iter().map(Rule::new).collect::<Result<_>>()?;
    let mut hold = Hold::new(rules);

    let (tx, rx) = mpsc::channel();

    let mut signals = Signals::new([SIGUSR1])?;
    let signal_tx = tx.clone();
    thread::spawn(move || {
        for _ in signals.forever() {
            if signal_tx.send(Input::TogglePause).is_err() {
                break;
            }
        }
    });

    let mut child = Command::new("niri")
        .args(["msg", "--json", "event-stream"])
        .stdout(Stdio::piped())
        .spawn()
        .context("starting niri msg event-stream")?;
    let stdout = child.stdout.take().context("event-stream stdout")?;
    thread::spawn(move || {
        for line in BufReader::new(stdout).lines() {
            let Ok(line) = line else { break };
            if let Ok(event) = serde_json::from_str::<Event>(&line)
                && tx.send(Input::Event(event)).is_err()
            {
                break;
            }
        }
        let _ = tx.send(Input::StreamEnded);
    });

    for input in rx {
        let focus = match input {
            Input::Event(event) => hold.apply(event, Instant::now()),
            Input::TogglePause => hold.toggle_pause(),
            Input::StreamEnded => break,
        };
        if let Some(id) = focus {
            focus_window(id)?;
        }
    }
    bail!("niri event-stream ended: {}", child.wait()?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(
        app_id: &str,
        title: Option<&str>,
    ) -> Rule {
        Rule::new(RuleSpec {
            app_id: Some(app_id.into()),
            title: title.map(Into::into),
            max_opens: default_max_opens(),
            window_secs: default_window_secs(),
            pause_secs: default_pause_secs(),
        })
        .unwrap()
    }

    /// A hold and its clock; `apply` moves the clock forward by `secs`.
    struct Fixture {
        hold: Hold,
        now: Instant,
    }

    impl Fixture {
        fn new() -> Self {
            Self {
                hold: Hold::new(vec![
                    rule("^moonlander-cheatsheet$", None),
                    rule("^org\\.keepassxc\\.KeePassXC$", Some("^Unlock Database")),
                ]),
                now: Instant::now(),
            }
        }

        fn after(
            &mut self,
            secs: u64,
            event: Event,
        ) -> Option<u64> {
            self.now += Duration::from_secs(secs);
            self.hold.apply(event, self.now)
        }

        fn apply(
            &mut self,
            event: Event,
        ) -> Option<u64> {
            self.after(0, event)
        }
    }

    fn event(json: &str) -> Event {
        serde_json::from_str(json).unwrap()
    }

    fn opened(
        id: u64,
        app_id: &str,
        title: &str,
        focused: bool,
    ) -> Event {
        event(&format!(
            r#"{{"WindowOpenedOrChanged":{{"window":{{"id":{id},"app_id":"{app_id}","title":"{title}","is_focused":{focused},"pid":1}}}}}}"#
        ))
    }

    fn closed(id: u64) -> Event {
        Event::WindowClosed { id }
    }

    fn focus(id: Option<u64>) -> Event {
        Event::WindowFocusChanged { id }
    }

    #[test]
    fn test_holds_until_closed() {
        let mut hold = Fixture::new();
        assert_eq!(hold.apply(opened(1, "emacs", "x", true)), None);
        assert_eq!(
            hold.apply(opened(2, "moonlander-cheatsheet", "L", true)),
            None
        );
        // The mouse wanders onto emacs: back to the cheat sheet.
        assert_eq!(hold.apply(focus(Some(1))), Some(2));
        assert_eq!(hold.apply(focus(Some(2))), None);
        // A layer-shell surface takes focus: left alone.
        assert_eq!(hold.apply(focus(None)), None);
        hold.apply(closed(2));
        assert_eq!(hold.apply(focus(Some(1))), None);
    }

    #[test]
    fn test_title_rule_follows_title_changes() {
        let mut hold = Fixture::new();
        hold.apply(opened(1, "emacs", "x", true));
        let keepass = |title| opened(3, "org.keepassxc.KeePassXC", title, false);
        // Opened unfocused: focus is taken to it right away.
        assert_eq!(hold.apply(keepass("Unlock Database - KeePassXC")), Some(3));
        hold.apply(focus(Some(3)));
        // Unlocked: the dialog becomes the main window and is no longer held.
        hold.apply(keepass("Passwords - KeePassXC"));
        assert_eq!(hold.apply(focus(Some(1))), None);
    }

    #[test]
    fn test_newest_held_window_wins() {
        let mut hold = Fixture::new();
        hold.apply(opened(2, "moonlander-cheatsheet", "L", true));
        assert_eq!(
            hold.apply(opened(
                3,
                "org.keepassxc.KeePassXC",
                "Unlock Database",
                true
            )),
            None
        );
        // Moving between held windows is allowed and hands over the hold.
        assert_eq!(hold.apply(focus(Some(2))), None);
        assert_eq!(hold.hold.holder(), Some(2));
    }

    #[test]
    fn test_respawn_backoff_suspends_rule_then_rearms() {
        let mut fx = Fixture::new();
        fx.apply(opened(1, "emacs", "x", true));
        let sheet = |id| opened(id, "moonlander-cheatsheet", "L", false);
        // Two opens in the window are still held.
        assert_eq!(fx.after(5, sheet(10)), Some(10));
        fx.apply(closed(10));
        assert_eq!(fx.after(5, sheet(11)), Some(11));
        fx.apply(closed(11));
        // The third within 30 s trips the backoff: not held.
        assert_eq!(fx.after(5, sheet(12)), None);
        assert_eq!(fx.hold.holder(), None);
        fx.apply(closed(12));
        // Still suspended 4 minutes later.
        assert_eq!(fx.after(240, sheet(13)), None);
        fx.apply(closed(13));
        // After the 5 minutes the rule holds again.
        assert_eq!(fx.after(61, sheet(14)), Some(14));
    }

    #[test]
    fn test_slow_opens_do_not_trip_backoff() {
        let mut fx = Fixture::new();
        fx.apply(opened(1, "emacs", "x", true));
        for id in 10..16 {
            let event = opened(id, "moonlander-cheatsheet", "L", false);
            assert_eq!(fx.after(31, event), Some(id));
            fx.apply(closed(id));
        }
    }

    #[test]
    fn test_pause_toggle_stops_and_resumes_enforcement() {
        let mut fx = Fixture::new();
        fx.apply(opened(1, "emacs", "x", true));
        fx.apply(opened(2, "moonlander-cheatsheet", "L", true));
        assert_eq!(fx.hold.toggle_pause(), None);
        assert_eq!(fx.hold.mode, Mode::Paused);
        assert_eq!(fx.apply(focus(Some(1))), None);
        // Resuming pulls focus back to the still-open held window.
        assert_eq!(fx.hold.toggle_pause(), Some(2));
        assert_eq!(fx.hold.mode, Mode::Active);
    }
}
