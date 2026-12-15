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
const local = { id: "TIDE-24", group: "needs_you", waiting_since: "2026-04-01", lavish_scope: "a".repeat(64) };
const remote = { id: "GULL-12", machine: "mini", group: "active", lavish_scope: "b".repeat(64) };
function popup() {
  const actions: any[] = [];
  const handlers: Record<string, () => void> = {};
  const cx = { notify() {}, focus_handle() { return { focus() {} }; }, stop_propagation() {} };
  const input = {
    text: "",
    value() { return this.text; },
    set_value(value: string) { this.text = value; handlers.change(); },
    on(name: string, f: any) { handlers[name] = () => f({}, cx); }
  };
  const api = {
    View: class {},
    host: {
      props: () => ({}), checking: () => true,
      lavishRequest(name: string, scope: string) { actions.push([name, scope]); },
    },
    InputState: { new: () => input }, ScrollHandle: { new: () => ({ scroll_to_item() {} }) },
  };
  const Dialog = new Function(...Object.keys(api), source.replace(/^import .*;\n/gm, "")
    .replace("export default class", "return class"))(...Object.values(api));
  const view = new Dialog();
  view.init({}, cx);
  view.receive({ rows: [remote, local], machines: [] });
  return { view, input, actions, submit: handlers.submit, cx };
}

test("search never opens an unrelated retained draft", () => {
  const { view, input, actions, submit } = popup();
  expect(view.highlight).toBe(local.lavish_scope);
  view.receive({ retained: [local], visible: local.lavish_scope, searching: true });
  input.set_value("mini");
  submit();
  expect(actions.at(-1)).toEqual(["open", remote.lavish_scope]);
  input.set_value("absent");
  submit();
  expect(actions.at(-1)[0]).toBe("cancel");
});

test("refresh preserves the selection or requires a fresh choice", () => {
  const { view, actions, submit } = popup();
  view.receive({ rows: [local, remote], machines: [] });
  expect(view.highlight).toBe(local.lavish_scope);
  view.receive({ rows: [{ ...local, lavish_scope: "c".repeat(64) }, remote], machines: [] });
  submit();
  expect(actions).toHaveLength(0);
});

test("a lost machine leaves its last known rows identifiable", () => {
  const { view } = popup();
  view.receive({ rows: [local], machines: [{name: "mini", error: "unavailable"}] });
  expect(view.list().find((r: any) => r.id === remote.id)?.offline).toBe(true);
  view.receive({ rows: [local], machines: [{name: "mini"}] });
  expect(view.list().some((r: any) => r.id === remote.id)).toBe(false);
});

test("Tab to a header action cancels a delayed panel reveal", () => {
  const { view, actions, cx } = popup();
  view.receive({ opening: remote.lavish_scope });
  view.key({ key: "tab", modifiers: {} }, cx);
  expect(actions.at(-1)).toEqual(["cancel", ""]);
  expect(view.headerAction).toBe("close");
  expect(view.pending).toBeNull();
});

test("incompatible WebKit or watcher offers the browser only for the selected report", () => {
  const { view, actions, cx, submit } = popup();
  submit();
  view.receive({ fallback: local.lavish_scope });
  expect(view.pending).toBeNull();
  expect(actions).toEqual([["open", local.lavish_scope]]);
  view.key({ key: "tab", modifiers: {} }, cx);
  view.key({ key: "enter", modifiers: {} }, cx);
  expect(actions.at(-1)).toEqual(["browser", local.lavish_scope]);
});

test("a refreshed selection cannot reuse a browser offer for the old report", () => {
  const { view, actions, cx, submit } = popup();
  submit();
  view.receive({ fallback: local.lavish_scope });
  view.receive({ rows: [remote], machines: [] });
  view.key({ key: "tab", modifiers: {} }, cx);
  expect(view.headerAction).toBe("close");
  expect(actions.some(([name]) => name === "browser")).toBe(false);
});
