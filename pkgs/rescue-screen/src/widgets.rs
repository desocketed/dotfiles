//! Pictures made of characters. `fine` is false on the plain console, whose font has only a few of them.
use crate::{state::Disk, status::Step};
use rich_rs::{Style, Text};

const BLUE: &str = "#7aa2f7";
const TEAL: &str = "#2ac3de";
const GREEN: &str = "#9ece6a";
const YELLOW: &str = "#e0af68";
const RED: &str = "#f7768e";
const PURPLE: &str = "#bb9af7";
const FAINT: &str = "#565f89";

/// The colour of a state or a level, the same word everywhere.
pub fn colour(word: &str) -> &'static str {
    match word {
        "done" | "ok" => GREEN,
        "running" => TEAL,
        "warn" => YELLOW,
        "failed" | "error" => RED,
        _ => FAINT,
    }
}

pub fn style(name: &str) -> Style {
    Style::parse(name).unwrap_or_default()
}

/// A filled bar, to an eighth of a character where the font allows it.
pub fn bar(part: f64, width: usize, colour: &str, fine: bool) -> Text {
    let steps = if fine { 8 } else { 1 };
    let filled = (part.clamp(0.0, 1.0) * (width * steps) as f64) as usize;
    let (full, rest) = (filled / steps, filled % steps);
    let mut head = "█".repeat(full);
    if rest > 0 {
        head.push(['▏', '▎', '▍', '▌', '▋', '▊', '▉'][rest - 1]);
    }
    let used = full + usize::from(rest > 0);
    let mut line = Text::new();
    line.append(head, Some(style(colour)));
    line.append("░".repeat(width - used), Some(style(FAINT)));
    line
}

/// A thin bar: those in rows under each other stay apart.
pub fn gauge(part: f64, width: usize, colour: &str, fine: bool) -> Text {
    if !fine {
        return bar(part, width, colour, fine);
    }
    let full = (part.clamp(0.0, 1.0) * width as f64).round() as usize;
    let mut line = Text::new();
    line.append("━".repeat(full), Some(style(colour)));
    line.append("━".repeat(width - full), Some(style("#3b4261")));
    line
}

/// Values over time as an area, the newest at the right; its top is the highest of them.
pub fn graph(values: &[f64], width: usize, height: usize, colour: &str, fine: bool) -> Vec<Text> {
    let steps = if fine { 8 } else { 2 };
    let values = &values[values.len().saturating_sub(width)..];
    let top = values.iter().copied().fold(0.0, f64::max);
    (0..height)
        .rev()
        .map(|row| {
            let mut line = " ".repeat(width - values.len());
            line.extend(values.iter().map(|v| {
                let level = if top > 0.0 {
                    (v / top * (height * steps) as f64).round() as usize
                } else {
                    0
                };
                // One that is not zero never looks like nothing
                let level = level.max(usize::from(*v > 0.0));
                match level.saturating_sub(row * steps).min(steps) {
                    0 => ' ',
                    n if fine => ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█'][n - 1],
                    1 => '▄',
                    _ => '█',
                }
            }));
            Text::styled(line, style(colour))
        })
        .collect()
}

/// A disk from its first to its last byte: each partition in a colour of its own, what is free between them faint.
/// The colours are returned beside it, for the list under it.
pub fn disk_map(disk: &Disk, width: usize) -> (Text, Vec<&'static str>) {
    let colours: Vec<_> = [BLUE, GREEN, PURPLE, YELLOW, TEAL]
        .iter()
        .copied()
        .cycle()
        .take(disk.parts.len())
        .collect();
    let mut cells = vec![None; width];
    for (i, part) in disk.parts.iter().enumerate() {
        let cell = |byte: u64| (byte as f64 / disk.bytes.max(1) as f64 * width as f64) as usize;
        let first = cell(part.start).min(width - 1);
        // Even a small one gets a cell
        let last = cell(part.start + part.bytes).clamp(first + 1, width);
        cells[first..last].fill(Some(colours[i]));
    }
    (
        paint(
            &cells
                .iter()
                .map(|c| c.map_or(('░', FAINT), |c| ('█', c)))
                .collect::<Vec<_>>(),
        ),
        colours,
    )
}

/// What ddrescue has got of a disk, from its map file: every cell shows the worst of what it covers.
pub fn copy_map(mapfile: &str, width: usize) -> Option<Text> {
    let number = |s: &str| {
        s.strip_prefix("0x")
            .map_or_else(|| s.parse().ok(), |hex| u64::from_str_radix(hex, 16).ok())
    };
    // Comments, one line of state, then: position size status
    let areas: Vec<(u64, u64, char)> = mapfile
        .lines()
        .filter(|l| !l.starts_with('#'))
        .skip(1)
        .filter_map(|l| {
            let mut words = l.split_whitespace();
            Some((
                number(words.next()?)?,
                number(words.next()?)?,
                words.next()?.chars().next()?,
            ))
        })
        .collect();
    let end = areas
        .iter()
        .map(|(at, size, _)| at + size)
        .max()
        .filter(|end| *end > 0)?;
    let rank = |status: char| match status {
        '-' => 3,
        '*' | '/' => 2,
        '?' => 1,
        _ => 0,
    };
    let mut cells = vec![0; width];
    for (at, size, status) in areas {
        let first = (at as u128 * width as u128 / end as u128) as usize;
        let last = ((at + size) as u128 * width as u128).div_ceil(end as u128) as usize;
        for cell in &mut cells[first.min(width - 1)..last.min(width)] {
            *cell = rank(status).max(*cell);
        }
    }
    Some(paint(
        &cells
            .iter()
            .map(|rank| [('█', GREEN), ('░', FAINT), ('▒', YELLOW), ('█', RED)][*rank])
            .collect::<Vec<_>>(),
    ))
}

/// The way through a job: what is done, what is on, what comes.
pub fn steps(steps: &[Step], fine: bool) -> Text {
    let mut line = Text::new();
    for (i, step) in steps.iter().enumerate() {
        let shade = style(colour(&step.state));
        if i > 0 {
            line.append(if fine { " ━━ " } else { " -- " }, Some(shade));
        }
        let mark = match (step.state.as_str(), fine) {
            ("done", true) => "✔",
            ("running", true) => "●",
            ("failed", true) => "✘",
            (_, true) => "○",
            ("done", false) => "√",
            ("running", false) => ">",
            ("failed", false) => "!",
            (_, false) => "·",
        };
        line.append(
            format!("{mark} {}", clean(&step.title)),
            Some(if step.state == "running" {
                shade.with_bold(true)
            } else {
                shade
            }),
        );
    }
    line
}

/// Text of others without its control characters: an escape code in it would act on the console.
pub fn clean(text: &str) -> String {
    text.chars().filter(|c| !c.is_control()).collect()
}

/// Cells of one colour each, neighbours of the same colour as one piece.
fn paint(cells: &[(char, &str)]) -> Text {
    let mut line = Text::new();
    for run in cells.chunk_by(|a, b| a.1 == b.1) {
        line.append(
            run.iter().map(|c| c.0).collect::<String>(),
            Some(style(run[0].1)),
        );
    }
    line
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::state::Part;

    #[test]
    fn a_bar_is_as_wide_as_asked_at_every_length() {
        for part in [-1.0, 0.0, 0.01, 0.5, 0.999, 1.0, 7.0] {
            assert_eq!(bar(part, 20, GREEN, true).cell_len(), 20);
            assert_eq!(bar(part, 20, GREEN, false).cell_len(), 20);
        }
        assert_eq!(bar(1.0, 3, GREEN, true).plain_text(), "███");
    }

    #[test]
    fn the_highest_value_reaches_the_top_and_a_small_one_shows() {
        let rows = graph(&[0.0, 1.0, 1000.0], 4, 2, TEAL, true);
        assert_eq!(rows[0].plain_text(), "   █");
        assert_eq!(rows[1].plain_text(), "  ▁█");
    }

    #[test]
    fn a_disk_shows_its_partitions_in_place_and_the_free_space() {
        let part = |start, bytes| Part {
            start,
            bytes,
            ..Default::default()
        };
        let disk = Disk {
            bytes: 100,
            parts: vec![part(0, 1), part(50, 50)],
            ..Default::default()
        };
        assert_eq!(disk_map(&disk, 10).0.plain_text(), "█░░░░█████");
        assert_eq!(disk_map(&Disk::default(), 5).0.plain_text(), "░░░░░");
    }

    #[test]
    fn a_bad_spot_is_never_hidden_by_what_is_around_it() {
        let map = "# Mapfile\n0x0 ? 1\n0x00 0x3E7 +\n0x3E7 0x1 -\n0x3E8 0x3E8 ?\n";
        assert_eq!(copy_map(map, 4).unwrap().plain_text(), "██░░");
        let red = copy_map(map, 4)
            .unwrap()
            .spans()
            .iter()
            .any(|s| s.style == style(RED));
        assert!(red);
        assert!(copy_map("", 4).is_none());
    }
}
