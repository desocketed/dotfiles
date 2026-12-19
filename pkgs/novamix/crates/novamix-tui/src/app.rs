//! What the TUI shows and what its keys do, without a terminal.

use novamix::ipc::Request;
use novamix::ipc::Status;
use novamix::ipc::Stream;
use novamix::mix::Mix;
use novamix::mix::Sink;

/// How far one press of left or right turns the mix.
const STEP: i32 = 10;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Key {
    Left,
    Right,
    Up,
    Down,
    Enter,
    /// 1, 2 or 3: a sink, in the order of `Sink::ALL`.
    Digit(u8),
    Quit,
}

#[derive(Debug, Eq, PartialEq)]
pub enum Action {
    Send(Request),
    Quit,
}

#[derive(Default)]
pub struct App {
    pub status: Status,
    /// The selected stream's node id, kept across pushes while it lives.
    selected: Option<u32>,
    /// The last request's error, until the next one.
    pub error: Option<String>,
}
impl App {
    /// A status push: the selection follows its stream, or stays at its row when it is gone.
    pub fn update(
        &mut self,
        status: Status,
    ) {
        let row = self.row();
        self.status = status;
        let streams = &self.status.streams;
        if !self
            .selected
            .is_some_and(|id| streams.iter().any(|stream| stream.id == id))
        {
            self.selected = streams
                .get(row.unwrap_or_default().min(streams.len().saturating_sub(1)))
                .map(|stream| stream.id);
        }
    }

    /// The selected stream's row.
    pub fn row(&self) -> Option<usize> {
        let id = self.selected?;
        self.status
            .streams
            .iter()
            .position(|stream| stream.id == id)
    }

    pub fn key(
        &mut self,
        key: Key,
    ) -> Option<Action> {
        match key {
            Key::Quit => Some(Action::Quit),
            Key::Left => self.turn(-STEP),
            Key::Right => self.turn(STEP),
            Key::Up => self.select(-1),
            Key::Down => self.select(1),
            Key::Enter => {
                let stream = self.stream()?;
                // The next sink after the one it plays to, GAME when it plays to none of ours
                let next = match self.sink_of(stream) {
                    Some(sink) => {
                        let at = Sink::ALL.iter().position(|each| *each == sink)?;
                        Sink::ALL[(at + 1) % Sink::ALL.len()]
                    }
                    None => Sink::Game,
                };
                Some(Action::Send(Request::Move(stream.id, next)))
            }
            Key::Digit(digit) => {
                let sink = *Sink::ALL.get(usize::from(digit).checked_sub(1)?)?;
                Some(Action::Send(Request::Move(self.stream()?.id, sink)))
            }
        }
    }

    /// The selected stream.
    pub fn stream(&self) -> Option<&Stream> {
        self.status.streams.get(self.row()?)
    }

    /// Which of our sinks `stream` plays to, if one.
    pub fn sink_of(
        &self,
        stream: &Stream,
    ) -> Option<Sink> {
        let target = stream.target.as_ref()?;
        self.status
            .sinks
            .iter()
            .find(|(_sink, _id, name)| name == target)
            .map(|(sink, _id, _name)| *sink)
    }

    fn select(
        &mut self,
        by: isize,
    ) -> Option<Action> {
        let last = self.status.streams.len().checked_sub(1)?;
        let row = self
            .row()
            .map_or(0, |row| row.saturating_add_signed(by).min(last));
        self.selected = Some(self.status.streams[row].id);
        None
    }

    /// Moves the balance by `by`, towards chat when positive, as `novamix mix balance` does.
    fn turn(
        &self,
        by: i32,
    ) -> Option<Action> {
        let mix = from_balance((balance(self.status.mix) + by).clamp(-100, 100));
        (mix != self.status.mix).then_some(Action::Send(Request::Set(mix)))
    }
}

/// -100 all game, 0 both full, 100 all chat: the dial's position.
pub fn balance(mix: Mix) -> i32 {
    i32::from(mix.chat) - i32::from(mix.game)
}

fn from_balance(balance: i32) -> Mix {
    let level = (100 - balance.unsigned_abs()) as u8;
    if balance > 0 {
        Mix::new(level, 100)
    } else {
        Mix::new(100, level)
    }
}

#[cfg(test)]
mod test {
    use super::*;

    fn stream(
        id: u32,
        target: &str,
    ) -> Stream {
        Stream {
            id,
            name: format!("app {id}"),
            binary: String::new(),
            target: Some(target.into()),
            rule: None,
        }
    }

    fn app(streams: Vec<Stream>) -> App {
        let mut app = App::default();
        app.update(Status {
            connected: true,
            sinks: vec![
                (Sink::Game, 41, "input.GAME".into()),
                (Sink::Chat, 42, "input.CHAT".into()),
                (Sink::Global, 43, "input.GLOBAL".into()),
            ],
            mix: Mix::full(),
            streams,
        });
        app
    }

    #[test]
    fn test_balance() {
        assert!(balance(Mix::full()) == 0);
        assert!(balance(Mix::new(70, 100)) == 30);
        assert!(balance(Mix::new(100, 0)) == -100);
        for each in -100..=100 {
            assert!(balance(from_balance(each)) == each);
        }
    }

    #[test]
    fn test_mix_keys() {
        let mut app = app(Vec::new());
        assert!(app.key(Key::Right) == Some(Action::Send(Request::Set(Mix::new(90, 100)))));
        assert!(app.key(Key::Left) == Some(Action::Send(Request::Set(Mix::new(100, 90)))));
        // At the end of the dial nothing is sent
        app.status.mix = Mix::new(0, 100);
        assert!(app.key(Key::Right).is_none());
        assert!(app.key(Key::Left) == Some(Action::Send(Request::Set(Mix::new(10, 100)))));
        assert!(app.key(Key::Quit) == Some(Action::Quit));
    }

    #[test]
    fn test_select() {
        let mut app = app(vec![stream(90, "input.GAME"), stream(91, "headset")]);
        assert!(app.row() == Some(0));
        app.key(Key::Up);
        assert!(app.row() == Some(0));
        app.key(Key::Down);
        app.key(Key::Down);
        assert!(app.stream().unwrap().id == 91);

        // A new stream above: the selection stays on 91
        let mut status = app.status.clone();
        status.streams.insert(0, stream(89, "input.CHAT"));
        app.update(status.clone());
        assert!(app.stream().unwrap().id == 91);
        // 91 gone: the row stays, clamped to the list
        status.streams.pop();
        app.update(status.clone());
        assert!(app.stream().unwrap().id == 90);
        status.streams.clear();
        app.update(status);
        assert!(app.stream().is_none());
        assert!(app.key(Key::Down).is_none());
        assert!(app.key(Key::Enter).is_none());
    }

    #[test]
    fn test_move_keys() {
        let mut app = app(vec![stream(90, "input.GAME"), stream(91, "headset")]);
        assert!(app.key(Key::Enter) == Some(Action::Send(Request::Move(90, Sink::Chat))));
        assert!(app.key(Key::Digit(3)) == Some(Action::Send(Request::Move(90, Sink::Global))));
        assert!(app.key(Key::Digit(0)).is_none());
        assert!(app.key(Key::Digit(4)).is_none());
        app.key(Key::Down);
        // Not on one of ours: Enter starts at GAME
        assert!(app.sink_of(app.stream().unwrap()).is_none());
        assert!(app.key(Key::Enter) == Some(Action::Send(Request::Move(91, Sink::Game))));
    }
}
