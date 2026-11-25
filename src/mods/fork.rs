//! Read the selected text directly from the view used by the terminal commands.
//! A peek without a selection must never return a quote from the pane underneath.

use super::*;

pub(crate) fn selection_text_for(address: Option<&str>, window: &gpui::Window, cx: &App) -> Option<String> {
    terminal_view(address.filter(|s| !s.is_empty()), window, cx)?.selection_text()
}

pub(super) fn selection_text_host(a: &herdr_shell::HostArguments) -> herdr_shell::HostResult {
    let address = match a.get(0) {
        None | Some(HostValue::Null) => None,
        Some(HostValue::Str(s)) => Some(s.as_str()),
        Some(_) => return Err(HostError::new("selectionText: terminal must be a string")),
    };
    let text = herdr_shell::with_current(|window, cx| selection_text_for(address, window, cx)).flatten();
    Ok(text.map(HostValue::Str).unwrap_or(HostValue::Null))
}
