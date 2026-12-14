import { expect, test } from "bun:test";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";

if (process.platform === "darwin") test("native Lavish handoff and watcher compatibility", async () => {
  const dir = await mkdtemp(join(tmpdir(), "herdr-lavish-"));
  try {
    const exe = join(dir, "check");
    const compile = ["xcrun", "--sdk", "macosx", "clang", "-fobjc-arc", "-fblocks",
      "-framework", "Cocoa", "-framework", "WebKit", join(import.meta.dir, "lavish-macos.m"), "-o", exe];
    const result = Bun.spawnSync(compile);
    if (!result.success) throw new Error(result.stderr.toString());

    // A private watcher lets WebKit drive its own reload, including the
    // provisional and committed navigation callbacks, without a live core.
    const key = "61abcdef01234567";
    const base = "/embedded/" + "b".repeat(64);
    let reopenReads = 0;
    const server = Bun.serve({
      hostname: "127.0.0.1", port: 0,
      async fetch(req) {
        const path = new URL(req.url).pathname;
        const { mode, opening } = JSON.parse(await readFile(join(dir, "mode"), "utf8"));
        const protocol = mode === "drift" ? 8 : 7;
        if (path === "/health") return Response.json({ app: "shipyard-lavish", home: dir, protocol });
        const state = { task: "WAVE-2", owner: mode === "wrong" ? "other" : "review",
          opening, protocol, key, base_path: base };
        if (path === base + "/api/" + key + "/state") return Response.json(state);
        if (path !== base + "/session/" + key) return new Response(null, { status: 404 });
        // A watcher upgrade between the verified response and another GET
        // must not replace the retained document with an unchecked opening.
        if (mode === "bad-bootstrap" || (mode === "pinned" && ++reopenReads > 1)) state.opening++;
        const html = `<script id="lavish-bootstrap" type="application/json">${JSON.stringify(state)}</script>
          <a href="https://example.invalid/">test</a><textarea></textarea>
          <script>document.querySelector("textarea").value = sessionStorage.draft || ""</script>`;
        return new Response(html, { headers: { "Content-Type": "text/html", "Cache-Control": "no-store" } });
      },
    });
    try {
      const child = Bun.spawn([exe, server.url.origin], { cwd: dir, stderr: "inherit" });
      expect(await child.exited).toBe(0);
    } finally {
      await server.stop(true);
    }
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}, 30000);

// Run the shipped picker handlers against synthetic bearings. A refresh may
// reorder rows but may never change what pressing Return will open.
const source = await readFile(new URL("../defaults/mods/shipyard-lavish/main.js", import.meta.url), "utf8");
const local = { id: "TIDE-24", group: "needs_you", lavish_updated_at: "2026-04-01T10:00:00Z", waiting_since: "2026-04-01", lavish_scope: "a".repeat(64) };
const remote = { id: "GULL-12", machine: "mini", group: "recently_done", lavish_updated_at: "2026-04-02T10:00:00Z", lavish_scope: "b".repeat(64) };
function popup(initial: any[] = [remote, local]) {
  const actions: any[] = [];
  const handlers: Record<string, () => void> = {};
  const cx = { notify() {}, focus_handle() { return { focus() {} }; }, stop_propagation() {} };
  const input = {
    text: "", focused: 0, marked: false, serial: 0, focus() { this.focused++; }, set_selected_range() {},
    value() { return this.text; },
    set_value(value: string) { this.text = value; handlers.change(); },
    on(name: string, f: any) { handlers[name] = () => f({}, cx); }
  };
  const api = {
    View: class {},
    host: {
      props: () => ({overlay: "lavish"}), checking: () => true, closeOverlay: (id: string) => actions.push(["close", id]),
      lavishRequest(name: string, scope: string) { actions.push([name, scope]); },
      lavishCurrent(intent: number, serial: number) {
        return intent === actions.length && (!serial || serial === input.serial);
      },
      lavishComposing() { return input.marked; },
    },
    InputState: { new: () => input }, VirtualListScrollHandle: { new: () => ({ scroll_to_item() {}, offset: () => ({y: 0}), viewport_size: () => ({height: 320}) }) },
  };
  const Dialog = new Function(...Object.keys(api), source.replace(/^import .*;\n/gm, "")
    .replace("export default class", "return class"))(...Object.values(api));
  const view = new Dialog();
  view.init({}, cx);
  view.receive({ rows: initial, machines: [] });
  return { view, input, actions, submit: handlers.submit, cx };
}

test("only reports, across groups and siblings, with scope ties and undated reports last", () => {
  const sibling = { ...local, group: "snoozed", lavish_scope: "d".repeat(64), lavish_updated_at: "2026-04-02T13:00:00+03:00" };
  const epoch = { ...local, group: "dismissed", lavish_scope: "e".repeat(64), lavish_updated_at: "1970-01-01T00:00:00Z" };
  const unknown = { ...local, lavish_scope: "c".repeat(64), lavish_updated_at: "bad" };
  const rows = [unknown, sibling, {id: "EMPTY"}, epoch, local, remote, remote];
  const { view, input } = popup(rows);
  const order = () => view.reports.rows.map((r: any) => r.lavish_scope[0]).join("");
  expect(order()).toBe("bdaec");
  expect(view.highlight).toBe(remote.lavish_scope);
  view.receive({ rows: rows.reverse(), machines: [] });
  expect(order()).toBe("bdaec");
  input.set_value("  TiDe  ");
  expect(order()).toBe("daec");
});

test("search, direct opens and returning to a nonmatching retained draft", () => {
  const { view, input, actions, submit } = popup();
  const held = { ...local, slot: 1, owner: "TIDE-24/design", page: "first.html" };
  view.receive({ retained: [held], visible: local.lavish_scope, searching: true, restored: true });
  expect(view.highlight).toBe(local.lavish_scope);
  view.receive({ rows: [{ ...remote, agent: "astra", secondmate: "mate-shipyard" }], machines: [] });
  for (const term of ["astra", "Mate-Shipyard", "mini"]) {
    input.set_value(term);
    expect(view.reports.eligible).toEqual([remote.lavish_scope]);
  }
  submit();
  expect(actions.at(-1)).toEqual(["open", remote.lavish_scope]);
  view.receive({retained: [held, { ...remote, slot: 2 }], visible: remote.lavish_scope, activated: true});
  expect(input.value()).toBe("mini");
  input.set_value("absent");
  const before = actions.length;
  submit();
  view.receive({direction:"next"});
  expect(actions).toHaveLength(before);
  view.actions().get("return-1")();
  expect(actions.at(-1)).toEqual(["return", local.lavish_scope]);
  input.set_value("FIRST.html");
  expect(view.highlight).toBe(local.lavish_scope);
  view.receive({ opening: remote.lavish_scope });
  expect(input.value()).toBe("");
  expect(view.pending).toBe(remote.lavish_scope);
  expect(view.highlight).toBe(remote.lavish_scope);
});

test("a reorder preserves Return and a lost selection stays cleared after recovery", () => {
  const { view, actions, submit } = popup();
  const newer = { ...local, lavish_updated_at: "2026-05-01T00:00:00Z" };
  view.receive({ rows: [newer, remote], machines: [] });
  submit();
  expect(actions.at(-1)).toEqual(["open", remote.lavish_scope]);
  view.receive({ rows: [newer], machines: [] });
  expect(actions.at(-1)).toEqual(["cancel", ""]);
  view.receive({ rows: [newer, remote], machines: [] });
  submit();
  expect(view.highlight).toBeNull();
  expect(actions).toHaveLength(2);
  view.pick("gone");
  expect(actions).toHaveLength(2);
});

test("rapid direction changes wrap from the pending or offered scope and skip offline rows", () => {
  const third = { ...local, id: "TIDE-1", lavish_scope: "c".repeat(64), lavish_updated_at: "" };
  const { view, actions, cx } = popup([remote, local, third]);
  view.receive({ direction: "next" });
  expect(actions.at(-1)).toEqual(["open", local.lavish_scope]);
  view.receive({ cancelled: true });
  view.receive({ direction: "next", web: true, anchor: local.lavish_scope });
  expect(actions.at(-1)).toEqual(["open", third.lavish_scope]);
  view.receive({ full: third.lavish_scope });
  view.receive({ direction: "next" });
  expect(actions.at(-1)).toEqual(["open", remote.lavish_scope]);
  view.receive({ fallback: remote.lavish_scope });
  view.receive({ rows: [local, third, { ...remote, offline: true }], machines: [{name: "mini", error: true}] });
  expect(view.external).toBeNull();
  expect(view.actions().has("external")).toBe(false);
  view.key({key:"up", modifiers:{}}, cx);
  expect(view.highlight).toBe(local.lavish_scope);
  view.receive({direction:"previous"});
  expect(actions.at(-1)).toEqual(["open", third.lavish_scope]);
  expect(actions.some(([name]) => name === "browser")).toBe(false);
});

test("local traversal supersedes a queued shortcut even without a pending selection", () => {
  for (const key of ["tab", "up", "down"]) {
    const { view, input, actions, cx } = popup();
    const shortcut = { direction: "next", intent: 0, input: ++input.serial };
    // AppKit observes the next key before GPUI runs the local handler.
    input.serial++;
    view.key({ key, modifiers: {} }, cx);
    view.receive(shortcut);
    expect(actions).toHaveLength(0);
    if (key === "tab") expect(view.headerAction).toBe("focus");
    else expect(view.highlight).toBe(local.lavish_scope);

    view.receive({ ...shortcut, input: ++input.serial });
    expect(actions).toEqual([["open", key === "tab" ? local.lavish_scope : remote.lavish_scope]]);
  }
});

test("Tab cancels the direct intent, modified keys leave it alone, dismissal never releases", () => {
  const { view, actions, cx } = popup();
  view.receive({ opening: local.lavish_scope });
  for (const modifiers of [{control:true}, {platform:true}, {shift:true}, {alt:true}])
    view.key({ key:"down", modifiers }, cx);
  expect(view.pending).toBe(local.lavish_scope);
  view.key({ key: "tab", modifiers: {} }, cx);
  expect(actions.at(-1)).toEqual(["cancel", ""]);
  expect(view.headerAction).toBe("focus");
  view.receive({ opening: remote.lavish_scope });
  view.receive({ dismiss: true });
  expect(actions.slice(-2)).toEqual([["cancel",""], ["close","lavish"]]);
});

test("browser handoff needs the named action and targets only the offered scope", () => {
  const { view, actions, cx, submit } = popup();
  submit();
  view.receive({ fallback: remote.lavish_scope });
  expect(actions).toEqual([["open", remote.lavish_scope]]);
  for (let i = 0; i < 6; i++) view.key({ key: "tab", modifiers: {} }, cx);
  expect(view.headerAction).toBe("external");
  view.key({ key: "enter", modifiers: {} }, cx);
  expect(actions.at(-1)).toEqual(["browser", remote.lavish_scope]);
});

test("empty, last known, failed, reset and recovered catalogs stay distinct", () => {
  const { view } = popup([]);
  expect(view.updated).toBeGreaterThan(0);
  view.receive({rows:[local],machines:[],observed:17,stale:true,refreshing:true});
  view.receive({catalogError:"Unavailable"});
  expect(view.reports.eligible).toEqual([local.lavish_scope]);
  expect(view.updated).toBe(17);
  expect(view.failure).toBe("Unavailable");
  view.receive({catalogError:"Installation changed", reset:true});
  expect(view.reports.rows).toHaveLength(0);
  expect(view.updated).toBeNull();
  view.receive({rows:[remote],machines:[]});
  expect(view.failure).toBeUndefined();
  expect(view.highlight).toBeNull();
});

test("case and whitespace edits cancel a pending selection even when the matches stay the same", () => {
  const { view, input, actions, submit } = popup();
  for (const term of ["mini", "MiNi", "MiNi "]) {
    submit();
    input.set_value(term);
    expect(view.pending).toBeNull();
    expect(actions.at(-1)).toEqual(["cancel", ""]);
    expect(view.highlight).toBe(remote.lavish_scope);
  }
});

test("A to B to A ignores queued focus, cancel, success and capacity replies for the first A", () => {
  const { view, input, actions } = popup();
  const a = local.lavish_scope;
  view.pick(a);
  view.pick(remote.lavish_scope);
  view.pick(a);
  for (const reply of [
    {search: true}, {cancelled: true}, {full: a, scope: a}, {fallback: a, scope: a},
    {error: "changed", invalid: true}, {direction: "next"}, {dismiss: true},
    {retained: [{...local,slot:1}], visible: a, activated: true, searching: false}
  ]) {
    view.receive({intent: 1, ...reply});
    expect(view.pending).toBe(a);
    expect(view.highlight).toBe(a);
    expect(view.external).toBeNull();
  }
  expect(input.focused).toBe(0);
  expect(view.searching).toBe(true);
  expect(actions).toHaveLength(3);
  view.receive({intent: 3, search: true});
  view.receive({intent: 3, full: a, scope: a});
  expect(view.external).toBe(a);
  expect(input.focused).toBe(1);
  expect(actions).toHaveLength(3);
});

test("a key that began with marked text cannot navigate, submit, move focus or dismiss", () => {
  const {view, input, actions, submit, cx} = popup();
  input.marked = true;
  for (const key of ["up", "down", "tab", "escape"]) {
    view.key({key, modifiers: {}}, cx);
    expect(view.highlight).toBe(remote.lavish_scope);
    expect(view.headerAction).toBeFalsy();
  }
  submit();
  expect(actions).toHaveLength(0);
  input.marked = false;
  submit();
  expect(actions).toEqual([["open", remote.lavish_scope]]);
});
