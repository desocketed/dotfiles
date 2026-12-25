//! Draws the app.

use ratatui::Frame;
use ratatui::layout::Constraint;
use ratatui::layout::Layout;
use ratatui::style::Modifier;
use ratatui::style::Style;
use ratatui::text::Line;
use ratatui::widgets::Block;
use ratatui::widgets::LineGauge;
use ratatui::widgets::List;
use ratatui::widgets::ListState;
use ratatui::widgets::Paragraph;

use crate::app::App;
use crate::app::balance;

pub fn draw(
    frame: &mut Frame,
    app: &App,
) {
    let [base, mix, sinks, streams, help] = Layout::vertical([
        Constraint::Length(1),
        Constraint::Length(3),
        Constraint::Length(5),
        Constraint::Min(3),
        Constraint::Length(1),
    ])
    .areas(frame.area());

    let base_text = match (app.status.connected, &app.error) {
        (_, Some(error)) => format!("error: {error}"),
        (true, None) => "base station connected".into(),
        (false, None) => "base station not connected".into(),
    };
    frame.render_widget(Paragraph::new(base_text), base);

    // Empty at all game, full at all chat, half at the centre
    let mix_status = app.status.mix;
    frame.render_widget(
        LineGauge::default()
            .block(Block::bordered().title(" mix "))
            .ratio(f64::from(balance(mix_status) + 100) / 200.0)
            .label(format!(
                "game {}%  chat {}%",
                mix_status.game, mix_status.chat
            )),
        mix,
    );

    let sink_lines: Vec<Line> = app
        .status
        .sinks
        .iter()
        .enumerate()
        .map(|(at, (sink, id, name))| {
            Line::from(format!("{} {sink:<6} {name} (node {id})", at + 1))
        })
        .collect();
    frame.render_widget(
        Paragraph::new(sink_lines).block(Block::bordered().title(" sinks ")),
        sinks,
    );

    let stream_lines: Vec<Line> = app
        .status
        .streams
        .iter()
        .map(|stream| {
            let to = match (app.sink_of(stream), &stream.target) {
                (Some(sink), _) => sink.to_string(),
                (None, Some(target)) => target.clone(),
                (None, None) => "-".into(),
            };
            Line::from(format!("{:<24} -> {to}", stream.name))
        })
        .collect();
    let mut state = ListState::default().with_selected(app.row());
    frame.render_stateful_widget(
        List::new(stream_lines)
            .block(Block::bordered().title(" streams "))
            .highlight_style(Style::new().add_modifier(Modifier::REVERSED)),
        streams,
        &mut state,
    );

    frame.render_widget(
        Paragraph::new("left/right mix  up/down stream  enter next sink  1-3 sink  q quit"),
        help,
    );
}
