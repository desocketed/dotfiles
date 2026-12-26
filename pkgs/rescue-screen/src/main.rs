//! The screen of a machine started from the rescue stick: whether it can be reached, what it is made of, and what is
//! being done on it from afar: the progress in /run/rescue/status.json (status.rs) and root's tmux sessions. It takes no keys; the console next to it has a shell.
//!
//!   rescue-screen           draws every second until it is stopped
//!   rescue-screen --once    prints one picture, also where there is no terminal
mod draw;
mod state;
mod status;
mod widgets;

use rich_rs::{Console, ConsoleOptions};
use signal_hook::{
    consts::{SIGINT, SIGTERM},
    flag,
};
use std::{
    env,
    io::{self, Write},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread::sleep,
    time::Duration,
};

fn main() -> io::Result<()> {
    let mut history = draw::History::default();
    if env::args().any(|a| a == "--once") {
        return writeln!(io::stdout(), "{}", picture(&mut history)?.join("\n"));
    }
    let stop = Arc::new(AtomicBool::new(false));
    for signal in [SIGINT, SIGTERM] {
        flag::register(signal, stop.clone())?;
    }
    // Another screen where the terminal has one (the Linux console has not), and no cursor
    print!("\x1b[?1049h\x1b[?25l\x1b[2J");
    while !stop.load(Ordering::Relaxed) {
        // All of it, from the top, every line full: this also paints over whatever the kernel wrote meanwhile
        print!("\x1b[H{}", picture(&mut history)?.join("\n"));
        io::stdout().flush()?;
        sleep(Duration::from_secs(1));
    }
    print!("\x1b[2J\x1b[H\x1b[?25h\x1b[?1049l");
    io::stdout().flush()
}

/// Drawn from HISTORY too, which gets what is new in this one.
fn picture(history: &mut draw::History) -> io::Result<Vec<String>> {
    let terminal = Console::new();
    let (width, height) = if terminal.is_terminal() {
        terminal.size()
    } else {
        (140, 45)
    };
    let mut console = Console::capture_with_options(ConsoleOptions::default());
    console.set_size(width, height);
    console.set_force_terminal(Some(true));
    console.set_color_system(terminal.color_system());
    let status = status::Status::read(status::PATH).unwrap_or_default();
    history.add(&status);
    console.print(
        &draw::Screen {
            state: &state::State::read(),
            status: &status,
            history,
            // The plain console has few characters to draw with
            fine: env::var("TERM").is_ok_and(|term| term != "linux"),
        }
        .layout(width, height),
        None,
        None,
        None,
        false,
        "",
    )?;
    Ok(console
        .get_captured()
        .trim_end_matches('\n')
        .lines()
        .take(height)
        .map(String::from)
        .collect())
}
