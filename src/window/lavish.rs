//! Fork-private presentation of the Shipyard mod's selected review.
//! WebKit owns the responder and document. GPUI owns the surrounding dialog,
//! including closure, stack order and returning focus to a surviving pane.

use super::*;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use std::cell::Cell;
use std::ffi::{CStr, CString, c_char, c_void};
use std::os::unix::ffi::OsStrExt;
use std::ptr::NonNull;

const MOD: &str = "shipyard-lavish";

thread_local! {
    // The host has one visible review across windows. Its GPUI attachment
    // must die before reusing the retained WKWebView in another window.
    static SURFACE: RefCell<Option<Surface>> = const { RefCell::new(None) };
    // Skip native handles and filesystem paths during ordinary terminal frames.
    // The former parent still needs one final update when its overlay disappears.
    static MOUNTED: Cell<Option<WindowId>> = const { Cell::new(None) };
}

/// The focus handle belongs to this attachment, not the disposable mod input.
struct Surface {
    copy: u64,
    web: NonNull<c_void>,
    // The handle may still be focused during the first frame after WebKit
    // asks us to drop the attachment. Keep its identity until that frame.
    view: Option<NativeView>,
    focus: FocusHandle,
    compact: bool,
}

unsafe extern "C" {
    fn sy_registration(copy: u64) -> i64;
    fn sy_surface(copy: u64, focus: *mut bool) -> *mut c_void;
    fn sy_on_unverified(detach: extern "C" fn(*mut c_void));
    fn sy_cancel_reload_focus();
    fn sy_has_reviews() -> bool;
    fn sy_mount(
        parent: *mut c_void,
        copy: u64,
        path: *const c_char,
        notify: extern "C" fn(u64, *const c_char),
        compact: bool,
        covered: bool,
    );
    fn sy_request(copy: u64, action: *const c_char, scope: *const c_char);
    fn sy_reserve(copy: u64, panel: bool, selection: *const c_char) -> u64;
    fn sy_current(copy: u64, intent: u64, input: u64) -> bool;
    fn sy_escape(copy: u64) -> bool;
    fn sy_composing(copy: u64) -> bool;
}

/// Private wire format. Neither the panel nor the picker can pass a URL,
/// an editor grant or executable arguments to the WebKit process.
pub(crate) fn selection(action: &str, scope: &str, ticket: &str, handle: &str) -> Option<String> {
    let hex = |s: &str| {
        s.len() == 64
            && s.bytes()
                .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
    };
    let retained = !handle.is_empty()
        && !handle.starts_with('0')
        && handle.parse::<u64>().is_ok()
        && handle.bytes().all(|c| c.is_ascii_digit());
    let valid = match action {
        "search" | "cancel" | "refresh" => {
            scope.is_empty() && ticket.is_empty() && handle.is_empty()
        }
        "panel" => {
            hex(scope) && ((ticket.is_empty() && handle.is_empty()) || (hex(ticket) && retained))
        }
        "isolate" | "recycle" => hex(scope) && hex(ticket) && retained,
        "return" => hex(scope) && (ticket.is_empty() || hex(ticket)) && retained,
        "open" | "browser" => hex(scope) && (ticket.is_empty() || hex(ticket)) && handle.is_empty(),
        _ => false,
    };
    valid.then(|| format!("{scope}:{ticket}:{handle}"))
}

pub(crate) fn registration(copy: u64) -> i64 {
    // SAFETY: main-thread only. Exposes a change counter, never a descriptor.
    unsafe { sy_registration(copy) }
}

// These synchronous, picker-only calls run on GPUI's main thread. Keep
// list reads independent of selection changes in either message queue.
pub(crate) fn reserve(copy: u64, action: &str, scope: &str) -> u64 {
    let selection = match action {
        "panel" | "open" | "return" | "browser" => CString::new(scope).ok(),
        "cancel" | "search" => None,
        _ => return 0,
    };
    // SAFETY: the host copies the optional selection before returning.
    unsafe {
        sy_reserve(
            copy,
            action == "panel",
            selection.as_ref().map_or(std::ptr::null(), |s| s.as_ptr()),
        )
    }
}

pub(crate) fn current(copy: u64, intent: u64, input: u64) -> bool {
    // SAFETY: reads main-thread counters without reentering the mod.
    unsafe { sy_current(copy, intent, input) }
}

pub(crate) fn composing(copy: u64) -> bool {
    // SAFETY: reads the event monitor's snapshot, never calls into GPUI.
    unsafe { sy_composing(copy) }
}

// GPUI's test platform has no NSWindow. Inject only the native pool's
// occupancy bit so control tests still exercise the actual command path.
#[cfg(test)]
thread_local! { pub(super) static TEST_RETAINED: Cell<bool> = const { Cell::new(false) }; }

pub(crate) fn has_reviews() -> bool {
    #[cfg(test)]
    if TEST_RETAINED.get() {
        return true;
    }
    // SAFETY: only the main-thread app and window handlers inspect the pool.
    unsafe { sy_has_reviews() }
}

/// Only the first exit command owns the sheet. Ignore other exit commands
/// until it resolves. Losing the sheet or its window cancels the operation.
pub(super) fn confirm_exit(name: &str, window: &mut Window, cx: &mut Context<AppWindow>) {
    thread_local! { static CONFIRMING: Cell<bool> = const { Cell::new(false) }; }
    if CONFIRMING.replace(true) {
        return;
    }
    let (title, action) = match name {
        "app.restart" => ("Restart with Lavish reports open?", "Restart"),
        "app.update" => (
            "Update and restart with Lavish reports open?",
            "Update and Restart",
        ),
        _ => ("Quit with Lavish reports open?", "Quit"),
    };
    let answer = window.prompt(
        PromptLevel::Warning,
        title,
        Some("Unsent comments and attachments may be lost."),
        &[PromptButton::cancel("Cancel"), PromptButton::new(action)],
        cx,
    );
    let name = name.to_owned();
    cx.spawn_in(window, async move |this, cx| {
        let confirmed = matches!(answer.await, Ok(1));
        CONFIRMING.set(false);
        if confirmed {
            // The original command has returned. Report any relaunch failure
            // here without writing to a subsequent command's reply slot.
            let _ = this.update_in(cx, |this, window, cx| {
                if let Err(error) = this.finish_exit(&name, window, cx) {
                    this.command_error(&name, &error, window, cx);
                }
            });
        }
    })
    .detach();
}

// WebKit and task completions come back on the main queue. Only this copy
// receives the result. A reloaded mod cannot inherit an old activation.
extern "C" fn notify(copy: u64, json: *const c_char) {
    // SAFETY: the host lends a NUL-terminated UTF-8 string for this call.
    if let Ok(text) = unsafe { CStr::from_ptr(json) }.to_str() {
        mods::send_command_to(copy, text);
    }
}

// WebKit's commit callback runs on this same main thread between GPUI
// frames. Drop only its own attachment, leaving the retained view alive.
extern "C" fn detach_unverified(web: *mut c_void) {
    let view = SURFACE.with_borrow_mut(|slot| {
        slot.as_mut()
            .filter(|surface| surface.web.as_ptr() == web)
            .and_then(|surface| surface.view.take())
    });
    drop(view);
}

fn review_keys() -> Div {
    div()
        .key_context("LavishReview")
        // WebKit can pass unused keys back to GPUI. Keep these
        // out of the terminal, preserving custom close bindings.
        .on_action(|action: &ShellAction, _, cx| {
            if !action.id().starts_with("terminal.") {
                cx.propagate();
            }
        })
}

impl AppWindow {
    pub(super) fn lavish_escape(&self) -> bool {
        let Some(overlay) = self.overlays.iter().rev().find(|o| o.kind.modal_keys()) else {
            return false;
        };
        self.copies.get(&overlay.slot).is_some_and(|copy| {
            copy.inst.name == MOD
                // SAFETY: main-thread dispatch. A test window without an
                // AppKit mount still exercises the picker via its queue.
                && (unsafe { sy_escape(copy.id) }
                    || mods::send_command_to(copy.id, r#"{"escape":true}"#))
        })
    }

    pub(super) fn sync_lavish(&self, window: &mut Window, cx: &mut App) -> u64 {
        let found = self.overlays.iter().rev().find_map(|overlay| {
            let copy = self.copies.get(&overlay.slot)?;
            (copy.inst.name == MOD
                && copy.root.is_some()
                && overlay.kind == OverlayKind::Dialog
                && overlay.size.width == 0.8
                && overlay.size.height == 0.8
                && !overlay.bare)
                .then_some((copy.id, overlay))
        });
        let (copy, covered) = found.map_or((0, false), |(id, overlay)| {
            (id, self.overlays.last().is_some_and(|o| o.id != overlay.id))
        });
        let id = Window::window_handle(window).window_id();
        if copy == 0 && MOUNTED.get() != Some(id) {
            return 0;
        }
        let Ok(handle) = HasWindowHandle::window_handle(window) else {
            return 0;
        };
        let RawWindowHandle::AppKit(mac) = handle.as_raw() else {
            return 0;
        };
        MOUNTED.set((copy != 0).then_some(id));
        let compact = window.viewport_size().width * 0.8 - px(2.) - settings::z(310.) <= px(860.);
        let record = mods::mods_dir().join("shipyard-status/.shipyard.json");
        let Ok(path) = CString::new(record.as_os_str().as_bytes()) else {
            return 0;
        };
        // SAFETY: on the window thread, with the parent borrowed for this
        // call. The native host keeps only a weak reference to the NSView.
        unsafe {
            sy_mount(
                mac.ns_view.as_ptr(),
                copy,
                path.as_ptr(),
                notify,
                compact,
                covered,
            );
            sy_on_unverified(detach_unverified);
        }
        SURFACE.with_borrow_mut(|slot| {
            // During detachment GPUI can still point to the old handle,
            // then AppWindow::restore_focus chooses the dialog frame. Other
            // controls share the same NSView but supersede the handoff.
            if !slot.as_ref().is_some_and(|s| s.focus.is_focused(window))
                && found.is_some_and(|(_, overlay)| !overlay.focus.is_focused(window))
            {
                // SAFETY: only the mounted host on this window thread is affected.
                unsafe { sy_cancel_reload_focus() };
            }
            let mut focus = false;
            // SAFETY: the pool holds the returned view on this same main thread.
            let web = NonNull::new(unsafe { sy_surface(copy, &mut focus) });
            let Some(web) = web else {
                *slot = None;
                return;
            };
            if slot
                .as_ref()
                .is_none_or(|s| s.copy != copy || s.web != web || s.view.is_none())
            {
                *slot = None;
                // SAFETY: SURFACE owns the only attachment. Dropping it first
                // also detaches a retained view from any previous hierarchy.
                let Ok(view) = (unsafe { NativeView::new(web, window, cx) }) else {
                    mods::send_command_to(
                        copy,
                        r#"{"error":"Web view unavailable. Use Open in browser."}"#,
                    );
                    return;
                };
                *slot = Some(Surface {
                    copy,
                    web,
                    focus: view.focus_handle(cx),
                    view: Some(view),
                    compact,
                });
            }
            if let Some(surface) = slot {
                surface.compact = compact;
                if focus {
                    surface.focus.focus(window, cx);
                }
            }
        });
        copy
    }

    // Paint inside the clipped dialog, above its placeholder and alongside
    // the mod, so unconsumed body keys cannot bubble to its search handler.
    pub(super) fn lavish_surface(&self, overlay: &Overlay) -> Option<AnyElement> {
        let copy = self.copies.get(&overlay.slot)?.id;
        SURFACE.with_borrow(|slot| {
            let surface = slot.as_ref().filter(|s| s.copy == copy)?;
            let rail = if surface.compact {
                px(0.)
            } else {
                settings::z(310.)
            };
            Some(
                review_keys()
                    .absolute()
                    .top(settings::z(34.))
                    .bottom_0()
                    .left(rail)
                    .right_0()
                    .child(surface.view.clone()?)
                    .into_any_element(),
            )
        })
    }

    pub(super) fn lavish_request(
        &mut self,
        sender: Option<u64>,
        action: &str,
        scope: &str,
        intent: u64,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        // Use the same singleton as the palette. Opening the dialog creates
        // its mod copy synchronously, before we hand a selection to WebKit.
        if sender.is_none() && !self.overlays.iter().any(|o| o.id == format!("mod-{MOD}")) {
            self.run("mod.open", json!({"name": MOD}), window, cx);
        }
        let copy = self.sync_lavish(window, cx);
        if copy == 0
            || sender.is_some_and(|id| id != copy)
            || (intent != 0 && !current(copy, intent, 0))
        {
            return;
        }
        if sender.is_none() && selection("panel", scope, "", "").is_none() {
            return;
        }
        let (Ok(action), Ok(scope)) = (CString::new(action), CString::new(scope)) else {
            return;
        };
        // SAFETY: both strings live until sy_request copies their values.
        unsafe { sy_request(copy, action.as_ptr(), scope.as_ptr()) }
    }
}

#[cfg(test)]
mod tests {
    use super::{ShellAction, review_keys};
    use gpui::prelude::*;
    use gpui::{Context, FocusHandle, KeyBinding, TestAppContext, Window, div};

    #[test]
    fn only_the_private_selection_format_can_reach_webkit() {
        let scope = "a".repeat(64);
        let ticket = "0".repeat(64);
        assert!(super::selection("open", &scope, &ticket, "").is_some());
        assert!(super::selection("recycle", &scope, &ticket, "1").is_some());
        assert!(super::selection("isolate", &scope, &ticket, "1").is_some());
        assert!(super::selection("panel", &scope, "", "").is_some());
        assert!(super::selection("panel", &scope, &ticket, "1").is_some());
        for (action, key, proof, handle) in [
            ("present", scope.as_str(), "", ""),
            ("panel", &scope, &ticket, ""),
            ("release", &scope, "", "1"),
            ("recycle", &scope, "", "1"),
            ("recycle", &scope, &ticket, "0"),
            ("open", &scope, &ticket, "1"),
            ("return", &scope, &ticket, ""),
            ("isolate", &scope, "", "1"),
            ("isolate", &scope, &ticket, ""),
            ("browser", &scope, &ticket, "1"),
            ("open", &scope, "https://example.invalid", ""),
            ("open", &scope, &ticket, "1:2"),
            ("open", "file:///tmp/report", "", ""),
            ("cancel", &scope, "", ""),
        ] {
            assert!(super::selection(action, key, proof, handle).is_none());
        }
    }

    // Stand in for the native child after WebKit has declined a keystroke.
    // The overlay sees only actions the production wrapper propagates.
    #[gpui::test]
    fn lavish_keys_isolate_escape_and_terminal_actions(cx: &mut TestAppContext) {
        struct OverlayProbe {
            focus: FocusHandle,
            received: Vec<String>,
        }
        impl Render for OverlayProbe {
            fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
                div()
                    .key_context("Overlay")
                    .on_action(cx.listener(|this, a: &ShellAction, _, _| {
                        this.received.push(a.id().to_owned())
                    }))
                    .child(review_keys().child(div().track_focus(&self.focus)))
            }
        }
        let (view, cx) = cx.add_window_view(|window, cx| {
            let focus = cx.focus_handle();
            focus.focus(window, cx);
            OverlayProbe {
                focus,
                received: Vec::new(),
            }
        });
        cx.update(|_, cx| {
            crate::keys::install(
                vec![
                    KeyBinding::new("cmd-k", ShellAction::new("overlay.close"), None),
                    KeyBinding::new("cmd-v", ShellAction::new("terminal.paste"), None),
                ],
                cx,
            )
        });
        cx.run_until_parked();
        cx.simulate_keystrokes("escape cmd-v");
        cx.run_until_parked();
        view.update_in(cx, |view, _, _| assert!(view.received.is_empty()));
        cx.simulate_keystrokes("cmd-k");
        cx.run_until_parked();
        view.update_in(cx, |view, _, _| {
            assert_eq!(view.received, ["overlay.close"])
        });
    }
}
