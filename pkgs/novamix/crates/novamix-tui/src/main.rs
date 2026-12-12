mod app;
mod view;

use std::os::unix::net::UnixStream;
use std::path::Path;
use std::path::PathBuf;
use std::process::ExitCode;

use anyhow::anyhow;
use clap::Parser;
use crossbeam_channel::Sender;
use novamix::Result;
use novamix::ipc;
use novamix::ipc::Request;
use novamix::ipc::Response;
use novamix::ipc::Status;
use ratatui::crossterm::event;
use ratatui::crossterm::event::Event;
use ratatui::crossterm::event::KeyCode;
use ratatui::crossterm::event::KeyEventKind;

use crate::app::Action;
use crate::app::App;
use crate::app::Key;

/// Shows and sets the running novamix-daemon's mix and streams.
#[derive(Parser)]
#[command(name = "novamix-tui", version)]
struct Args {
    /// The daemon's socket; default: $XDG_RUNTIME_DIR/novamix.sock.
    #[arg(long, env = "NOVAMIX_SOCKET")]
    socket: Option<PathBuf>,
}

/// What wakes the main loop.
enum Input {
    Status(Status),
    Key(Key),
    /// Redraw, e.g. after a resize.
    Redraw,
    /// The daemon hung up or could not be reached.
    Gone(anyhow::Error),
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("novamix-tui: {err}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<()> {
    let args = Args::parse();
    let path = match args.socket {
        Some(path) => path,
        None => ipc::socket_path()?,
    };
    // Before the terminal is taken, so an absent daemon is a plain error
    let mut subscription = connect(&path)?;
    ipc::write_request(&mut subscription, &Request::Subscribe)?;

    let (tx_input, rx_input) = crossbeam_channel::unbounded();
    let tx_status = tx_input.clone();
    std::thread::spawn(move || subscribe(subscription, &tx_status));
    std::thread::spawn(move || read_keys(&tx_input));

    let mut terminal = ratatui::init();
    let mut app = App::default();
    let result = loop {
        if let Err(err) = terminal.draw(|frame| view::draw(frame, &app)) {
            break Err(err.into());
        }
        let action = match rx_input.recv() {
            Ok(Input::Status(status)) => {
                app.update(status);
                None
            }
            Ok(Input::Key(key)) => app.key(key),
            Ok(Input::Redraw) => None,
            Ok(Input::Gone(err)) => break Err(err),
            Err(_) => break Ok(()),
        };
        match action {
            Some(Action::Quit) => break Ok(()),
            Some(Action::Send(request)) => {
                app.error = ask(&path, request).err().map(|err| err.to_string())
            }
            None => {}
        }
    };
    ratatui::restore();
    result
}

fn connect(path: &Path) -> Result<UnixStream> {
    UnixStream::connect(path)
        .map_err(|err| anyhow!("Cannot reach the daemon at {}: {err}", path.display()))
}

/// Sends one request on its own connection; the change comes back as a status push.
fn ask(
    path: &Path,
    request: Request,
) -> Result<()> {
    let mut stream = connect(path)?;
    ipc::write_request(&mut stream, &request)?;
    match ipc::read_response(&mut stream)? {
        Response::Ok => Ok(()),
        Response::Error(message) => Err(anyhow!(message)),
        _ => Err(anyhow!("Unexpected answer from the daemon")),
    }
}

/// Forwards every status the daemon pushes, until it stops.
fn subscribe(
    mut stream: UnixStream,
    tx_input: &Sender<Input>,
) {
    // A hang-up before the first status is an older daemon; after it, the daemon stopping
    let mut listening = false;
    let gone = loop {
        match ipc::read_response(&mut stream) {
            Ok(Response::Status(status)) => {
                listening = true;
                if tx_input.send(Input::Status(status)).is_err() {
                    return;
                }
            }
            Ok(Response::Error(message)) => break anyhow!(message),
            Ok(_) => break anyhow!("Unexpected answer from the daemon"),
            Err(_) if listening => break anyhow!("The daemon stopped"),
            Err(err) => break err,
        }
    };
    let _ = tx_input.send(Input::Gone(gone));
}

fn read_keys(tx_input: &Sender<Input>) {
    loop {
        let input = match event::read() {
            Ok(Event::Key(press)) if press.kind == KeyEventKind::Press => match press.code {
                KeyCode::Left | KeyCode::Char('h') => Input::Key(Key::Left),
                KeyCode::Right | KeyCode::Char('l') => Input::Key(Key::Right),
                KeyCode::Up | KeyCode::Char('k') => Input::Key(Key::Up),
                KeyCode::Down | KeyCode::Char('j') => Input::Key(Key::Down),
                KeyCode::Enter => Input::Key(Key::Enter),
                KeyCode::Char('q') | KeyCode::Esc => Input::Key(Key::Quit),
                KeyCode::Char(digit @ '0'..='9') => Input::Key(Key::Digit(digit as u8 - b'0')),
                _ => continue,
            },
            Ok(Event::Resize(..)) => Input::Redraw,
            Ok(_) => continue,
            Err(err) => Input::Gone(err.into()),
        };
        if tx_input.send(input).is_err() {
            return;
        }
    }
}
