// Fork-only AppWindow tests included by `src/window.rs` (`mod tests`).

#[test]
fn closing_top_dialog_restores_focus_to_overlay_terminal() {
    in_own_process("restore_focus_overlay_terminal");
}

#[gpui::test]
fn restore_focus_overlay_terminal(cx: &mut gpui::TestAppContext) {
    use serde_json::json;
    if !running_alone("restore_focus_overlay_terminal") {
        return;
    }
    let (view, cx) = open_window(cx, "unused", "", json!({
        "id": "root", "type": "block", "content": { "tab": "active" }
    }));
    cx.update(|window, cx| view.update(cx, |this, cx| {
        this.live.insert("t1".into(), json!({"address": "t1", "state": "live"}));
        this.live.insert("t2".into(), json!({"address": "t2", "state": "live"}));
        this.model.add_space("sp1", "", "/tmp", crate::model::Tab::new("tb1", "", "p1", "t1"));
        this.sync(window, cx);

        // Plain modal dialog (no terminal): closing a dialog on top restores its frame focus.
        this.open_overlay("plain".into(), json!({ "kind": "dialog", "modal": true }), window, cx);
        let plain_focus = this.overlays.iter().find(|o| o.id == "plain").unwrap().focus.clone();
        this.open_overlay("top".into(), json!({ "kind": "dialog", "modal": true }), window, cx);
        assert!(!plain_focus.is_focused(window));
        this.close_overlay("top", window, cx);
        assert!(plain_focus.is_focused(window), "closing top dialog restores frame focus for non-terminal dialog");
        this.close_overlay("plain", window, cx);

        // Terminal-hosting modal dialog: closing a dialog on top restores focus to its TerminalView.
        this.open_overlay("scratch".into(), json!({
            "kind": "dialog",
            "width": 0.8,
            "height": 0.8,
            "layout": {
                "type": "column",
                "children": [
                    { "id": "scratch-term", "type": "block", "content": { "terminal": "t2" } }
                ]
            }
        }), window, cx);
        let scratch_focus = this.terms.values().find(|t| t.address == "t2").expect("overlay terminal attached").focus.clone();
        assert!(scratch_focus.is_focused(window), "open_overlay focuses overlay terminal");
        this.open_overlay("note".into(), json!({ "kind": "dialog", "modal": true }), window, cx);
        assert!(!scratch_focus.is_focused(window), "top dialog takes focus");
        this.close_overlay("note", window, cx);
        assert!(scratch_focus.is_focused(window), "closing top dialog restores focus to overlay terminal");
    }));
}

#[test]
fn terminal_paste_text_targets_terminal_without_touching_clipboard() {
    in_own_process("paste_text_and_selection_text");
}

#[gpui::test]
fn paste_text_and_selection_text(cx: &mut gpui::TestAppContext) {
    use gpui::ClipboardItem;
    use serde_json::json;
    if !running_alone("paste_text_and_selection_text") {
        return;
    }
    let (view, cx) = open_window(cx, "unused", "", json!({
        "id": "root", "type": "block", "content": { "tab": "active" }
    }));
    cx.update(|window, cx| {
        cx.write_to_clipboard(ClipboardItem::new_string("SENTINEL_CLIPBOARD".into()));
        view.update(cx, |this, cx| {
            this.live.insert("t1".into(), json!({"address": "t1", "state": "live"}));
            this.live.insert("t2".into(), json!({"address": "t2", "state": "live"}));
            this.live.insert("box/t3".into(), json!({"address": "box/t3", "state": "live"}));
            this.model.add_space("sp1", "", "/tmp", crate::model::Tab::new("tb1", "", "p1", "t1"));
            assert!(this.model.split("p1", crate::layout::Axis::Row, "p2", "t2"));
            assert!(this.model.split("p2", crate::layout::Axis::Row, "p3", "box/t3"));
            this.model.focus_pane("p1");
            this.sync(window, cx);

            // Enable bracketed paste and write text on t2 (unfocused pane) and remote box/t3.
            this.terms["p2"].view.read(cx).write_vt(b"\x1b[?2004hhello world\r\n");
            this.terms["p2"].view.update(cx, |v, cx| {
                v.selection_command("terminal.select", &json!({"at": {"row": 0, "col": 0}, "mode": "word"}), cx).unwrap();
            });
            this.terms["p3"].view.read(cx).write_vt(b"remote output\r\n");
            this.terms["p3"].view.update(cx, |v, cx| {
                v.selection_command("terminal.select", &json!({"at": {"row": 0, "col": 0}, "mode": "word"}), cx).unwrap();
            });

            // selectionText reads local and remote terminals synchronously without touching clipboard.
            assert_eq!(crate::mods::fork::selection_text_for(Some("t2"), window, cx).as_deref(), Some("hello"));
            assert_eq!(crate::mods::fork::selection_text_for(Some("box/t3"), window, cx).as_deref(), Some("remote"));

            // When a peek overlay shows the same address as a pane, the overlay's selection wins.
            this.open_overlay("peek-t2".into(), json!({
                "kind": "dialog",
                "width": 0.8,
                "height": 0.8,
                "layout": {
                    "type": "column",
                    "children": [{ "id": "peek-term", "type": "block", "content": { "terminal": "t2" } }]
                }
            }), window, cx);
            let peek_view = this.terms.iter().find(|(id, t)| *id != "p2" && t.address == "t2").unwrap().1.view.clone();
            peek_view.read(cx).write_vt(b"overlay text\r\n");
            // A focused peek with no selection must not expose the pane's old quote.
            assert_eq!(crate::mods::fork::selection_text_for(Some("t2"), window, cx), None);
            peek_view.update(cx, |v, cx| {
                v.mark_shown();
                v.selection_command("terminal.select", &json!({"at": {"row": 0, "col": 0}, "mode": "word"}), cx).unwrap();
            });
            this.terms["p2"].view.read(cx).mark_shown();
            assert_eq!(crate::mods::fork::selection_text_for(Some("t2"), window, cx).as_deref(), Some("overlay"));
            assert_eq!(crate::mods::fork::selection_text_for(None, window, cx).as_deref(), Some("overlay"));
            this.close_overlay("peek-t2", window, cx);
            assert_eq!(crate::mods::fork::selection_text_for(Some("t2"), window, cx).as_deref(), Some("hello"));

            // terminal.paste with {terminal, text} sends bracketed bytes (allowing \n and \t) to t2, not focused t1.
            this.run("terminal.paste", json!({"terminal": "t2", "text": "> hello\n\n\tfix it\n"}), window, cx);
            assert_eq!(this.terms["p1"].view.read(cx).take_sent(), Vec::<u8>::new());
            assert_eq!(this.terms["p2"].view.read(cx).take_sent(), b"\x1b[200~> hello\n\n\tfix it\n\x1b[201~");

            // Control characters (ESC, CR, Ctrl-C, C1 CSI) must be rejected without writing to the PTY.
            for bad in ["bad\x1b[201~inject", "bad\rsubmit", "bad\x03ctrlc", "bad\u{009b}201~c1"] {
                let res = this.run_as("terminal.paste", json!({"terminal": "t2", "text": bad}), false, window, cx);
                assert!(res.get("error").is_some(), "expected control-char error for {bad:?}, got {res}");
                assert_eq!(this.terms["p2"].view.read(cx).take_sent(), Vec::<u8>::new());
            }

            assert_eq!(cx.read_from_clipboard().and_then(|c| c.text()).as_deref(), Some("SENTINEL_CLIPBOARD"));
        });
    });
}

#[cfg(target_os = "macos")]
#[test]
fn lavish_from_the_palette_preserves_the_originating_pane() {
    in_own_process("lavish_dialog");
}

#[cfg(target_os = "macos")]
#[gpui::test]
fn lavish_dialog(cx: &mut gpui::TestAppContext) {
    use serde_json::json;
    if !running_alone("lavish_dialog") { return; }
    cx.update(gpui_base::init);
    let (view, cx) = open_window(cx, "unused", "", json!({
        "id": "main", "type": "block", "content": { "tab": "active" }
    }));
    view.update_in(cx, |this, window, cx| {
        this.model.add_space("s1", "one", "", crate::model::Tab::new("a", "a", "pa", "t1"));
        this.sync(window, cx);
        this.run("mod.open", json!({"name":"shipyard-lavish"}), window, cx);
    });
    cx.run_until_parked();
    let copy = view.update_in(cx, |this, window, _| {
        let o = this.overlays.last().expect("a dialog without a sidebar");
        assert_eq!((o.size.width, o.size.height), (0.8, 0.8));
        assert!(!this.pane_term("pa").unwrap().focus.is_focused(window));
        let copy = &this.copies[&o.slot];
        assert!(copy.root.is_some());
        copy.id
    });
    // Use the actual mod queue and rendered dialog. A direction from the
    // native responder must pick the older report without reaching the pane.
    let rows = json!({"machines":[], "rows":[
        {"id":"EMPTY"},
        {"id":"TIDE-24","lavish_scope":"a".repeat(64),"lavish_updated_at":"2026-04-01T00:00:00Z"},
        {"id":"TIDE-25","lavish_scope":"b".repeat(64),"lavish_updated_at":"2026-04-02T00:00:00Z"}
    ]});
    assert!(crate::mods::send_command_to(copy, &rows.to_string()));
    assert!(crate::mods::send_command_to(copy, r#"{"direction":"next"}"#));
    // No native host owns this test window. A tagged reply from an old
    // installation must fail the private synchronous check at dequeue.
    assert!(crate::mods::send_command_to(copy, r#"{"intent":42,"cancelled":true}"#));
    cx.run_until_parked();
    cx.update(|window, cx| window.draw(cx).clear(cx));
    view.update_in(cx, |this, window, cx| {
        let root = this.copies[&this.overlays.last().unwrap().slot].root.as_ref().unwrap();
        let script = root.read(cx).content().clone().downcast::<herdr_shell::ScriptView>().unwrap();
        let tree = script.read(cx).snapshot().unwrap().debug_tree();
        assert!(tree.contains("Reports · 2") && tree.contains("Opening TIDE-24"));
        assert!(!this.pane_term("pa").unwrap().focus.is_focused(window));
    });
    assert!(crate::mods::send_command_to(copy, r#"{"cancelled":true}"#));
    cx.run_until_parked();
    cx.update(|_, cx| crate::keys::install(Vec::new(), cx));
    cx.simulate_keystrokes("j k x escape");
    cx.run_until_parked();
    view.update_in(cx, |this, window, cx| {
        assert!(!this.pane_term("pa").unwrap().focus.is_focused(window));
        assert_eq!(this.overlays.len(), 1, "first Escape clears a nonempty search");
        // The dialog's native documents survive dismissal. A control
        // response must never promise an exit before a user could cancel it.
        super::lavish::TEST_RETAINED.set(true);
        for name in ["app.quit", "app.restart", "app.update"] {
            let reply = this.run_as(name, json!({}), false, window, cx);
            assert!(reply["error"].as_str().is_some_and(|s| s.contains("Lavish")), "{name}: {reply}");
        }
        super::lavish::TEST_RETAINED.set(false);
        this.run_key("tab.close", json!({}), window, cx);
        assert!(this.overlays.is_empty());
        assert!(this.pane_term("pa").unwrap().focus.is_focused(window));
    });
    assert!(!crate::mods::send_command_to(copy, "{}"));
}
