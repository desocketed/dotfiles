//! Focus hold for Niri: while a window matching a hold rule is open, focus
//! stays on it. Focus that moves to another window (focus-follows-mouse, a
//! stray click or bind) is moved back with `focus-window`. Focus that leaves
//! all windows (a layer-shell launcher or dialog) is left alone.
//!
//! Usage: focus-hold RULES.json, where RULES.json is a list of
//! `{"app_id": REGEX, "title": REGEX}`, either key optional, both must match
//! (regexes search, as in Niri's window rules).

use std::io::BufRead;
use std::io::BufReader;
use std::process::Command;
use std::process::Stdio;

use anyhow::Context;
use anyhow::Result;
use anyhow::bail;
use regex::Regex;
use serde::Deserialize;

#[derive(Deserialize)]
struct RuleSpec {
    app_id: Option<String>,
    title: Option<String>,
}

struct Rule {
    app_id: Option<Regex>,
    title: Option<Regex>,
}

impl Rule {
    fn new(spec: RuleSpec) -> Result<Self> {
        let compile = |re: Option<String>| re.map(|re| Regex::new(&re)).transpose();
        Ok(Self {
            app_id: compile(spec.app_id)?,
            title: compile(spec.title)?,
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

/// Held windows, the most recently held last; the last one keeps focus.
struct Hold {
    rules: Vec<Rule>,
    held: Vec<u64>,
    focused: Option<u64>,
}

impl Hold {
    fn new(rules: Vec<Rule>) -> Self {
        Self {
            rules,
            held: Vec::new(),
            focused: None,
        }
    }

    fn holder(&self) -> Option<u64> {
        self.held.last().copied()
    }

    fn update(
        &mut self,
        window: Window,
    ) {
        let held = self.rules.iter().any(|rule| rule.matches(&window));
        let known = self.held.contains(&window.id);
        if held && !known {
            self.held.push(window.id);
        } else if !held && known {
            self.held.retain(|id| *id != window.id);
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
            && let Some(at) = self.held.iter().position(|held| *held == id)
        {
            self.held.remove(at);
            self.held.push(id);
        }
    }

    /// Applies an event; returns the window to focus again, if any.
    fn apply(
        &mut self,
        event: Event,
    ) -> Option<u64> {
        match event {
            Event::WindowsChanged { windows } => {
                self.held.clear();
                for window in windows {
                    self.update(window);
                }
            }
            Event::WindowOpenedOrChanged { window } => self.update(window),
            Event::WindowClosed { id } => {
                self.held.retain(|held| *held != id);
                if self.focused == Some(id) {
                    self.focused = None;
                }
            }
            Event::WindowFocusChanged { id } => self.focus(id),
        }
        let holder = self.holder()?;
        let focused = self.focused?;
        (focused != holder).then_some(holder)
    }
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

    let mut child = Command::new("niri")
        .args(["msg", "--json", "event-stream"])
        .stdout(Stdio::piped())
        .spawn()
        .context("starting niri msg event-stream")?;
    let stdout = child.stdout.take().context("event-stream stdout")?;
    for line in BufReader::new(stdout).lines() {
        let Ok(event) = serde_json::from_str::<Event>(&line?) else {
            continue;
        };
        if let Some(id) = hold.apply(event) {
            let status = Command::new("niri")
                .args(["msg", "action", "focus-window", "--id", &id.to_string()])
                .stdout(Stdio::null())
                .status()?;
            if !status.success() {
                eprintln!("focus-window {id} failed: {status}");
            }
        }
    }
    bail!("niri event-stream ended: {}", child.wait()?)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hold() -> Hold {
        let rule = |app_id: &str, title: Option<&str>| {
            Rule::new(RuleSpec {
                app_id: Some(app_id.into()),
                title: title.map(Into::into),
            })
            .unwrap()
        };
        Hold::new(vec![
            rule("^moonlander-cheatsheet$", None),
            rule("^org\\.keepassxc\\.KeePassXC$", Some("^Unlock Database")),
        ])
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

    fn focus(id: Option<u64>) -> Event {
        Event::WindowFocusChanged { id }
    }

    #[test]
    fn test_holds_until_closed() {
        let mut hold = hold();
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
        hold.apply(event(r#"{"WindowClosed":{"id":2}}"#));
        assert_eq!(hold.apply(focus(Some(1))), None);
    }

    #[test]
    fn test_title_rule_follows_title_changes() {
        let mut hold = hold();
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
        let mut hold = hold();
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
        assert_eq!(hold.holder(), Some(2));
    }
}
