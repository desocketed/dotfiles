//! The picture. Everything read from the machine goes in as plain text, never as markup.
use crate::{
    state::{Disk, Session, State},
    status::{Health, Job, Status},
    widgets::{self, clean, colour, style},
};
use rich_rs::{
    AnsiDecoder, Layout, Lines, OverflowMethod, Panel, Text,
    r#box::{ROUNDED, SQUARE},
    filesize_decimal,
};
use std::{collections::HashMap, fs};

/// Rows a tmux session needs to be worth showing
const SESSION: usize = 8;

/// How fast every running job went, second by second.
#[derive(Default)]
pub struct History(HashMap<String, Vec<f64>>);

impl History {
    pub fn add(&mut self, status: &Status) {
        self.0
            .retain(|title, _| status.jobs.iter().any(|j| j.title == *title));
        for (job, rate) in status
            .jobs
            .iter()
            .filter(|j| j.state == "running")
            .filter_map(|j| Some((j, j.rate?)))
        {
            let rates = self.0.entry(job.title.clone()).or_default();
            rates.push(rate.max(0.0));
            // More than any screen is wide
            rates.drain(..rates.len().saturating_sub(500));
        }
    }
}

pub struct Screen<'a> {
    pub state: &'a State,
    pub status: &'a Status,
    pub history: &'a History,
    pub fine: bool,
}

impl Screen<'_> {
    pub fn layout(&self, width: usize, height: usize) -> Layout {
        let facts_width = (width * 3 / 8).min(64);
        let work_width = width - facts_width;

        let facts = Layout::new().with_size(facts_width);
        facts.split_column(vec![
            self.sized("Connection", "cyan", self.connection(), facts_width),
            self.sized("Health", "cyan", self.health(facts_width - 4), facts_width),
            self.filling(
                "Disks",
                "blue",
                self.state
                    .disks
                    .iter()
                    .flat_map(|d| self.disk(d, facts_width - 4))
                    .collect(),
                facts_width,
            ),
        ]);
        let work = Layout::new();
        work.split_column(self.work(work_width, height));

        let screen = Layout::new();
        screen.split_row(vec![facts, work]);
        screen
    }

    /// The right side from the top: the steps, the jobs, the log, and tmux in what is left.
    fn work(&self, width: usize, height: usize) -> Vec<Layout> {
        let Status {
            steps,
            jobs,
            log,
            age_secs,
            ..
        } = self.status;
        let sessions = &self.state.sessions;
        let mut rows = Vec::new();
        let mut free = height;
        if !steps.is_empty() {
            rows.push(self.sized(
                "Steps",
                "magenta",
                vec![widgets::steps(steps, self.fine)],
                width,
            ));
            free = free.saturating_sub(3);
        }
        if !jobs.is_empty() {
            let title = if *age_secs < 60 {
                "Progress".into()
            } else {
                format!("Progress, as of {} ago", duration(*age_secs as f64))
            };
            let mut lines: Vec<Text> = Vec::new();
            for job in jobs {
                if !lines.is_empty() {
                    lines.push(blank());
                }
                lines.extend(self.job(job, width - 4));
            }
            free = free.saturating_sub(lines.len() + 2);
            rows.push(self.sized(&title, "magenta", lines, width));
        }
        if !log.is_empty() {
            // The newest lines; all the room there is when no session needs it
            let room = if sessions.is_empty() {
                free
            } else {
                free.min(8)
            }
            .saturating_sub(2);
            let lines: Vec<Text> = log[log.len().saturating_sub(room)..]
                .iter()
                .map(|l| Text::plain(clean(l)))
                .collect();
            if sessions.is_empty() {
                free = 0;
                rows.push(self.filling("Log", "blue", lines, width));
            } else {
                free = free.saturating_sub(lines.len() + 2);
                rows.push(self.sized("Log", "blue", lines, width));
            }
        }
        let shown = sessions.len().min(free / SESSION);
        // The one with the most to show gets the room the others leave
        let longest = (0..shown).max_by_key(|i| sessions[*i].lines.len());
        let share = free.checked_div(shown).unwrap_or(0).saturating_sub(2);
        let rows_of = |i: usize| sessions[i].lines.len().clamp(1, share.max(1));
        let others: usize = (0..shown)
            .filter(|i| Some(*i) != longest)
            .map(|i| rows_of(i) + 2)
            .sum();
        rows.extend((0..shown).map(|i| {
            if Some(i) == longest {
                self.session(&sessions[i], width, (free - others).saturating_sub(2))
            } else {
                self.session(&sessions[i], width, rows_of(i))
                    .with_size(rows_of(i) + 2)
            }
        }));
        if rows.is_empty() {
            rows.push(self.filling(
                "Work",
                "green",
                vec![dim("What is done here from afar shows here.")],
                width,
            ));
        } else if shown == 0 && free > 0 {
            rows.push(Layout::with_renderable(Text::plain("")));
        }
        rows
    }

    fn connection(&self) -> Vec<Text> {
        let State {
            links,
            tunnel,
            visitors,
            uptime_secs,
            ..
        } = self.state;
        let online = links.iter().any(|l| l.up && !l.addresses.is_empty());
        let mut lines = vec![match (online, tunnel, visitors) {
            (false, ..) => Text::styled("No network: plug in a cable, or nmtui", style("bold red")),
            (_, false, _) => Text::styled("The tunnel is starting", style("bold yellow")),
            (.., 0) => Text::styled("Reachable, nobody is logged in", style("bold green")),
            (.., n) => Text::styled(format!("Logged in from afar: {n}"), style("bold magenta")),
        }];
        lines.extend(links.iter().map(|l| {
            let mut line = Text::new();
            line.append(
                format!("{:<11}", l.name),
                Some(style(if l.up { "green" } else { "dim" })),
            );
            line.append(
                if !l.up {
                    "down".into()
                } else if l.addresses.is_empty() {
                    "no address".into()
                } else {
                    l.addresses.join(" ")
                },
                None,
            );
            line
        }));
        lines.push(dim(&format!(
            "up {}; shell: Ctrl+Alt+F2",
            duration(*uptime_secs as f64)
        )));
        lines
    }

    fn health(&self, width: usize) -> Vec<Text> {
        let (used, total) = self.state.memory;
        let part = used as f64 / total.max(1) as f64;
        let memory = Health {
            label: "memory".into(),
            value: format!("{} of {}", filesize_decimal(used), filesize_decimal(total)),
            level: if part > 0.9 {
                "error"
            } else if part > 0.75 {
                "warn"
            } else {
                "ok"
            }
            .into(),
            part: Some(part),
        };
        std::iter::once(&memory)
            .chain(&self.status.health)
            .map(|h| self.gauge(h, width))
            .collect()
    }

    fn gauge(&self, h: &Health, width: usize) -> Text {
        let shade = colour(&h.level);
        let mark = match (h.level.as_str(), self.fine) {
            ("error", _) => "!!",
            ("warn", _) => "! ",
            (_, true) => "● ",
            (_, false) => "  ",
        };
        let mut line = Text::new();
        line.append(mark, Some(style(shade)));
        line.append(format!("{:<9.9} ", clean(&h.label)), None);
        if let Some(part) = h.part {
            line.append_text(&widgets::gauge(part, (width / 3).max(6), shade, self.fine));
            line.append(" ", None);
        }
        line.append(clean(&h.value), Some(style(shade)));
        line
    }

    /// A disk by what is printed on it, so that nobody has to guess which one is meant, then what is where on it.
    fn disk(&self, d: &Disk, width: usize) -> Vec<Text> {
        let mut head = Text::styled(format!("{} {}", d.name, d.model), style("bold"));
        head.append(format!("  {}", filesize_decimal(d.bytes)), None);
        let (map, colours) = widgets::disk_map(d, width);
        let mut lines = vec![head, dim(&format!("serial {}", d.serial)), map];
        lines.extend(d.parts.iter().zip(colours).map(|(p, shade)| {
            let mut line = Text::new();
            line.append(
                format!("{} {:<10}", if self.fine { "■" } else { "█" }, p.name),
                Some(style(shade)),
            );
            line.append(
                format!("{:>9}  {} {}  ", filesize_decimal(p.bytes), p.fs, p.label),
                None,
            );
            line.append(p.mount.clone(), Some(style("yellow")));
            line
        }));
        lines.push(blank());
        lines
    }

    /// What it is and how it stands; the bar; while it runs its speed over time; and where on the disk it has been.
    fn job(&self, j: &Job, width: usize) -> Vec<Text> {
        let shade = colour(&j.state);
        let mut head = Text::new();
        head.append(clean(&j.title), Some(style("bold")));
        head.append(format!("  {}", clean(&j.state)), Some(style(shade)));
        head.append(format!("  {}", clean(&j.note)), Some(style("yellow")));
        let mut lines = vec![head];

        let bytes = j.unit == "B";
        let count = |n: f64| {
            if bytes {
                filesize_decimal(n.max(0.0) as u64)
            } else {
                format!("{n:.0}")
            }
        };
        let word = if bytes {
            String::new()
        } else {
            format!(" {}", clean(&j.unit))
        };
        let running = j.state == "running";
        let mut figures: Vec<String> = Vec::new();
        match (j.done, j.total) {
            (Some(done), Some(total)) => {
                figures.push(format!("{} of {}{word}", count(done), count(total)))
            }
            (Some(done), None) => figures.push(format!("{}{word}", count(done))),
            _ => {}
        }
        if running {
            figures.extend(j.left().map(|s| format!("{} left", duration(s))));
        }
        let mut line = Text::new();
        if let Some(part) = j.fraction() {
            line = widgets::bar(part, width.saturating_sub(42).max(10), shade, self.fine);
            // Rounded down: 100 % is only said of what is finished
            line.append(
                format!(" {:>3}%  ", (part * 100.0) as u32),
                Some(style("bold")),
            );
        }
        line.append(figures.join("  "), None);
        if !line.is_empty() {
            lines.push(line);
        }

        if running && let Some(rates) = self.history.0.get(&j.title).filter(|r| r.len() > 1) {
            let top = rates.iter().copied().fold(0.0, f64::max);
            let mut rows = widgets::graph(rates, width.saturating_sub(26), 3, shade, self.fine);
            rows[0].append(format!("  top {}{word}/s", count(top)), Some(style("dim")));
            rows[2].append(
                format!("  now {}{word}/s", count(rates[rates.len() - 1])),
                Some(style("bold")),
            );
            lines.push(blank());
            lines.extend(rows);
        }
        if !j.mapfile.is_empty() {
            lines.push(blank());
            let map = fs::read_to_string(&j.mapfile)
                .ok()
                .and_then(|m| widgets::copy_map(&m, width));
            lines.push(map.unwrap_or_else(|| dim(&format!("no map in {} yet", clean(&j.mapfile)))));
        }
        lines
    }

    /// The last lines of a session that fit, in its own colours.
    fn session(&self, s: &Session, width: usize, height: usize) -> Layout {
        let mut decoder = AnsiDecoder::new();
        let lines: Vec<Text> = s.lines.iter().map(|l| decoder.decode_line(l)).collect();
        let title = format!(
            "{}: {}{}",
            s.name,
            s.command,
            if s.watched { "" } else { " (nobody attached)" }
        );
        let border = if s.watched { "magenta" } else { "green" };
        self.filling(
            &title,
            border,
            lines[lines.len().saturating_sub(height)..].to_vec(),
            width,
        )
    }

    /// A panel as high as its lines.
    fn sized(&self, title: &str, border: &str, lines: Vec<Text>, width: usize) -> Layout {
        let height = lines.len() + 2;
        self.filling(title, border, lines, width).with_size(height)
    }

    /// A panel that takes the room there is.
    fn filling(&self, title: &str, border: &str, lines: Vec<Text>, width: usize) -> Layout {
        let lines = lines
            .iter()
            .map(|l| l.truncate(width - 4, OverflowMethod::Crop, false))
            .collect::<Vec<_>>();
        let panel = Panel::new(Box::new(Lines::new(lines)))
            .with_box(if self.fine { ROUNDED } else { SQUARE })
            .with_title_text(Text::plain(title))
            .with_border_style(style(border));
        Layout::with_renderable(panel)
    }
}

fn duration(secs: f64) -> String {
    let s = secs as u64;
    match s {
        0..60 => format!("{s} s"),
        60..3600 => format!("{} min", s / 60),
        _ => format!("{} h {:02} min", s / 3600, s % 3600 / 60),
    }
}

/// An empty row: a text without a character is left out.
fn blank() -> Text {
    Text::plain(" ")
}

fn dim(text: &str) -> Text {
    Text::styled(text, style("dim"))
}
