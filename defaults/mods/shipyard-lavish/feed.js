// Shipyard owns discovery and freshness. A picker may only publish a whole
// observation, even if a later page fails or the watcher restarts mid-read.
const token = s => typeof s === "string" && /^[0-9a-f]{64}$/.test(s);
const uint = n => Number.isSafeInteger(n) && n >= 0;
const healthy = s => ["fresh", "cached"].includes(s);
const label = s => typeof s === "string" && s.length <= 1024 &&
  !/[\x00-\x1f\x7f\ufffd]|(?:^|\s)\/|:\/\/|\/session\/|\b[0-9a-f]{16,64}\b/.test(s);

function check(ok) {
  if (!ok) throw Error("Invalid report snapshot");
}

// QuickJS and browsers differ on fractional seconds and offset spellings.
// Normalize before parsing, retaining the producer's microsecond precision.
export function instant(value) {
  if (typeof value !== "string" || value.length > 48) return -Infinity;
  // Most rows are already whole seconds in UTC. Check the round trip
  // because Date.parse can normalize invalid dates into another month.
  if (value.length === 20 && value.endsWith("Z")) {
    const ms = Date.parse(value);
    return Number.isFinite(ms) && new Date(ms).toISOString().slice(0, 19) === value.slice(0, 19) ? ms : -Infinity;
  }
  // Shipyard accepts ISO offsets down to the hour (+05) as well
  // as compact, colon-separated and fractional-second offsets. Date.parse
  // does not accept all those forms. Apply the signed offset to UTC.
  const m = /^(\d{4}-\d\d-\d\d)T([\d:.,]+)(Z|[+-][\d:.,]+)$/.exec(value);
  if (!m) return -Infinity;
  // Both clocks use HH, HHMM or HHMMSS, with consistent separators.
  const clock = /^(\d\d)(?:(:?)(\d\d)(?:\2(\d\d))?)?(?:[.,](\d+))?$/;
  const time = clock.exec(m[2]);
  const zone = clock.exec(m[3] === "Z" ? "00" : m[3].slice(1));
  if (!time || !zone) return -Infinity;
  const local = m[1] + "T" + time[1] + ":" + (time[3] || "00") + ":" + (time[4] || "00");
  const wall = Date.parse(local + "Z");
  if (!Number.isFinite(wall) || new Date(wall).toISOString().slice(0, 19) !== local) return -Infinity;
  // Match datetime.fromisoformat's microseconds and signed offset
  // bounds. An offset with zero whole seconds is treated as UTC.
  const fraction = parts => Number("0." + (parts[5] || "0").slice(0, 6));
  const seconds = 3600 * zone[1] + 60 * (zone[3] || 0) + Number(zone[4] || 0);
  if (seconds >= 86400) return -Infinity;
  const offset = seconds ? (seconds + fraction(zone)) * (m[3][0] === "-" ? -1 : 1) : 0;
  return wall + (fraction(time) - offset) * 1000;
}

function sources(page, fresh) {
  check(Array.isArray(page.sources) && page.sources.length && page.sources.length <= 64);
  const map = new Map();
  for (const s of page.sources) {
    check(typeof s.machine === "string" && (!s.machine || /^[a-zA-Z0-9][\w.-]{0,63}$/.test(s.machine)) &&
      !map.has(s.machine) && token(s.binding) &&
      (healthy(s.status) || ["stale","unavailable","unsupported","invalid"].includes(s.status)) &&
      (!fresh || s.status !== "cached"));
    check(s.observed_at === null ? s.age_ms === null && !healthy(s.status) && s.status !== "stale" :
      Number.isFinite(instant(s.observed_at)) && s.observed_at.endsWith("Z") && uint(s.age_ms) && s.age_ms < 30000);
    check(s.issues && typeof s.issues === "object" && !Array.isArray(s.issues));
    for (const [key, count] of Object.entries(s.issues)) {
      check((["label","time"].includes(key) || (!healthy(s.status) &&
        ["invalid","conflict","changed","unavailable","unsupported"].includes(key))) && uint(count) && count);
    }
    map.set(s.machine, s.status);
  }
  check(map.has("") && page.complete === page.sources.every(s => healthy(s.status)));
  return map;
}

function display(row, status, seen) {
  // Project only display fields. A future producer cannot accidentally
  // introduce a private route into a click, retained label or debug tree.
  const { lavish_scope, ticket, id, project, title, agent, secondmate, owner,
    machine, page, opening, state, lavish_updated_at } = row;
  const time = instant(lavish_updated_at);
  check(token(lavish_scope) && !seen.has(lavish_scope) &&
    (status === "stale" ? ticket === null : (healthy(status) || status === "invalid") && token(ticket)));
  check([title, agent, secondmate].every(label) && typeof id === "string" && /^[A-Z][A-Z0-9]{1,9}-[1-9]\d{0,63}$/.test(id) &&
    typeof project === "string" && /^[a-z][a-z0-9-]{0,31}$/.test(project) && !["mates","projects"].includes(project) &&
    typeof owner === "string" && owner.startsWith(id + "/") && /^[a-z][a-z0-9-]{0,31}$/.test(owner.slice(id.length + 1)) &&
    typeof page === "string" && !page.startsWith(".") && !/[\\/\x00-\x1f]/.test(page) &&
    /\.html?$/i.test(page) && byteSize(page) <= 255 && uint(opening) && opening && ["open","ended"].includes(state) &&
    (lavish_updated_at === null || Number.isFinite(time)));
  seen.add(lavish_scope);
  return { lavish_scope, ticket, id, project, title, agent, secondmate, owner,
    machine, page, opening, state, lavish_updated_at, time };
}

function byteSize(s) {
  return /^[\x00-\x7f]*$/.test(s) ? s.length : encodeURIComponent(s).replace(/%../g, "x").length;
}

async function collect(run, fresh) {
  const rows = [], seen = new Set(), cursors = new Set();
  let after, previous, signature;
  do {
    const {code, stdout} = await run(after ? ["--after", after] : fresh ? ["--fresh"] : []);
    check(code === 0 && typeof stdout === "string" && stdout.length <= 524288 &&
      !stdout.includes("\ufffd") && byteSize(stdout) <= 524288);
    const p = JSON.parse(stdout);
    check(p.schema === "shipyard.reports.v1" && token(p.installation) && uint(p.generation) && p.generation &&
      uint(p.total) && p.total <= 100000 && uint(p.refresh_after_ms) && p.refresh_after_ms <= 5000 &&
      p.offset === rows.length && Array.isArray(p.rows) && p.rows.length <= 128 && (p.rows.length || !p.total));
    const byMachine = sources(p, fresh);
    const fingerprint = JSON.stringify([p.installation, p.generation, p.total, p.complete,
      p.sources.map(s => [s.machine, s.binding, s.status, s.observed_at, s.issues])]);
    if (previous) check(signature === fingerprint && p.refresh_after_ms <= previous.refresh_after_ms &&
      p.sources.every((s, i) => s.age_ms >= previous.sources[i].age_ms));
    signature = fingerprint;
    previous = p;
    for (const row of p.rows) rows.push(display(row, byMachine.get(row.machine), seen));
    after = p.next;
    check(rows.length === p.total ? after === null : rows.length < p.total && token(after) &&
      !cursors.has(after) && parseInt(after.slice(0, 8), 16) === rows.length &&
      parseInt(after.slice(8, 22), 16) === p.generation);
    cursors.add(after);
  } while (after);
  const {installation, generation, complete, refresh_after_ms} = previous;
  return {installation, generation, complete, refresh_after_ms, rows, sources: previous.sources};
}

export async function readReports(host, current, fresh) {
  const path = host.appHome() + "/mods/shipyard-status/.shipyard.json";
  const raw = await host.readTextFile(path);
  const {mod, root, home, crew} = JSON.parse(raw);
  check(mod === "shipyard-status" && [root, home, crew].every(s =>
    typeof s === "string" && s.startsWith("/") && !s.includes("\0")));
  let continuation = false;
  const run = args => {
    check(current());
    continuation = args[0] === "--after";
    // Explicit absolute laptop paths. Passing the current space's machine
    // here would let a remote workspace supply a different installation.
    return host.exec(root + "/.venv/bin/shipyard-reports",
      ["--root", root, "--home", home, "list", ...args], {cwd: root, timeout: 20000});
  };
  let result;
  try { result = await collect(run, fresh); }
  catch (error) {
    if (!continuation || !current()) throw error;
    result = await collect(run, fresh);
  }
  check(current() && await host.readTextFile(path) === raw && current());
  return result;
}
