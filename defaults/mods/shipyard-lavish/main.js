// The fork supplies a disposable GPUI dialog. The retained web views live
// outside it. These rows contain no review URLs or enrollment credentials.
import { View, div } from "gpui-kit";
import { v_flex, h_flex, Input, InputState, ScrollHandle } from "gpui-base";
import * as host from "herdr";
const { checking, props, closeOverlay, nextCommand, theme, window } = host;

const send = (verb, scope = "") => host.lavishRequest(verb, scope);
const close = () => closeOverlay(props().overlay);
const scopeOf = r => r?.lavish_scope;
const machine = r => r.machine || "Laptop";
const searchKey = r => [r.id, r.title, r.project, machine(r)].join(" ").toLowerCase();
const byTime = r => Date.parse(r.lavish_updated_at) || 0;
const groups = ["Waiting on me", "Working", "Active", "Later", "History", "Open here"];
const historyGroup = groups.indexOf("History");
const retainedGroup = groups.indexOf("Open here");

function section(r) {
  if (r.group === "needs_you") return 0;
  if (r.group === "snoozed") return 3;
  if (r.group !== "active") return historyGroup;
  return ["working", "starting"].includes(r.terminal_status) ? 1 : 2;
}

function age(value) {
  const min = Math.floor((Date.now() - Date.parse(value)) / 60000);
  if (!Number.isFinite(min)) return "";
  return min < 1 ? "now" : min < 60 ? min + "m" : min < 1440 ? Math.floor(min/60) + "h" : Math.floor(min/1440) + "d";
}

function entries(rows, retained, query, onlyReports, history) {
  const buckets = groups.map(() => []);
  const seen = new Set();
  for (const r of rows) {
    if (!searchKey(r).includes(query) || (onlyReports && !scopeOf(r))) continue;
    const index = section(r);
    if (index === historyGroup && !history && !query) continue;
    if (scopeOf(r) && seen.has(scopeOf(r))) continue;
    buckets[index].push(r);
    if (scopeOf(r)) seen.add(scopeOf(r));
  }
  // A new preferred report may replace a row while an older one still owns
  // an unsent message. Always leave a route back to that exact document.
  for (const r of retained) if (!seen.has(scopeOf(r))) buckets[retainedGroup].push(r);
  return buckets.flatMap((list, i) => {
    if (i === 0) list.sort((a,b) => Date.parse(a.waiting_since) - Date.parse(b.waiting_since));
    else list.sort((a,b) => byTime(b) - byTime(a) || searchKey(a).localeCompare(searchKey(b)));
    return list.length ? [{ heading: groups[i], count: list.length }, ...list] : [];
  });
}

export default class Lavish extends View {
  init(_props, cx) {
    this.rows = [];
    this.retained = [];
    this.query = "";
    this.searching = true;
    this.status = "Looking for reports…";
    this.input = InputState.new({ placeholder: "Find task, project or machine" });
    this.handle = cx.focus_handle();
    this.scroll = ScrollHandle.new();
    this.input.on("change", (_e, cx) => {
      const next = this.input.value().trim().toLowerCase();
      if (next === this.query) return;
      this.query = next;
      this.headerAction = null;
      this.cancel();
      this.chooseFirst();
      cx.notify();
    });
    this.input.on("submit", (_e, cx) => { this.open(this.highlight); cx.notify(); });
    if (checking()) return;
    this.input.focus();
    cx.spawn(async (cx) => {
      for (;;) {
        const value = await nextCommand();
        if (value.startsWith("{")) this.receive(JSON.parse(value));
        cx.notify();
      }
    });
    // Wait for this copy to become visible before the first native reply.
    cx.timer.after(80, () => this.refresh());
    // The mod runtime drops these timers with this overlay. A reply
    // redraws the picker. Hidden copies and idle clocks need no frames.
    cx.timer.every(30000, () => {
      if (window()?.visible && Date.now() - this.started >= this.delay - 1000) this.refresh();
    });
  }

  refresh() {
    this.started = Date.now();
    this.delay = 30000;
    send("refresh");
  }

  cancel() {
    this.pending = this.external = null;
    this.status = "";
    send("cancel");
  }

  list() { return entries(this.rows, this.retained, this.query, this.onlyReports, this.history); }
  // "Open here" keeps the route to a draft even while filtering. Return
  // must still obey the query, and never open an unrelated pinned row.
  choices() { return this.list().filter(r => scopeOf(r) && searchKey(r).includes(this.query)); }
  chooseFirst() {
    const options = this.choices();
    const first = options.find(r => r.group === "needs_you") ||
      options.reduce((best, r) => !best || byTime(r) > byTime(best) ? r : best, null);
    this.highlight = scopeOf(first);
  }

  receive(msg) {
    if (msg.dismiss) return close();
    if (msg.cancelled) this.pending = this.external = this.status = null;
    if (msg.opening) {
      this.external = this.headerAction = null;
      this.pending = this.highlight = msg.opening;
      this.status = "Opening…";
    }
    if (msg.escape) return this.escape();
    if (msg.search) {
      this.headerAction = null;
      this.searching = true;
      this.cancel();
      this.input.focus();
      this.input.set_selected_range({ start: 0, end: this.input.value().length });
    }
    if (msg.error || msg.browser || msg.full || msg.fallback) {
      // A browser offer belongs to the requested row. The header can
      // still belong to an entirely different retained document.
      this.external = msg.fallback || msg.full;
      this.pending = this.headerAction = null;
      this.status = msg.error || (msg.fallback ? "Open this report in the browser." :
        msg.full ? "Two reviews open. Release one or use the browser." : "Unsent work stays here.");
    }
    if (msg.retained) {
      this.retained = msg.retained;
      this.visible = msg.visible;
      this.compact = msg.compact;
      this.searching = msg.searching;
      if (this.pending && this.visible === this.pending && !this.searching) {
        this.pending = this.external = null;
        this.status = "";
        this.query = "";
        this.input.set_value("");
        this.highlight = this.visible;
      }
    }
    if (!msg.rows) return;
    const first = !this.updated;
    this.updated = Date.now();
    if (this.updated - this.started > 1000) this.delay = 60000;
    const offline = new Set(msg.machines.filter(m => m.error).map(m => m.name));
    const missing = this.rows.filter(r => offline.has(r.machine)).map(r => ({ ...r, offline: true }));
    this.rows = msg.rows.concat(missing);
    this.offline = Array.from(offline).join(", ");
    if (this.external && !this.rows.some(r => !r.offline && scopeOf(r) === this.external)) {
      this.external = this.headerAction = null;
      this.status = "Report changed. Select it again.";
    }
    if (first && !this.pending && !this.external) this.status = "";
    if (first && !this.highlight) this.chooseFirst();
    else if (this.highlight && !this.choices().some(r => scopeOf(r) === this.highlight)) {
      this.highlight = null;
      this.status = "Report changed. Select it again.";
    }
  }

  open(scope) {
    if (!scope || this.pending === scope) return;
    this.headerAction = null;
    this.external = null;
    this.highlight = this.pending = scope;
    this.status = "Opening…";
    send("open", scope);
  }

  escape() {
    if (this.external || this.pending) this.cancel();
    else if (this.input.value()) this.input.set_value("");
    else if (this.compact && this.searching && this.visible) this.open(this.visible);
    else close();
  }

  key(e, cx) {
    if (e.key === "tab") {
      // Keep keyboard traversal within the popup. The web document owns
      // Tab after entry. Its return path is Shift-Tab at rest or Cmd-L.
      if (this.pending) this.cancel();
      const cycle = ["search", ...(this.external ? ["external"] : this.visible ? ["browser"] : []), "close"];
      const at = cycle.indexOf(this.headerAction || "search");
      const next = at + (e.modifiers.shift ? -1 : 1);
      if (next === cycle.length && this.visible && !this.external) this.open(this.visible);
      else {
        const item = cycle[(next + cycle.length) % cycle.length];
        this.headerAction = item === "search" ? null : item;
        if (this.headerAction) this.handle.focus();
        else this.input.focus();
      }
    } else if (this.headerAction && (e.key === "enter" || e.key === "space")) {
      if (this.headerAction === "close") close();
      else if (this.headerAction === "external") send("browser", this.external);
      else send("browser", this.visible);
    } else if (e.key === "escape") this.escape();
    else if (e.key === "up" || e.key === "down") {
      this.cancel();
      const ids = this.choices().map(scopeOf);
      const at = ids.indexOf(this.highlight);
      if (ids.length) this.highlight = ids[at < 0 ? 0 : (at + (e.key === "up" ? -1 : 1) + ids.length) % ids.length];
      if (ids.length) this.scroll.scroll_to_item(this.list().findIndex(r => scopeOf(r) === this.highlight));
    } else return;
    cx.stop_propagation();
    cx.notify();
  }

  row(r, index, t) {
    if (r.heading) return h_flex().flex_none().h(32).px(10).gap(6).items_center().text_size(12)
      .text_color(r.heading === groups[0] ? t.ansi3 : t.muted).child(r.heading).child(String(r.count));
    const scope = scopeOf(r);
    const shown = !!scope && this.visible === scope;
    const open = scope && this.retained.find(a => scopeOf(a) === scope);
    const label = !scope ? "No report yet" : open ? (shown ? "Viewing #" : "Open #") + open.slot : "";
    const waiting = r.waiting_for && [r.wait_mark, ({answer:"Question",merge:"Merge"})[r.waiting_for] || "Sign-off"].filter(Boolean).join(" ");
    const status = open?.replaced ? "Re-enrolled" : r.offline ? "Offline" : open?.ended ? "Ended" :
      r.waking ? "Waking" : waiting || r.terminal_status || r.state;
    return v_flex().id("report-" + index).h(61).flex_none().justify_center().rounded(7).px(9).gap(4)
      .border_1().border_color(scope && this.highlight === scope ? t.accent : t.popover)
      .when(shown, el => el.bg(t.selected))
      .when(!!scope, el => el.role("button").accessibility_label("Open " + r.id + " on " + machine(r))
        .cursor_pointer().hover(s => s.bg(t.hover)).on_click((_e,cx) => { this.open(scope); cx.notify(); }))
      .child(h_flex().gap(7).items_center().text_size(11.5).text_color(t.muted)
        .child(div().w(73).flex_none().truncate().font_semibold().text_color(t.foreground).child(r.id))
        .child(div().flex_1().min_w(0).truncate().child(machine(r) + " · " + status))
        .child(div().flex_none().child(label || age(r.waiting_since || r.lavish_updated_at))))
      .child(div().w_full().truncate().text_size(14).child(r.slot ? r.owner + " · " + r.page : r.title || r.id));
  }

  render() {
    const t = theme();
    const review = this.retained.find(r => scopeOf(r) === this.visible);
    const list = this.list();
    const action = (id, text, perform) => div().id(id).h(26).px(7).rounded(5).flex_none()
      .flex().items_center().role("button").accessibility_label(text).cursor_pointer()
      .when(this.headerAction === id, el => el.bg(t.selected).border_1().border_color(t.accent))
      .hover(s => s.bg(t.hover)).on_click((_e,cx) => { this.headerAction = null; perform(); cx.notify(); }).child(text);
    const pending = this.rows.find(r => scopeOf(r) && scopeOf(r) === this.pending);
    const hint = pending ? "Opening " + pending.id + "…" : this.status || (this.offline ? "Offline · " + this.offline :
      this.updated && Date.now()-this.updated > 120000 ? "Last known reports" : "↑ ↓  Choose     Return  Open     Esc  Back");
    const external = this.rows.find(r => this.external && scopeOf(r) === this.external);
    const rail = !this.compact || this.searching || !review;
    const current = review && this.rows.find(r => scopeOf(r) === this.visible);
    const mismatch = current?.waiting_for && current.active_step && !review.owner.endsWith("/" + current.active_step);
    const state = review?.lost ? "Process exited" : review?.replaced ? "Machine re-enrolled" :
      review?.changed ? "Review changed · Use browser" :
      current?.offline ? "Offline" : review?.ended ? "Ended · read only" : !current ? "Earlier report" :
      mismatch ? "Waiting for " + current.active_step + " · view its pane" : "";
    const title = review ? ["#" + review.slot, review.id, machine(review), review.owner, state, review.page].filter(Boolean).join("   ·   ") : "Choose a report";
    const column = v_flex().w(this.compact ? 520 : 310).max_w_full().h_full().flex_none().px(10).gap(6).bg(t.popover)
      .child(h_flex().items_center().pt(10).child(div().flex_1().pl(8).font_semibold().text_size(17).child("Reports"))
        .child(action("filter", this.onlyReports ? "Reports only" : "All tasks", () => {
          this.cancel(); this.onlyReports = !this.onlyReports; this.chooseFirst();
        })))
      .child(h_flex().h(36).items_center().flex_none().px(10).border_1().rounded(7).bg(t.background).border_color(t.accent)
        .on_mouse_down("left", (_e, cx) => { this.headerAction = null; this.cancel(); cx.notify(); })
        .child(Input.new(this.input).flex_1().h_full().text_size(13).text_color(t.foreground)))
      .child(v_flex().flex_1().min_h(0).id("report-list").overflow_y_scroll().track_scroll(this.scroll)
        .children(list.map((r,i) => this.row(r,i,t)))
        .when(!list.length && !this.query, el => el.child(div().p(12).text_color(t.muted)
          .child(this.updated ? "Reports appear here when a crewmate opens a page." : this.status))))
      .when(!!this.query && !list.some(r => !r.heading && searchKey(r).includes(this.query)),
        el => el.child(action("clear", "No matches · Clear search", () => this.input.set_value(""))))
      .when(!!external, el => el.child(h_flex().gap(4)
        .child(action("cancel", "Cancel", () => this.cancel()))
        .child(action("external", "Open " + external.id + " in browser ↗", () => send("browser", scopeOf(external))))))
      .when(!!this.retained.length, el => el.child(h_flex().gap(3).children(this.retained.map(r =>
        action("release-" + r.slot, "Release #" + r.slot, () => send("release", scopeOf(r)))
          .accessibility_label("Release " + r.id + " · " + r.owner + " · " + r.page)))))
      .child(h_flex().items_center().justify_between()
        .child(action("history", this.history ? "Hide history" : "Show history", () => { this.cancel(); this.history = !this.history; this.chooseFirst(); }))
        .child(action("refresh", "Refresh", () => this.refresh())))
      .child(div().flex_none().px(7).pb(10).text_size(11.5).text_color(t.muted).child(hint));
    return v_flex().id("lavish-dialog").track_focus(this.handle).size_full().bg(t.background)
      .text_size(12.5).text_color(t.foreground).on_key_down((e,cx) => this.key(e,cx))
      .child(h_flex().h(34).px(7).gap(8).items_center().flex_none().bg(t.raised)
        .child(action("focus", this.compact ? "Reports ⌘L" : "Lavish  ⌘L", () => send("search")))
        .child(div().flex_1().min_w(0).truncate().child(title))
        .when(!rail && !!this.status, el => el.child(div().truncate().child(this.status)))
        .when(!!review, el => el.child(action("browser", "Open in browser ↗", () => {
          this.status = "Unsent work stays in Herdr."; send("browser", this.visible);
        })))
        .child(action("close", "×", close).text_size(17).accessibility_label("Dismiss Lavish")))
      .child(h_flex().flex_1().min_h(0).when(rail, el => el.child(column))
        .child(v_flex().flex_1().min_w(0).items_center().justify_center().text_color(t.muted)
          .child(div().p(12).child(review?.lost ? "Review interrupted. Release before reloading." : "Select a task to read its report."))));
  }
}
