//! Which players this daemon paused, so a resume touches only those.

use std::collections::BTreeSet;

/// Playback state of an MPRIS player, as far as this daemon cares.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    Playing,
    Paused,
    Stopped,
}

/// The players paused by a "pause" command and not yet resumed.
#[derive(Debug, Default)]
pub struct Held(BTreeSet<String>);

impl Held {
    /// Remember every player that is playing and return the ones to pause.
    /// Players held by an earlier pause stay held.
    pub fn pause(
        &mut self,
        players: &[(String, Status)],
    ) -> Vec<String> {
        let playing: Vec<String> = players
            .iter()
            .filter(|(_, status)| *status == Status::Playing)
            .map(|(name, _)| name.clone())
            .collect();
        self.0.extend(playing.iter().cloned());
        playing
    }

    /// Forget everything held and return the players to play: only those
    /// still paused. One the user stopped or started meanwhile is left alone.
    pub fn resume(
        &mut self,
        players: &[(String, Status)],
    ) -> Vec<String> {
        let held = std::mem::take(&mut self.0);
        players
            .iter()
            .filter(|(name, status)| held.contains(name) && *status == Status::Paused)
            .map(|(name, _)| name.clone())
            .collect()
    }

    pub fn names(&self) -> Vec<&str> {
        self.0.iter().map(String::as_str).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(
        name: &str,
        status: Status,
    ) -> (String, Status) {
        (name.to_string(), status)
    }

    #[test]
    fn pauses_only_playing_and_resumes_only_those() {
        let mut held = Held::default();
        let to_pause = held.pause(&[
            p("firefox", Status::Playing),
            p("mpv", Status::Paused),
            p("spotify", Status::Stopped),
        ]);
        assert_eq!(to_pause, ["firefox"]);
        assert_eq!(held.names(), ["firefox"]);

        let to_play = held.resume(&[p("firefox", Status::Paused), p("mpv", Status::Paused)]);
        assert_eq!(to_play, ["firefox"]);
        assert!(held.names().is_empty());
    }

    #[test]
    fn resume_forgets_so_a_second_resume_does_nothing() {
        let mut held = Held::default();
        held.pause(&[p("mpv", Status::Playing)]);
        assert_eq!(held.resume(&[p("mpv", Status::Paused)]), ["mpv"]);
        assert!(held.resume(&[p("mpv", Status::Paused)]).is_empty());
    }

    #[test]
    fn resume_skips_players_that_changed_or_vanished() {
        let mut held = Held::default();
        held.pause(&[
            p("a", Status::Playing),
            p("b", Status::Playing),
            p("c", Status::Playing),
        ]);
        let to_play = held.resume(&[p("a", Status::Playing), p("b", Status::Stopped)]);
        assert!(to_play.is_empty());
    }

    #[test]
    fn a_second_pause_keeps_the_first_set() {
        let mut held = Held::default();
        held.pause(&[p("a", Status::Playing)]);
        let again = held.pause(&[p("a", Status::Paused), p("b", Status::Playing)]);
        assert_eq!(again, ["b"]);
        assert_eq!(held.names(), ["a", "b"]);
    }

    #[test]
    fn resume_without_pause_plays_nothing() {
        let mut held = Held::default();
        assert!(held.resume(&[p("a", Status::Paused)]).is_empty());
    }
}
