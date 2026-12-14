// The popup owns the cursor and order. AppKit owns the verified documents,
// private routes and unsent work, which outlive this disposable mod copy.
import { View, div } from "gpui-kit";
import { v_flex, h_flex, Input, InputState, Scrollbar, v_virtual_list, VirtualListScrollHandle } from "gpui-base";
import * as host from "herdr";
const { checking, props, closeOverlay, nextCommand, theme, window, settings } = host;

const send = (verb, scope = "") => host.lavishRequest(verb, scope);
const scopeOf = r => r?.lavish_scope;
const machine = r => r.machine || "Laptop";
const label = r => [r.id, machine(r), r.owner, r.page].filter(Boolean).join(" · ");
const unavailable = r => r.lost || r.unverified || r.replaced || (r.offline && !r.slot);
const HEIGHT = 61;

function age(time) {
  if (!Number.isFinite(time)) return "Unknown";
  const min = Math.floor((Date.now() - time) / 60000);
  return min < 1 ? "now" : min < 60 ? min + "m" : min < 1440 ? Math.floor(min/60) + "h" : Math.floor(min/1440) + "d";
}

// One entry per laptop-issued scope, including earlier retained pages. Only
// catalog and slot metadata changes rebuild the order. A redraw, arrow or
// change of displayed document doesn't scan or sort the collection.
class Reports {
  constructor() {
    this.query = "";
    this.catalog = new Map();
    this.held = [];
    this.rebuild();
  }

  replace(rows) {
    this.catalog = new Map(rows.filter(scopeOf).map(r => [scopeOf(r), r]));
    this.rebuild();
  }

  retain(held) {
    // Foundation does not promise stable JSON key order on a slot switch.
    if (held.length === this.held.length && held.every((r, i) => {
      const prior = this.held[i], keys = Object.keys(r);
      return keys.length === Object.keys(prior).length && keys.every(k => prior[k] === r[k]);
    })) return;
    this.held = held;
    this.rebuild();
  }

  rebuild() {
    this.byScope = new Map(this.catalog);
    // Bearings can move on to a new preferred page. Keep the exact older
    // page searchable without allowing it to masquerade as a current row.
    for (const r of this.held) {
      const current = !r.replaced && this.catalog.get(scopeOf(r));
      this.byScope.set(scopeOf(r), { ...r, ...current, earlier: !current });
    }
    this.all = Array.from(this.byScope.values(), r => {
      const time = Date.parse(r.lavish_updated_at);
      const search = [r.id, r.title, r.project, machine(r), r.agent, r.secondmate, r.owner, r.page]
        .filter(Boolean).join(" ").toLowerCase();
      return { ...r, search, time: Number.isFinite(time) ? time : -Infinity };
    });
    this.all.sort((a,b) => b.time - a.time || (scopeOf(a) < scopeOf(b) ? -1 : 1));
    this.filter(this.query);
  }

  filter(query) {
    this.query = query;
    this.rows = query ? this.all.filter(r => r.search.includes(query)) : this.all;
    this.positions = new Map();
    this.eligible = [];
    this.indices = new Map();
    this.rows.forEach((r, i) => {
      this.positions.set(scopeOf(r), i);
      if (unavailable(r)) return;
      this.indices.set(scopeOf(r), this.eligible.length);
      this.eligible.push(scopeOf(r));
    });
  }

  neighbor(anchor, step) {
    const at = this.indices.get(anchor), n = this.eligible.length;
    return this.eligible[at == null ? 0 : (at + step + n) % n];
  }
}

export default class Lavish extends View {
  init(_props, cx) {
    this.reports = new Reports();
    this.inputText = "";
    this.searching = this.chooseOnLoad = true;
    this.input = InputState.new({ placeholder: "Find task, agent, project or machine" });
    this.handle = cx.focus_handle();
    this.scroll = VirtualListScrollHandle.new();
    this.input.on("change", (_e, cx) => {
      // A space or case edit still takes ownership from a delayed open.
      // Only the exact panel request may clear the input without cancelling.
      const text = this.input.value();
      if (text === this.inputText) return;
      this.inputText = text;
      this.cancel(true);
      this.headerAction = null;
      this.reports.filter(text.trim().toLowerCase());
      this.select(this.reports.eligible[0]);
      this.chooseOnLoad = !this.highlight;
      cx.notify();
    });
    this.input.on("submit", (e, cx) => {
      if (!e.shift && !e.secondary && !host.lavishComposing?.()) this.pick(this.highlight);
      cx.notify();
    });
    if (checking()) return;
    this.input.focus();
    cx.spawn(async (cx) => {
      for (;;) {
        const value = await nextCommand();
        if (value.startsWith("{")) this.receive(JSON.parse(value));
        cx.notify();
      }
    });
    // Requests travel through the window queue after the copy becomes
    // addressable. The host joins an exact panel open, even if already done.
    this.refresh("initial");
    cx.timer.every(30000, () => {
      if (window()?.visible && Date.now() - this.started >= this.delay - 1000) this.refresh();
    });
  }

  refresh(verb = "refresh") {
    this.started = Date.now();
    this.delay = 30000;
    this.refreshing = true;
    send(verb);
  }

  cancel(supersede = false) {
    if (supersede || this.pending || this.external) send("cancel");
    this.pending = this.external = this.status = null;
    this.direct = false;
  }

  reveal() {
    const at = this.reports.positions.get(this.highlight);
    if (at == null) return;
    const y = this.scroll.offset().y;
    if (at * HEIGHT < y || (at + 1) * HEIGHT > y + this.scroll.viewport_size().height)
      this.scroll.scroll_to_item(at, "center");
  }

  select(scope) {
    this.chooseOnLoad = false;
    this.highlight = scope;
    this.reveal();
  }

  // Never advance Return to a different report just because a refresh
  // removed the selection. An exact panel target can precede its first row.
  reconcile(previous) {
    const index = this.reports;
    if (this.direct && this.pending) return;
    if (this.highlight && !index.indices.has(this.highlight)) {
      this.cancel();
      this.select(null);
      this.status = "Report changed. Select it again.";
    } else if (this.chooseOnLoad && this.updated && index.eligible.length) {
      this.select(index.eligible[0]);
    } else if (previous !== index.positions.get(this.highlight)) this.reveal();
  }

  receive(msg) {
    // The same scope can be selected twice with another intent between
    // them. Check at dequeue time, after any intervening local gesture.
    // Retained metadata still describes real views even if focus moved on.
    const current = msg.intent == null || host.lavishCurrent?.(msg.intent, msg.input || 0) !== false;
    if (!current && !msg.retained) return;
    if (msg.dismiss) return this.dismiss();
    if (msg.escape) return this.escape();
    if (msg.direction) return this.navigate(msg.direction === "next" ? 1 : -1, msg);
    if (msg.cancelled) {
      this.pending = this.external = this.status = null;
      this.direct = false;
    }
    if (msg.opening) {
      this.headerAction = this.external = this.status = null;
      this.direct = true;
      this.pending = msg.opening;
      if (!this.reports.indices.has(msg.opening)) {
        this.reports.filter("");
        this.inputText = "";
        this.input.set_value("");
      }
      this.select(msg.opening);
    }
    if (msg.search) {
      this.headerAction = null;
      this.searching = true;
      // The host already cancelled the switch. Echoing a cancellation here
      // would race the following capacity or browser offer on the same queue.
      this.pending = this.external = this.status = null;
      this.direct = false;
      this.input.focus();
      this.input.set_selected_range({ start: 0, end: this.input.value().length });
    }
    if (msg.error || msg.browser || msg.full || msg.fallback) {
      if (msg.scope && this.pending && this.pending !== msg.scope) return;
      this.external = msg.fallback || msg.full;
      this.pending = this.headerAction = null;
      this.direct = false;
      if (msg.invalid) this.select(null);
      this.status = msg.error || (msg.fallback ? "Open this report in the browser." :
        msg.full ? "Two reports open. Release one or use the browser." : "Unsent work stays here.");
    }
    const previous = this.reports.positions.get(this.highlight);
    if (msg.retained) {
      this.visible = msg.visible;
      this.compact = msg.compact;
      if (current) this.searching = msg.searching;
      this.reports.retain(msg.retained);
      if (current && (msg.restored || (this.visible && this.pending === this.visible && msg.activated))) {
        this.pending = this.external = this.status = null;
        this.direct = false;
        if (this.reports.indices.has(this.visible)) this.select(this.visible);
      }
    }
    if (msg.rows) {
      this.reports.replace(msg.rows);
      this.updated = msg.observed ?? Date.now();
      this.stale = msg.stale;
      this.offline = msg.machines.filter(m => m.error).map(m => m.name).join(", ");
    }
    if (msg.rows || msg.catalogError) {
      this.refreshing = !!msg.refreshing;
      this.failure = msg.catalogError;
      if (msg.reset) {
        this.reports.replace([]);
        this.updated = this.offline = null;
      }
      if (Date.now() - this.started > 1000) this.delay = 60000;
    }
    if (msg.rows || msg.retained || msg.reset) this.reconcile(previous);
  }

  pick(scope) {
    // A click carries the key drawn in an earlier frame. Recheck membership
    // here, and let the native side verify the current route before opening.
    if (this.reports.indices.has(scope)) this.open(scope);
  }

  open(scope, verb = "open") {
    if (!scope || (this.pending === scope && verb === "open")) return;
    this.headerAction = this.external = this.status = null;
    this.direct = false;
    this.pending = scope;
    if (this.reports.indices.has(scope)) this.select(scope);
    send(verb, scope);
  }

  navigate(step, msg = {}) {
    const anchor = msg.anchor || this.pending || this.external || (msg.web ? this.visible : this.highlight);
    const scope = this.reports.neighbor(anchor, step);
    if (scope) this.pick(scope);
  }

  dismiss() {
    this.cancel();
    closeOverlay(props().overlay);
  }

  escape() {
    if (this.external || this.pending) this.cancel();
    else if (this.input.value()) this.input.set_value("");
    else if (this.compact && this.searching && this.visible) this.open(this.visible, "return");
    else this.dismiss();
  }

  // Use the same actions and order for Tab and clicks. Slot buttons stay
  // outside the filtered list so even a nonmatching draft is recoverable.
  actions() {
    const buttons = new Map([["focus", () => send("search")]]);
    if (this.reports.eligible.length) {
      buttons.set("previous", () => this.navigate(-1));
      buttons.set("next", () => this.navigate(1));
    }
    const review = this.reports.byScope.get(this.visible);
    if (review && !review.replaced) buttons.set("browser", () => this.open(this.visible, "browser"));
    buttons.set("close", () => this.dismiss());
    if (this.reports.query) buttons.set("clear", () => this.input.set_value(""));
    if (this.external) {
      buttons.set("cancel", () => this.cancel());
      buttons.set("external", () => this.open(this.external, "browser"));
    }
    for (const r of this.reports.held) {
      if (!r.lost && !r.unverified) buttons.set("return-" + r.slot, () => this.open(scopeOf(r), "return"));
      buttons.set("release-" + r.slot, () => { this.cancel(); send("release", scopeOf(r)); });
    }
    buttons.set("refresh", () => this.refresh());
    return buttons;
  }

  key(e, cx) {
    const m = e.modifiers;
    if (m.platform || m.control || m.alt || (m.shift && e.key !== "tab") || host.lavishComposing?.()) return;
    if (e.key === "tab") {
      if (this.pending) this.cancel();
      const cycle = ["search", ...this.actions().keys()];
      const at = cycle.indexOf(this.headerAction || "search");
      const next = at + (m.shift ? -1 : 1);
      if (next === cycle.length && this.visible && !this.external) this.open(this.visible, "return");
      else {
        const item = cycle[(next + cycle.length) % cycle.length];
        this.headerAction = item === "search" ? null : item;
        if (this.headerAction) this.handle.focus();
        else this.input.focus();
      }
    } else if (this.headerAction && (e.key === "enter" || e.key === "space")) {
      if (!e.is_held) this.actions().get(this.headerAction)?.();
    } else if (e.key === "escape") this.escape();
    else if (e.key === "up" || e.key === "down") {
      this.cancel();
      if (this.reports.eligible.length) this.select(this.reports.neighbor(this.highlight, e.key === "up" ? -1 : 1));
    } else return;
    cx.stop_propagation();
    cx.notify();
  }

  row(r, t) {
    const scope = scopeOf(r), shown = this.visible === scope;
    const state = r.replaced ? "Re-enrolled" : r.lost ? "Exited" : r.unverified ? "Verifying" :
      r.offline ? "Offline" : r.ended ? "Ended" : r.agent || r.secondmate;
    const detail = [machine(r), state, r.slot && (shown ? "Viewing #" : "Open #") + r.slot].filter(Boolean).join(" · ");
    const title = [r.page, r.owner, r.title].filter(Boolean).join(" · ") || r.id;
    return v_flex().h(HEIGHT).w_full().flex_none().justify_center().rounded(7).px(9).gap(4)
      .border_1().border_color(this.highlight === scope ? t.accent : t.popover)
      .when(shown, el => el.bg(t.selected))
      .role("button").accessibility_label([r.id, detail, title, age(r.time)].join(" · "))
      .when(!unavailable(r), el => el.cursor_pointer().hover(s => s.bg(t.hover)))
      .child(h_flex().gap(7).items_center().text_size(11.5).text_color(t.muted)
        .child(div().flex_none().font_semibold().text_color(t.foreground).child(r.id))
        .child(div().flex_1().min_w(0).truncate().child(detail))
        .child(div().flex_none().child(age(r.time))))
      .child(div().w_full().truncate().text_size(14).child(title));
  }

  list(t) {
    const rows = this.reports.rows;
    const empty = this.failure ? "Reports unavailable" : !this.updated ? "Looking for reports…" :
      this.reports.query ? "No matches" : this.offline ? "No available reports" : "No reports yet";
    return v_flex().flex_1().min_h(0).w_full().relative().overflow_hidden().id("report-viewport")
      .on_size_change(({height}, cx) => {
        this.height = height / settings().zoom;
        this.reveal();
        cx.notify();
      })
      .when(!rows.length, el => el.child(div().p(12).text_color(t.muted).child(empty)))
      .when(!!rows.length && this.height > 0, el => el
        .child(v_virtual_list("reports", rows.length, HEIGHT, i => scopeOf(rows[i]),
          range => rows.slice(range.start, range.end).map(r => this.row(r, t)))
          .w_full().h(this.height).track_scroll(this.scroll)
          .on_item_click((scope, cx) => { this.pick(scope); cx.notify(); }))
        .child(Scrollbar.vertical("reports").absolute().inset_0()));
  }

  render() {
    const t = theme(), index = this.reports, buttons = this.actions();
    const review = index.byScope.get(this.visible);
    const rail = !this.compact || this.searching || !review;
    const action = (id, text, name = text) => div().id(id).h(26).px(6).rounded(5).flex_none()
      .flex().items_center().role("button").accessibility_label(name)
      .when(this.headerAction === id, el => el.bg(t.selected).border_1().border_color(t.accent))
      .when(!buttons.has(id), el => el.text_color(t.muted))
      .when(buttons.has(id), el => el.cursor_pointer().hover(s => s.bg(t.hover)).on_click((_e,cx) => {
        this.headerAction = null;
        this.actions().get(id)?.();
        cx.notify();
      })).child(text);
    const pending = index.byScope.get(this.pending), offer = index.byScope.get(this.external);
    const hint = this.pending ? "Opening " + (pending?.id || "report") + "…" :
      offer ? this.status + " " + label(offer) : this.status;
    const stale = this.failure || this.stale;
    const freshness = [this.updated && (stale ? "Last known · " : "Updated ") + age(this.updated),
      this.refreshing && "Refreshing…", this.offline && "Offline · " + this.offline].filter(Boolean).join(" · ");
    const state = review?.lost ? "Process exited" : review?.replaced ? "Installation or machine changed" :
      review?.unverified ? "Verifying…" : review?.changed ? "Review changed · Use browser" :
      review?.offline ? "Offline" : review?.ended ? "Ended · read only" : review?.earlier ? "Earlier report" :
      review?.waiting_for && review.active_step && !review.owner?.endsWith("/" + review.active_step) ?
        "Waiting for " + review.active_step + " · view its pane" : "";
    const title = review ? ["#" + review.slot, label(review), state].filter(Boolean).join(" · ") : "Choose a report";
    const small = this.width < 690;
    const direction = (step, name) => {
      const scope = index.neighbor(this.pending || this.external || this.highlight, step);
      return scope ? name + " · " + label(index.byScope.get(scope)) : name;
    };
    const column = v_flex().w(this.compact ? 520 : 310).max_w_full().h_full().flex_none().px(10).gap(5).bg(t.popover)
      .child(h_flex().items_center().flex_none().pt(7)
        .child(div().flex_1().pl(6).font_semibold().text_size(16).child("Reports · " + index.rows.length))
        .when(!!index.query, el => el.child(action("clear", "Clear search"))))
      .child(h_flex().h(36).items_center().flex_none().px(10).border_1().rounded(7).bg(t.background).border_color(t.accent)
        .on_mouse_down("left", (_e, cx) => { this.headerAction = null; this.cancel(); cx.notify(); })
        .child(Input.new(this.input).flex_1().h_full().text_size(13).text_color(t.foreground)))
      .child(this.list(t))
      .when(!!hint, el => el.child(div().flex_none().px(6).text_size(12).child(hint)))
      .when(!!offer, el => el.child(h_flex().flex_none().gap(3)
        .child(action("cancel", "Cancel"))
        .child(action("external", "Open " + offer.id + " in browser ↗", "Open " + label(offer) + " in browser"))))
      .children(index.held.map(r => h_flex().items_center().flex_none().gap(2)
        .child(action("return-" + r.slot, "Return to #" + r.slot, "Return to " + label(r)))
        .child(div().flex_1().min_w(0).truncate().text_color(t.muted).child(r.id))
        .child(action("release-" + r.slot, "Release", "Release " + label(r)))))
      .when(!!this.failure, el => el.child(div().px(6).flex_none().child(this.failure)))
      .child(h_flex().items_center().flex_none()
        .child(div().flex_1().min_w(0).truncate().pl(6).text_size(11.5).text_color(t.muted).child(freshness))
        .child(action("refresh", this.failure ? "Retry" : "Refresh")))
      .child(div().flex_none().px(6).pb(8).text_size(11.5).text_color(t.muted).child("↑ ↓  Choose     Return  Open     Esc  Back"));
    return v_flex().id("lavish-dialog").track_focus(this.handle).size_full().bg(t.background)
      .on_size_change(({width}, cx) => { this.width = width / settings().zoom; cx.notify(); })
      .text_size(12.5).text_color(t.foreground).on_key_down((e,cx) => this.key(e,cx))
      .child(h_flex().h(34).px(6).gap(3).items_center().flex_none().bg(t.raised)
        .child(action("focus", small ? "⌘L" : "Reports ⌘L", "Search reports ⌘L"))
        .child(div().flex_1().min_w(0).truncate().child(!rail && hint ? title + " · " + hint : title))
        .child(action("previous", small ? "⌃⌘↑" : "Previous ⌃⌘↑", direction(-1, "Previous newer report ⌃⌘↑")))
        .child(action("next", small ? "⌃⌘↓" : "Next ⌃⌘↓", direction(1, "Next older report ⌃⌘↓")))
        .when(buttons.has("browser"), el => el.child(action("browser", small ? "↗" : "Open in browser ↗", "Open " + label(review) + " in browser")))
        .child(action("close", small ? "× ⌘W" : "Dismiss ⌘W", "Dismiss Lavish ⌘W")))
      .child(h_flex().flex_1().min_h(0).when(rail, el => el.child(column))
        .child(v_flex().flex_1().min_w(0).items_center().justify_center().text_color(t.muted)
          .child(div().p(12).child(review?.lost ? "Review interrupted. Release before reloading." : "Select a report to read it."))));
  }
}
