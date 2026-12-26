//! What whoever works on the machine wants shown: /run/rescue/status.json, every field optional.
//!
//!   {"jobs":   [{"title": "Copy the disk", "state": "running", "done": 1.2e9, "total": 8e9, "unit": "B", "rate": 2e8,
//!                "eta_s": 34, "note": "2 read errors", "mapfile": "/root/sda.map"}],
//!    "steps":  [{"title": "Partition", "state": "done"}, {"title": "Copy", "state": "running"}],
//!    "health": [{"label": "sda", "value": "38 °C", "level": "ok", "part": 0.5}],
//!    "log":    ["22:40 partitions made"]}
//!
//! state is waiting, running, done or failed; level is ok, warn or error; unit "B" counts bytes, any other is a word.
//! rate, as it changes, draws a graph; mapfile is one ddrescue writes; part, from 0 to 1, draws a gauge.
//! Write it to a file beside it and rename that, so that no half of it is ever read.
use serde::Deserialize;
use std::{fs, io::ErrorKind};

pub const PATH: &str = "/run/rescue/status.json";

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Status {
    pub steps: Vec<Step>,
    pub jobs: Vec<Job>,
    pub health: Vec<Health>,
    pub log: Vec<String>,
    /// Since it was written
    #[serde(skip)]
    pub age_secs: u64,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Job {
    pub title: String,
    pub state: String,
    pub done: Option<f64>,
    pub total: Option<f64>,
    pub unit: String,
    pub rate: Option<f64>,
    pub eta_s: Option<f64>,
    pub note: String,
    pub mapfile: String,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Health {
    pub label: String,
    pub value: String,
    pub level: String,
    pub part: Option<f64>,
}

#[derive(Debug, Default, Deserialize)]
#[serde(default)]
pub struct Step {
    pub title: String,
    pub state: String,
}

impl Status {
    /// None without a file; one that cannot be read says so on the screen, whoever writes it has to know.
    pub fn read(path: &str) -> Option<Self> {
        let text = match fs::read_to_string(path) {
            Err(e) if e.kind() == ErrorKind::NotFound => return None,
            Err(e) => return Some(Self::broken(&e.to_string())),
            Ok(text) => text,
        };
        let mut status: Self =
            serde_json::from_str(&text).unwrap_or_else(|e| Self::broken(&e.to_string()));
        status.age_secs = fs::metadata(path)
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| t.elapsed().ok())
            .map_or(0, |d| d.as_secs());
        Some(status)
    }

    fn broken(why: &str) -> Self {
        Status {
            health: vec![Health {
                label: "status.json".into(),
                value: why.into(),
                level: "error".into(),
                part: None,
            }],
            ..Default::default()
        }
    }
}

impl Job {
    /// From 0 to 1; None while nobody knows how much there is.
    pub fn fraction(&self) -> Option<f64> {
        let total = self.total.filter(|t| *t > 0.0)?;
        Some((self.done? / total).clamp(0.0, 1.0))
    }

    /// Seconds to go: as given, else from the rate.
    pub fn left(&self) -> Option<f64> {
        self.eta_s
            .or_else(|| Some((self.total? - self.done?) / self.rate.filter(|r| *r > 0.0)?))
            .filter(|s| *s >= 0.0 && s.is_finite())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn job(json: &str) -> Job {
        serde_json::from_str(json).unwrap()
    }

    #[test]
    fn the_time_left_is_as_given_or_from_the_rate() {
        assert_eq!(
            job(r#"{"done": 2, "total": 10, "rate": 2}"#).left(),
            Some(4.0)
        );
        assert_eq!(
            job(r#"{"done": 2, "total": 10, "rate": 2, "eta_s": 9}"#).left(),
            Some(9.0)
        );
        assert_eq!(job(r#"{"done": 2, "total": 10, "rate": 0}"#).left(), None);
    }

    #[test]
    fn progress_needs_a_total_and_stays_within_it() {
        assert_eq!(job(r#"{"done": 5}"#).fraction(), None);
        assert_eq!(job(r#"{"done": 5, "total": 0}"#).fraction(), None);
        assert_eq!(job(r#"{"done": 12, "total": 10}"#).fraction(), Some(1.0));
    }

    #[test]
    fn a_broken_file_is_shown_and_a_missing_one_is_not() {
        let path = std::env::temp_dir().join(format!("rescue-status-{}", std::process::id()));
        let path = path.to_str().unwrap();
        assert!(Status::read(path).is_none());
        fs::write(path, "{\"jobs\": [").unwrap();
        assert_eq!(Status::read(path).unwrap().health[0].level, "error");
        fs::remove_file(path).unwrap();
    }
}
