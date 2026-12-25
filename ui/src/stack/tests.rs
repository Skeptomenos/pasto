use super::*;
use crate::fake::Fake;

type Stage = crate::stage::Stage<StackPanel>;

impl Stage {
    /// Opens the panel with these items of the sample history queued.
    fn queued(items: &[usize]) -> Self {
        let mut panel = StackPanel::new(Link::Cut);
        scenes::fill(&mut panel, items);
        let Link::Fake(fake) = &panel.link else { unreachable!() };
        let fake = fake.clone();
        Self::open(panel, view, (SIZE.0, SIZE.1), fake)
    }

    fn queue(&self) -> Vec<String> {
        self.rt.state.stack.items.iter().map(|item| item.id.clone()).collect()
    }
}

fn ids(at: &[usize]) -> Vec<String> {
    let fake = Fake::sample();
    at.iter().map(|&at| fake.items[at].id.clone()).collect()
}

#[test]
fn paste_next_takes_the_first_item_and_undo_puts_it_back() {
    let mut stage = Stage::queued(&[1, 2, 4]);
    assert!(stage.rt.find("undo").is_none());
    stage.click("paste-next");
    let pop = Request { paste_on_pop: Some(true), ..Request::new("stackPop") };
    assert_eq!(stage.sent(), [pop]);
    assert_eq!(stage.queue(), ids(&[2, 4]));
    stage.click("undo");
    assert_eq!(stage.sent(), [Request::new("stackUndo")]);
    assert_eq!(stage.queue(), ids(&[1, 2, 4]));
}

#[test]
fn paste_all_joins_with_the_chosen_separator() {
    let mut stage = Stage::queued(&[1, 4]);
    stage.click("join-button");
    stage.click("join-item1");
    let sent = stage.sent();
    assert_eq!(sent[0].command, "stackPasteAll");
    assert_eq!(sent[0].separator.as_deref(), Some("comma"));
    assert!(stage.queue().is_empty());
}

#[test]
fn dragging_a_row_moves_it_in_the_queue() {
    let mut stage = Stage::queued(&[1, 2, 4]);
    let rows: Vec<_> = ids(&[1, 4]).iter().map(|id| stage.at(&format!("queued-{id}"))).collect();
    stage.drag(rows[1], rows[0]);
    assert_eq!(stage.queue(), ids(&[4, 1, 2]));
}

#[test]
fn double_clicking_a_row_pastes_it_out_of_turn() {
    let mut stage = Stage::queued(&[1, 2, 4]);
    let id = ids(&[2]).remove(0);
    stage.double_click(&format!("queued-{id}"));
    assert_eq!(stage.sent(), [Request::on("paste", &id), Request::on("stackRemove", &id)]);
    assert_eq!(stage.queue(), ids(&[1, 4]));
}

#[test]
fn closing_stops_collecting_and_keeps_the_queue() {
    let mut stage = Stage::queued(&[1, 2]);
    stage.click("close-stack");
    assert_eq!(stage.sent(), [Request::new("stackStop")]);
    assert!(!stage.rt.state.open && !stage.rt.state.stack.is_active);
    assert_eq!(stage.queue().len(), 2);
}

#[test]
fn an_empty_queue_has_nothing_to_paste() {
    let mut stage = Stage::queued(&[]);
    stage.click("paste-next");
    stage.click("paste-all");
    assert!(stage.sent().is_empty());
}
