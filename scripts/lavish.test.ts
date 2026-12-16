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
    let reopenReads = 0;
    const server = Bun.serve({
      hostname: "127.0.0.1", port: 0,
      async fetch(req) {
        const path = new URL(req.url).pathname;
        const base = path.match(/^\/embedded\/[a-f0-9]{64}/)?.[0] || "/embedded/" + "b".repeat(64);
        const { mode, opening } = JSON.parse(await readFile(join(dir, "mode"), "utf8"));
        const protocol = mode === "drift" ? 8 : 7;
        if (path === "/health") return Response.json({
          app: "shipyard-lavish", home: mode === "wrong-home" ? "/" : dir, protocol,
        });
        const state = { task: "WAVE-2", owner: mode === "wrong" ? "other" : "review",
          opening, protocol, key, base_path: base, state: "open", page_name: "page.html",
          port: Number(new URL(req.url).port) };
        if (path === "/api/" + key + "/state") return Response.json(
          mode === "public-changed" ? {...state,opening:opening+1} : state);
        if (path === base + "/api/" + key + "/state") return Response.json(state);
        if (path !== base + "/session/" + key) return new Response(null, { status: 404 });
        if (mode === "redirect") return Response.redirect(new URL("/health", req.url));
        // A watcher upgrade between the verified response and another GET
        // must not replace the retained document with an unchecked opening.
        if (mode === "bad-bootstrap" || (mode === "pinned" && ++reopenReads > 1)) state.opening++;
        const html = `<script id="lavish-bootstrap" type="application/json">${JSON.stringify(state)}</script>
          <a href="https://example.invalid/">test</a><textarea></textarea><button>Send</button>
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

// Run the actual view with inert GPUI objects. Native events can be queued
// separately from mod gestures, as they are in the production window.
import { instant, readReports } from "../defaults/mods/shipyard-lavish/feed.js";
const source = await readFile(new URL("../defaults/mods/shipyard-lavish/main.js", import.meta.url), "utf8");
const token = (n: number) => n.toString(16).padStart(64,"0");
const row = (n: number, date: string | null = null) => ({
  id: "TIDE-" + n, project: "weather", agent: "Astra", secondmate: "Nora", title: "Rain today",
  machine: "", owner: "TIDE-" + n + "/design", page: "archive.html", opening: 1, state: "open",
  lavish_scope: token(n), ticket: token(n + 1000), lavish_updated_at: date,
});
const a = row(1), b = row(2), c = row(3);
function popup(rows = [a,b,c]) {
  const actions: any[] = [], handlers: Record<string, () => void> = {};
  let intent = 1, inputNumber = 1, marked = false;
  const cx = { notify() {}, focus_handle() { return { focus() {} }; }, stop_propagation() {} };
  const input = {
    text: "", focus() {}, set_selected_range() {},
    value() { return this.text; },
    set_value(value: string) { this.text = value; handlers.change(); },
    on(name: string, f: any) { handlers[name] = () => f({}, cx); }
  };
  const api = {
    View: class {}, instant, readReports,
    host: {
      props: () => ({}), checking: () => true, closeOverlay: () => actions.push(["dismiss"]),
      lavishCurrent: (id: number, key: number) => intent === id && (!key || key === inputNumber),
      lavishComposing: () => marked,
      lavishRequest(...args: string[]) {
        if (!["refresh","isolate","recycle"].includes(args[0])) intent++;
        actions.push(args);
      },
    },
    InputState: { new: () => input },
    ScrollHandle: { new: () => ({ scroll_to_item() {} }) },
    VirtualListScrollHandle: { new: () => ({ scroll_to_item() {}, offset: () => ({y:0}), viewport_size: () => ({height:200}) }) },
  };
  const Dialog = new Function(...Object.keys(api), source.replace(/^import .*;\n/gm, "")
    .replace("export default class", "return class"))(...Object.values(api));
  const view = new Dialog();
  view.init({}, cx);
  view.replace(rows);
  return { view, input, actions, submit: handlers.submit, cx, intent: () => intent,
    mark(value: boolean) { marked = value; }, advance() { inputNumber++; } };
}

test("one chronological list includes siblings, offsets, exact ties, epoch and unknown dates", () => {
  const {view} = popup([row(6),row(5,"1969-12-31T23:59:59Z"),row(3,"1970-01-01T00:00:00Z"),
    row(2,"1970-01-01T05:30:00+05:30"),row(4,"1970-01-01T00:00:00.000001Z"),row(1)]);
  expect(view.reports.eligible).toEqual([4,2,3,5,1,6].map(token));
  expect(instant("2026-12-01T10:00:00-07:00")).toBe(instant("2026-12-01T17:00:00Z"));
  expect(instant("2026-02-31T00:00:00Z")).toBe(-Infinity);
});

test("search covers all labels, and nonmatching retained drafts require their own Return", () => {
  const {view, input, submit, actions} = popup([{...a,machine:"mini"}]);
  for (const label of ["Tide-1","RAIN","weather"," mini ","Astra","Nora","design","archive.html"]) {
    input.set_value(label);
    expect(view.highlight).toBe(a.lavish_scope);
  }
  view.receive({retained:[{...a,handle:"8"}],visible:a.lavish_scope});
  input.set_value("absent");
  submit();
  expect(actions.at(-1)[0]).toBe("cancel");
  view.actions().get("return-8")();
  expect(actions.at(-1)).toEqual(["return",a.lavish_scope,a.ticket,"8"]);
});

test("refresh keeps an exact highlight and disarms changed clicks, offers and Return", () => {
  const {view, submit, actions} = popup();
  submit();
  view.replace([row(2,"2026-01-01T00:00:00Z"),a]);
  expect(view.highlight).toBe(a.lavish_scope);
  expect(view.pending).toBe(a.lavish_scope);
  view.receive({fallback:a.lavish_scope});
  view.replace([{...a,ticket:b.ticket},b]);
  view.pick(a.lavish_scope,a.ticket);
  submit();
  expect(view.highlight).toBeNull();
  expect(view.external).toBeNull();
  expect(actions.at(-1)[0]).toBe("cancel");
  view.select(b.lavish_scope);
  view.replace([a]);
  submit();
  expect(actions.filter(r => r[0] === "open")).toHaveLength(1);
});

test("A to B to A rejects stale replies, duplicate keys and pre-edit offers", () => {
  const {view, actions, input, submit, intent, advance} = popup();
  submit();
  const old = intent();
  view.navigate(1); view.navigate(-1);
  view.receive({intent:old, error:"late", scope:a.lavish_scope});
  expect(view.pending).toBe(a.lavish_scope);
  const next = {event:1,intent:intent(),key:"ArrowDown",input:1};
  advance();
  view.receive(next);
  expect(view.pending).toBe(a.lavish_scope);
  const key = {...next,event:2,input:2};
  view.receive(key); view.receive(key);
  expect(view.pending).toBe(b.lavish_scope);
  expect(actions).toHaveLength(4);
  input.set_value(" rain ");
  submit();
  input.set_value("Rain");
  expect(view.pending).toBeNull();
  expect(actions.at(-1)[0]).toBe("cancel");
});

test("direction wraps eligible matches, takes the pending cursor and skips stale rows", () => {
  const {view} = popup();
  view.replace([a,b,c,{...row(4),ticket:null}]);
  view.receive({key:"ArrowUp"});
  expect(view.pending).toBe(c.lavish_scope);
  view.receive({key:"ArrowDown"});
  expect(view.pending).toBe(a.lavish_scope);
  view.receive({key:"ArrowDown", anchor:b.lavish_scope, web:true});
  expect(view.pending).toBe(c.lavish_scope);
});

test("panel can precede discovery, Tab cancels it and composition suppresses submit", () => {
  const {view, actions, cx, mark, submit} = popup([]);
  view.receive({opening:c.lavish_scope});
  expect(actions.at(-1)).toEqual(["panel",c.lavish_scope,"",""]);
  view.key({key:"tab",modifiers:{}},cx);
  expect(view.pending).toBeNull();
  expect(actions.at(-1)[0]).toBe("cancel");
  view.replace([a,b,c]);
  view.select(a.lavish_scope);
  mark(true); submit();
  expect(actions.at(-1)[0]).toBe("cancel");
  mark(false); submit();
  expect(actions.at(-1)[0]).toBe("open");
});

test("a third click opens directly and only then nominates older hidden editors", () => {
  const d = row(4);
  const {view, actions, intent} = popup([a,b,c,d]);
  const retained = [{...a,handle:"6",used:5},{...b,handle:"7",used:3}];
  view.receive({retained,visible:a.lavish_scope});
  view.pick(c.lavish_scope,c.ticket);
  expect(actions).toEqual([["open",c.lavish_scope,c.ticket,""]]);
  const current = intent();
  retained.push({...c,handle:"8",used:6});
  view.receive({retained,visible:c.lavish_scope,activated:true,intent:current});
  expect(actions.at(-1)).toEqual(["recycle",b.lavish_scope,b.ticket,"7"]);
  expect(intent()).toBe(current);
  expect(view.pending).toBeNull();
  expect(view.external).toBeFalsy();
  expect([...view.actions().keys()].some(k => k.startsWith("release"))).toBe(false);
  // B vetoes eviction. It must not prevent saving A or opening D.
  view.receive({opening:d.lavish_scope});
  expect(actions.at(-1)).toEqual(["panel",d.lavish_scope,"",""]);
  view.receive({retained:[...retained,{...d,handle:"9",used:7}],visible:d.lavish_scope,activated:true});
  expect(actions.slice(-2)).toEqual([["recycle",a.lavish_scope,a.ticket,"6"],["recycle",b.lavish_scope,b.ticket,"7"]]);
});

test("ordinary and legacy selections never require a free view", () => {
  for (const legacy of [false,true]) {
    const rows = Array.from({length:10},(_,n) => ({...row(n+1),legacy,ticket:legacy ? "" : token(n+11)}));
    const {view,actions} = popup(rows);
    const retained: any[] = [];
    for (const r of rows) {
      view.pick(r.lavish_scope,r.ticket);
      expect(actions.at(-1)).toEqual(["open",r.lavish_scope,r.ticket,""]);
      retained.push({...r,used:retained.length,handle:String(retained.length+1)});
      view.receive({retained:[...retained],visible:r.lavish_scope,activated:true});
    }
    expect(actions.filter(([verb]) => verb !== "open").every(([verb]) => !legacy && verb === "recycle")).toBe(true);
    expect(view.returns()).toHaveLength(0);
    expect(view.visible).toBe(rows[9].lavish_scope);
  }
});

test("Tab reveals and returns to protected editors outside the filter", () => {
  const {view,input,cx,actions} = popup();
  view.receive({retained:[a,b,c].map((r,i) => ({...r,handle:String(i+1)})),visible:c.lavish_scope});
  input.set_value("no matches");
  let revealed;
  view.returnScroll.scroll_to_item = (i: number) => { revealed = i; };
  view.headerAction = "return-2";
  view.key({key:"tab",modifiers:{}},cx);
  expect(revealed).toBe(2);
  view.key({key:"enter",modifiers:{}},cx);
  expect(actions.at(-1)).toEqual(["return",c.lavish_scope,c.ticket,"3"]);
});

const cursor = "0000000100000000000001".padEnd(64,"1");
function page(rows=[a],offset=0, total=1) {
  return {schema:"shipyard.reports.v1", generation:1, installation:token(9), complete:true,
    sources:[{machine:"",binding:token(8),status:"fresh",observed_at:"2026-01-01T00:00:00Z",age_ms:1,issues:{}}],
    rows,offset,total,next:offset+rows.length<total?cursor:null,refresh_after_ms:4999};
}
function feed(...pages: any[]) {
  const calls: any[] = [];
  const local = JSON.stringify({mod:"shipyard-status",root:"/source",home:"/scratch",crew:"/source/.venv/bin/crew"});
  const host = {
    appHome: () => "/app", readTextFile: async () => local,
    async exec(...args: any[]) {
      calls.push(args);
      return {code:0,stdout:JSON.stringify(pages.shift())};
    }
  };
  return {host,calls,local};
}

test("laptop-only feed consumes all pages, retries one torn read, strips extra private fields", async () => {
  const first = page([a],0,2), last = page([b],1,2);
  const {host,calls} = feed(first,{...last,generation:2},first,{...last,rows:[{...b,editor:"private"}]});
  const data = await readReports(host,()=>true,true);
  expect(data.rows).toEqual([a,b].map(r => ({...r,time:-Infinity})));
  expect(calls).toHaveLength(4);
  expect(calls[0]).toEqual(["/source/.venv/bin/shipyard-reports",
    ["--root","/source","--home","/scratch","list","--fresh"],{cwd:"/source",timeout:20000}]);
  expect(calls[1][1].slice(-2)).toEqual(["--after",cursor]);
});

test("reject broken pages, stale authority, repeated scopes and mid-read install changes", async () => {
  for (const data of [page([a,a],0,2),{...page(),next:cursor},{...page(),complete:false},
    {...page(),generation:true},page([{...a,page:"../a.html"}]),page([{...a,opening:0}]),
    {...page(),sources:[...page().sources,...page().sources]},page([{...a,title:"http://private"}]),
    {...page(),complete:false,sources:[{...page().sources[0],status:"stale"}]}]) {
    await expect(readReports(feed(data).host,()=>true,false)).rejects.toThrow();
  }
  const {host,local,calls} = feed(page());
  host.readTextFile = async () => calls.length ? local+" " : local;
  await expect(readReports(host,()=>true,false)).rejects.toThrow();
  await expect(readReports(host,()=>false,false)).rejects.toThrow();
  expect(calls).toHaveLength(1);
});


test("direct panel before the list arrives pins an exact browser offer", () => {
  const {view, actions} = popup([]);
  view.receive({opening:a.lavish_scope});
  expect(actions.at(-1)).toEqual(["panel",a.lavish_scope,"",""]);
  view.receive({fallback:a.lavish_scope,ticket:a.ticket,offer:a});
  expect(actions).toHaveLength(1);
  view.actions().get("external")();
  expect(actions.at(-1)).toEqual(["browser",a.lavish_scope,a.ticket,""]);
});

test("mixed pages preserve healthy rows and sort hour offsets as absolute instants", async () => {
  const noon = "2026-12-15T12:00:00+05", utc = "2026-12-15T07:00:00Z";
  expect(instant(noon)).toBe(instant(utc));
  for (const local of ["02:00:00-05","12:30:00+0530","12:30:15+05:30:15","12:30:15.5+053015.5","07:00:00+00:00:00.5"])
    expect(instant("2026-12-15T"+local)).toBe(instant(utc));
  for (const invalid of ["12:00:00+24", "12:00:00+0500:30", "12:0000+05"])
    expect(instant("2026-12-15T"+invalid)).toBe(-Infinity);
  const pages = feed(page([row(1,utc)],0,3),page([row(2,noon),row(3,"2026-12-15T07:01:00Z")],1,3));
  const data = await readReports(pages.host,()=>true,false);
  expect(popup(data.rows).view.reports.eligible).toEqual([3,1,2].map(token));
});

test("the current reply folds each queued direction once, just like sequential navigation", () => {
  for (const web of [true,false]) {
    const {view,actions,intent} = popup();
    view.visible=a.lavish_scope;
    const one={event:1,key:"ArrowDown",web,directions:["ArrowDown"],intent:0};
    const two={...one,event:2,intent:intent(),directions:["ArrowDown","ArrowDown"]};
    view.receive(one); view.receive(two); view.receive(two);
    expect(view.pending).toBe(c.lavish_scope);
    expect(actions).toEqual([["open",c.lavish_scope,c.ticket,""]]);
    const sequential=popup().view;
    sequential.visible=a.lavish_scope;
    sequential.receive({key:"ArrowDown",web});
    sequential.receive({key:"ArrowDown",web});
    expect(sequential.pending).toBe(c.lavish_scope);
  }
});

test("Return after an outage pairs the retained handle with only a current ticket", () => {
  const {view,actions} = popup();
  view.receive({retained:[{...a,handle:"8"}],visible:b.lavish_scope});
  view.replace([{...a,ticket:null},b]);
  view.actions().get("return-8")();
  expect(actions.filter(a=>a[0]==="isolate")).toEqual([["isolate",a.lavish_scope,a.ticket,"8"]]);
  expect(actions.some(a=>a[0]==="return")).toBe(false);
  view.receive({retained:[{...a,handle:"8",offline:true}],visible:b.lavish_scope});
  view.replace([{...a,ticket:c.ticket},b]);
  view.actions().get("return-8")();
  expect(actions.at(-1)).toEqual(["return",a.lavish_scope,c.ticket,"8"]);
  view.cancel();
  view.pick(a.lavish_scope,c.ticket);
  expect(actions.at(-1)).toEqual(["return",a.lavish_scope,c.ticket,"8"]);
  view.receive({opening:a.lavish_scope});
  expect(actions.at(-1)).toEqual(["panel",a.lavish_scope,c.ticket,"8"]);
});
