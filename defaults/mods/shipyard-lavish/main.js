// Shipyard enumerates reports, Lavish owns the edits, and this disposable
// dialog owns selection. Native replies never carry a route or editor proof.
import { readReports, instant } from "./feed.js";
import { View, div } from "gpui-kit";
import { v_flex, h_flex, Input, InputState, Scrollbar, ScrollHandle, v_virtual_list, VirtualListScrollHandle } from "gpui-base";
import * as host from "herdr";
const { checking, props, closeOverlay, nextCommand, theme, window, settings } = host;

const send = (verb, scope = "", ticket = "", handle = "") =>
  host.lavishRequest(verb, scope, ticket || "", handle);
const scopeOf = r => r?.lavish_scope;
const machine = r => r.machine || "Laptop";
const label = r => [r.id, machine(r), r.owner, r.page].filter(Boolean).join(" · ");
const unavailable = r => !r.legacy && !r.ticket;
const HEIGHT = 76;

function age(time) {
  if (!Number.isFinite(time)) return "Unknown";
  const min = Math.floor((Date.now() - time) / 60000);
  return min < 1 ? "now" : min < 60 ? min + "m" : min < 1440 ? Math.floor(min/60) + "h" : Math.floor(min/1440) + "d";
}

// One result per laptop-issued scope, including archived siblings. Only
// feed and editor metadata changes rebuild the order. A redraw, arrow or
// change of displayed document doesn't scan or sort the collection.
class Reports {
  constructor() {
    this.query = "";
    this.catalog = new Map();
    this.ordered = [];
    this.held = [];
    this.rebuild();
  }

  replace(rows) {
    // Parse and index once per observation. Changing a report or moving
    // focus keeps this order and the picker never needs to fetch a row.
    this.ordered = rows.filter(scopeOf).map(r => {
      const search = [r.id, r.title, r.project, machine(r), r.agent, r.secondmate, r.owner, r.page]
        .filter(Boolean).join(" ").toLowerCase();
      return { ...r, search, time: r.time ?? instant(r.lavish_updated_at) };
    });
    this.ordered.sort((a,b) => b.time - a.time || (scopeOf(a) < scopeOf(b) ? -1 : 1));
    this.catalog = new Map(this.ordered.map(r => [scopeOf(r), r]));
    this.rebuild();
  }

  retain(held) {
    // Foundation does not promise stable JSON key order across updates.
    if (held.length === this.held.length && held.every((r, i) => {
      const prior = this.held[i], keys = Object.keys(r);
      return keys.length === Object.keys(prior).length && keys.every(k => prior[k] === r[k]);
    })) return;
    this.held = held;
    this.rebuild();
  }

  rebuild() {
    this.byScope = new Map(this.catalog);
    // A retained editor is never an extra search result. Only the host
    // can establish whether a new ticket still names that same opening.
    for (const r of this.held) {
      const current = this.catalog.get(scopeOf(r));
      if (!r.replaced && current && current.ticket === r.ticket)
        this.byScope.set(scopeOf(r), { ...current, offline: r.offline, lost: r.lost });
    }
    this.all = this.held.length ? Array.from(this.byScope.values()) : this.ordered;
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
    this.input = InputState.new({ placeholder: "Find a report, owner or machine" });
    this.handle = cx.focus_handle();
    this.scroll = VirtualListScrollHandle.new();
    this.returnScroll = ScrollHandle.new();
    this.input.on("change", (_e, cx) => {
      // A space or case edit still takes ownership from a delayed open.
      // Only the exact panel request may clear the input without cancelling.
      const text = this.input.value();
      if (text === this.inputText) return;
      this.inputText = text;
      this.cancel();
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
    this.read = this.lastEvent = 0;
    this.due = Infinity;
    cx.spawn(async (cx) => {
      this.async = cx;
      for (;;) {
        const value = await nextCommand();
        if (value.startsWith("{")) this.receive(JSON.parse(value));
        cx.notify();
      }
    });
    // Native mount starts the first read. Validation, headless copies and
    // covered windows cannot spawn children, including from delayed timers.
    cx.timer.every(250, () => {
      if (!window()?.visible || !this.mounted || this.refreshing || Date.now() < this.due) return;
      this.refresh();
    });
  }

  refresh(fresh = false) {
    if (checking() || !this.mounted || !this.async) return;
    const id = ++this.read, registration = host.lavishRegistration();
    if (this.registration !== registration) {
      if (this.registration) {
        this.cancel();
        this.select(null);
        this.reports.replace([]);
      }
      this.generation = this.installation = this.updated = this.sources = null;
      this.registration = registration;
    }
    this.refreshing = true;
    if (registration < 0) {
      send("refresh"); // Verified pre-feed package, with its own Bearings adapter.
      return;
    }
    const current = () => this.mounted && id === this.read && registration &&
      registration === host.lavishRegistration();
    this.async.spawn(async cx => {
      try {
        if (!current()) throw Error();
        const result = await readReports(host, current, fresh);
        if (!current() || (this.installation && this.installation !== result.installation)) throw Error();
        if (this.generation > result.generation) {
          this.due = Date.now();
          return;
        }
        this.installation = result.installation;
        this.generation = result.generation;
        this.sources = result.sources;
        this.replace(result.rows);
        this.due = this.updated + result.refresh_after_ms;
      } catch {
        if (id !== this.read) return;
        // A failed read confers no authority, including on an earlier ticket.
        this.replace([]);
        this.sources = this.updated = null;
        this.failure = "Reports unavailable. Check the watcher.";
        this.due = Date.now() + 2000;
      } finally {
        if (id === this.read) {
          this.refreshing = false;
          cx.notify();
        }
      }
    });
  }

  replace(rows) {
    const index = this.reports;
    const prior = index.catalog.get(this.highlight);
    const previous = index.positions.get(this.highlight);
    index.replace(rows);
    // Ticket rotation is irreversible for an existing document. Cut its
    // access even when hidden. Only Return can request a read-only view,
    // using a current observation and the original handle together.
    for (const r of index.held) {
      if (r.ticket && !r.offline && !r.lost && !r.replaced &&
          index.catalog.get(scopeOf(r))?.ticket !== r.ticket)
        send("isolate", scopeOf(r), r.ticket, r.handle);
    }
    this.updated = Date.now();
    this.failure = null;
    const current = index.catalog.get(this.highlight);
    if (this.pendingTicket && index.catalog.get(this.pending || this.external)?.ticket !== this.pendingTicket)
      this.cancel();
    if (prior && (!current || current.ticket !== prior.ticket)) {
      this.select(null);
      this.status = "Report changed. Select it again.";
    } else this.reconcile(previous);
  }

  clearIntent() {
    this.pending = this.external = this.offer = this.pendingTicket = this.status = null;
    this.direct = false;
  }

  cancel() {
    send("cancel");
    this.clearIntent();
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
    // The queues can cross. Even a valid reply can have been superseded
    // since emission. Physical key effects additionally belong to one input.
    if (msg.event && msg.event <= this.lastEvent) return;
    if (msg.event) this.lastEvent = msg.event;
    if (msg.retired) return this.dismiss();
    if (msg.mounted != null) {
      this.mounted = msg.mounted;
      if (this.mounted) this.refresh();
      else { this.read++; this.refreshing = false; }
    }
    const current = msg.intent == null || host.lavishCurrent(msg.intent, msg.input || 0);
    if (msg.retained) {
      this.visible = msg.visible;
      this.compact = msg.compact;
      this.searching = msg.searching;
      this.reports.retain(msg.retained);
      if (msg.activated) this.trim();
      if (current && msg.activated && this.visible === this.pending) {
        this.clearIntent();
        if (this.reports.indices.has(this.visible)) this.select(this.visible);
      }
    }
    if (msg.rows && this.registration < 0) {
      this.replace(msg.rows.filter(scopeOf).map(r => ({...r, legacy:true})));
      this.due = this.updated + 30000;
      this.refreshing = false;
      this.failure = msg.machines.some(m => m.error) ? "Some machines unavailable" : null;
    }
    if (msg.legacyError) {
      this.refreshing = false;
      this.failure = "Task list unavailable";
      this.due = Date.now() + 5000;
    }
    if (!current) return;
    if (msg.cancelled) this.clearIntent();
    if (msg.escape) return this.escape();
    if (msg.key) {
      if (msg.key === "ArrowDown" || msg.key === "ArrowUp")
        return this.navigate(msg.key === "ArrowDown" ? 1 : -1, msg);
      if (msg.key === "Escape") return this.escape();
      if (msg.key === "w") return this.dismiss();
      if (msg.key === "l" || msg.key === "Tab") send("search");
    }
    if (msg.opening) {
      if (!this.reports.indices.has(msg.opening)) {
        this.reports.filter("");
        this.inputText = "";
        this.input.set_value("");
      }
      this.select(msg.opening);
      this.open(msg.opening, "panel");
    }
    if (msg.search) {
      this.headerAction = null;
      this.searching = true;
      this.clearIntent();
      this.input.focus();
      this.input.set_selected_range({ start: 0, end: this.input.value().length });
    }
    if (msg.error || msg.browser || msg.fallback) {
      if (msg.scope && this.pending !== msg.scope) return;
      // A direct panel selection gains a ticket from its first resolution.
      // Any subsequent attempt must name that same opening.
      if (msg.ticket && this.direct) {
        this.direct = false;
        this.pendingTicket = msg.ticket;
      }
      this.external = msg.fallback;
      this.offer = msg.offer;
      this.pending = this.headerAction = null;
      if (!this.external) this.pendingTicket = null;
      this.status = msg.error || (msg.fallback ? "Use the browser for this report." : "Unsent work stays here.");
    }
  }

  pick(scope, ticket) {
    const row = this.reports.catalog.get(scope);
    if (this.reports.indices.has(scope) && (ticket === undefined || ticket === (row.ticket || ""))) this.open(scope);
  }

  open(scope, verb = "open") {
    if (!scope || (this.pending === scope && verb === "open")) return;
    const held = this.reports.held.find(r => scopeOf(r) === scope);
    const observed = this.reports.catalog.get(scope);
    // A normal click after reconnect must use the same exact-handle
    // recovery path as a retained editor outside the current filter.
    const recover = held?.ticket && observed?.ticket && (held.offline || held.ticket !== observed.ticket);
    if (verb === "open" && this.reports.indices.has(scope)) this.select(scope);
    if (verb === "open" && recover) verb = "return";
    const row = verb === "return" || (verb === "browser" && scope === this.visible) ?
      held : scope === this.external && this.offer ? this.offer : observed || held;
    if (verb === "return" && (!held || held.replaced)) return;
    if (verb === "return" && held.ticket && !observed?.ticket) {
      this.status = "Reconnect and refresh to recover this editor.";
      return;
    }
    this.headerAction = this.external = this.offer = this.status = null;
    this.direct = verb === "panel";
    this.pending = scope;
    const returning = verb === "return" || (this.direct && recover);
    this.pendingTicket = returning ? observed?.ticket : this.direct ? null : row?.ticket;
    send(verb, scope, this.pendingTicket, returning ? held.handle : "");
  }

  // Keep the current and previous reports warm. Cleanup follows activation
  // and never gates it. Retry older busy editors on the next switch so one
  // protected draft cannot prevent ordinary saved views from being recycled.
  trim() {
    const hidden = this.reports.held.filter(r => scopeOf(r) !== this.visible).sort((a,b) => b.used - a.used);
    for (const r of hidden.slice(1)) {
      if (r.ticket && !r.offline && !r.replaced && !r.lost && !r.unverified &&
          this.reports.catalog.get(scopeOf(r))?.ticket === r.ticket)
        send("recycle", scopeOf(r), r.ticket, r.handle);
    }
  }

  navigate(step, msg = {}) {
    // Only the last reply is current. Fold all its unconsumed physical
    // keys over the current matches before requesting a single destination.
    let scope = msg.anchor || this.pending || this.external || (msg.web ? this.visible : this.highlight);
    if (msg.directions?.length) {
      for (const key of msg.directions) scope = this.reports.neighbor(scope, key === "ArrowDown" ? 1 : -1);
    } else scope = this.reports.neighbor(scope, step);
    if (scope) this.pick(scope);
    else this.cancel();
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

  // Keep a way back when a filter or legacy feed hides a retained page.
  // The usual way back is the report itself, without a second list of tabs.
  returns() {
    return this.reports.held.filter(r => !r.unverified && !r.replaced &&
      (!this.reports.indices.has(scopeOf(r)) || r.offline || r.lost));
  }

  actions() {
    const buttons = new Map([["focus", () => send("search")]]);
    if (this.reports.eligible.length) {
      buttons.set("previous", () => this.navigate(-1));
      buttons.set("next", () => this.navigate(1));
    }
    const review = this.reports.held.find(r => scopeOf(r) === this.visible);
    if (review && !review.replaced && !review.offline) buttons.set("browser", () => this.open(this.visible, "browser"));
    buttons.set("close", () => this.dismiss());
    if (this.inputText) buttons.set("clear", () => this.input.set_value(""));
    if (this.external) {
      buttons.set("cancel", () => this.cancel());
      buttons.set("external", () => this.open(this.external, "browser"));
    }
    for (const r of this.returns())
      buttons.set("return-" + r.handle, () => this.open(scopeOf(r), "return"));
    buttons.set("refresh", () => this.refresh(true));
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
        if (item.startsWith("return-"))
          this.returnScroll.scroll_to_item(this.returns().findIndex(r => "return-" + r.handle === item));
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
    const state = r.lost ? "Exited" :
      unavailable(r) ? "Stale" : r.state === "ended" ? "Ended" : r.agent || r.secondmate;
    const detail = [machine(r), state, r.offline && "Read-only"].filter(Boolean).join(" · ");
    const owner = [r.owner, r.page].filter(Boolean).join(" · ");
    const title = r.title || r.id;
    return v_flex().h(HEIGHT).w_full().flex_none().justify_center().rounded(7).px(9).gap(4)
      .border_1().border_color(this.highlight === scope ? t.accent : t.popover)
      .when(shown, el => el.bg(t.selected))
      .role("button").accessibility_label([r.id, detail, title, owner, age(r.time)].join(" · "))
      .when(!unavailable(r), el => el.cursor_pointer().hover(s => s.bg(t.hover)))
      .child(h_flex().gap(7).items_center().text_size(11.5).text_color(t.muted)
        .child(div().flex_none().font_semibold().text_color(t.foreground).child(r.id))
        .child(div().flex_1().min_w(0).truncate().child(detail))
        .child(div().flex_none().child(age(r.time))))
      .child(div().w_full().truncate().text_size(14).child(title))
      .child(div().w_full().truncate().text_size(11.5).text_color(t.muted).child(owner));
  }

  list(t) {
    const rows = this.reports.rows;
    const empty = this.failure ? "Reports unavailable" : !this.updated ? "Looking for reports…" :
      this.reports.query ? "No matches" : this.sources?.some(s => !["fresh","cached"].includes(s.status)) ? "No available reports" : "No reports yet";
    return v_flex().flex_1().min_h(0).w_full().relative().overflow_hidden().id("report-viewport")
      .on_size_change(({height}, cx) => {
        this.height = height / settings().zoom;
        this.reveal();
        cx.notify();
      })
      .when(!rows.length, el => el.child(div().p(12).text_color(t.muted).child(empty)))
      .when(!!rows.length && this.height > 0, el => el
        .child(v_virtual_list("reports", rows.length, HEIGHT, i => scopeOf(rows[i]) + ":" + (rows[i].ticket || ""),
          range => rows.slice(range.start, range.end).map(r => this.row(r, t)))
          .w_full().h(this.height).track_scroll(this.scroll)
          .on_item_click((key, cx) => {
            const [scope, ticket] = key.split(":");
            this.pick(scope, ticket);
            cx.notify();
          }))
        .child(Scrollbar.vertical("reports").absolute().inset_0()));
  }

  render() {
    const t = theme(), index = this.reports, buttons = this.actions();
    const review = index.held.find(r => scopeOf(r) === this.visible);
    const rail = !this.compact || this.searching || !review || review.lost || review.unverified;
    const action = (id, text, name = text) => div().id(id).h(26).px(6).rounded(5).flex_none()
      .flex().items_center().role("button").accessibility_label(name)
      .when(this.headerAction === id, el => el.bg(t.selected).border_1().border_color(t.accent))
      .when(!buttons.has(id), el => el.text_color(t.muted))
      .when(buttons.has(id), el => el.cursor_pointer().hover(s => s.bg(t.hover)).on_click((_e,cx) => {
        this.headerAction = null;
        this.actions().get(id)?.();
        cx.notify();
      })).child(text);
    const pending = index.byScope.get(this.pending), offer = this.offer || index.byScope.get(this.external);
    const hint = this.pending ? "Opening " + (pending?.id || "report") + "…" :
      offer ? this.status + " " + label(offer) : this.status;
    const freshness = (this.sources || []).map(s => machine(s) + " " + s.status +
      (s.age_ms == null ? "" : " " + Math.floor((s.age_ms + Date.now() - this.updated)/1000) + "s")).join(" · ");
    const state = review?.lost ? "Process exited" : review?.replaced ? "Installation or machine changed" :
      review?.offline ? "Read-only recovery · Copy unsent work before quitting" :
      review?.unverified ? "Verifying…" : review?.changed ? "Review changed · Use browser" :
      review?.ended ? "Ended · read only" : "";
    const title = review ? [label(review), state].filter(Boolean).join(" · ") : "Choose a report";
    const returns = this.returns();
    const small = this.width < 690;
    const failures = (this.sources || []).filter(s => !["fresh","cached"].includes(s.status));
    const direction = (step, name) => {
      const scope = index.neighbor(this.pending || this.external || this.highlight, step);
      return scope ? name + " · " + label(index.byScope.get(scope)) : name;
    };
    const column = v_flex().w(this.compact ? 520 : 310).max_w_full().h_full().flex_none().px(10).gap(5).bg(t.popover)
      .child(h_flex().items_center().flex_none().pt(7)
        .child(div().flex_1().pl(6).font_semibold().text_size(16).child("Reports · " + index.rows.length))
        .when(!!this.inputText, el => el.child(action("clear", "Clear search"))))
      .child(h_flex().h(36).items_center().flex_none().px(10).border_1().rounded(7).bg(t.background).border_color(t.accent)
        .on_mouse_down("left", (_e, cx) => { this.headerAction = null; this.cancel(); cx.notify(); })
        .child(Input.new(this.input).flex_1().h_full().text_size(13).text_color(t.foreground)))
      .child(this.list(t))
      .when(!!hint, el => el.child(div().flex_none().px(6).text_size(12).child(hint)))
      .when(!!offer, el => el.child(h_flex().flex_none().gap(3)
        .child(action("cancel", "Cancel"))
        .child(action("external", "Open " + offer.id + " in browser ↗", "Open " + label(offer) + " in browser"))))
      .when(returns.length > 0, el => el.child(v_flex().id("retained-reports").flex_none().max_h(104)
        .overflow_y_scroll().track_scroll(this.returnScroll)
        .children(returns.map(r => v_flex().flex_none().px(5)
          .child(h_flex().items_center().gap(2)
            .child(div().flex_1().min_w(0).truncate().child(r.id + " · " + machine(r)))
            .child(action("return-" + r.handle, r.offline ? "Recover copy" : r.lost ? "Recover" : "Return",
              (r.offline ? "Recover read-only copy of " : "Return to ") + label(r))))
          .child(div().truncate().text_color(t.muted).text_size(11.5).child(r.owner + " · " + r.page))))))
      .when(!!this.failure, el => el.child(div().px(6).flex_none().child(this.failure)))
      .when(!!failures.length, el => el.child(div().px(6).flex_none().truncate()
        .child(failures.map(s => machine(s) + " " + s.status).join(" · "))))
      .child(h_flex().items_center().flex_none()
        .child(div().flex_1().min_w(0).truncate().pl(6).text_size(11.5).text_color(t.muted).accessibility_label(freshness).child(this.refreshing ? "Refreshing…" : freshness))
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
          .child(div().p(12).child(review?.lost ? "Web process exited. Recover the last save. Unconfirmed edits may be lost." : "Select a report to read it."))));
  }
}
