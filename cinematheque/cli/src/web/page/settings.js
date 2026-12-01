// Setup and settings: creating a library or joining one, and what the
// Mac's Settings change (names, people, devices, sources, how often
// they're looked through, addresses, refreshing, and leaving). Only a
// browser on the server's own computer acts as its device, unless it's
// started with --permissive; any other is told so.

/// Where this device stands (setup.zig's `status`): whether this browser
/// acts as it, whether it has a library, and its names.
let standing = null;

/// Shows setup, or why this browser can't act as this device, unless it
/// has a library this browser acts in; whether it does.
async function gate() {
  standing = await api("status");
  if (standing.admin && standing.library) return true;
  document.body.classList.add("outside");
  main.replaceChildren(standing.admin ? setupPage() : outsidePage());
  return false;
}

/// Why a browser elsewhere on the network can't act as this device yet.
function outsidePage() {
  const local = `http://localhost:${location.port || 80}/`;
  return el("section", { class: "welcome" }, brand(),
    el("h1", {}, "Open Cinematheque on its own computer"),
    el("p", {}, "This server acts only for a browser on the computer it runs on: open ", el("code", {}, local), " there, or through an SSH tunnel to it."),
    el("p", { class: "dim" }, "To let every browser on the network act as it, start it with ", el("code", {}, "--permissive"), "."));
}

/// The app's mark and name, as the sidebar shows them.
function brand() {
  const mark = document.querySelector(".brand svg").cloneNode(true);
  // Its gradient its own: the sidebar's, hidden here, draws nothing.
  mark.querySelector("linearGradient").id = "brand-red-welcome";
  mark.querySelector("rect").setAttribute("fill", "url(#brand-red-welcome)");
  return el("div", { class: "brand" }, mark, "Cinematheque");
}

/// Create a Library, or Join a Library by a code, as the apps' welcome
/// offers them; then the library.
function setupPage() {
  const page = el("section", { class: "welcome" }, brand());
  const choices = () => page.replaceChildren(brand(),
    el("button", { type: "button", class: "choice", onclick: create },
      el("strong", {}, "Create a Library"), el("span", {}, "Start a new library of the videos on your network.")),
    el("button", { type: "button", class: "choice", onclick: join },
      el("strong", {}, "Join a Library"), el("span", {}, "Add this server to a library you, or someone else, already have.")));
  async function create() {
    await api("setup-create", {});
    // Its sources first, as a new library has none.
    location.replace("#settings");
    location.reload();
  }
  async function join() {
    const code = await api("setup-join", {});
    let waiting = true;
    page.replaceChildren(brand(),
      el("h1", {}, "Join a Library"),
      el("p", {}, "On a device already in the library, add a new device, and enter this code:"),
      codeView(code),
      copyButton(code),
      el("p", { class: "dim" }, "On a Mac, in Settings › Devices; on an Apple TV, in Settings › Your Devices, or People › Add Someone; or ", el("code", {}, `cinematheque person pair ${code}`), "."),
      el("button", { type: "button", onclick: async () => {
        waiting = false;
        await api("setup-join-stop", {});
        choices();
      } }, "Back"));
    // Joined once a member's device has added this one.
    while (waiting) {
      await new Promise((r) => setTimeout(r, 1000));
      const now = await api("status").catch(() => null);
      if (now?.library) return location.reload();
      if (now?.joining && now.joining !== code) return join();
    }
  }
  choices();
  return page;
}

/// A code, a digit to a box, in two groups of three, as it's typed.
function codeView(code) {
  const digits = (s) => [...s].map((d) => el("span", {}, d));
  return el("div", { class: "code", "aria-label": `Code ${code}` }, el("div", {}, ...digits(code.slice(0, 3))), el("div", {}, ...digits(code.slice(3))));
}

/// Copies a code shown, below it, saying so on the button a moment: by the
/// Clipboard API where the page is a secure context (localhost), else by a
/// selected field's copy, as a page over plain HTTP has no Clipboard API.
function copyButton(text) {
  const button = el("button", { type: "button", class: "copy", onclick: async () => {
    try {
      await navigator.clipboard.writeText(text);
    } catch {
      const field = el("textarea", { readonly: true, style: "position: fixed; opacity: 0" }, text);
      document.body.append(field);
      field.select();
      document.execCommand("copy");
      field.remove();
    }
    button.textContent = "Copied";
    setTimeout(() => { button.textContent = "Copy Code"; }, 1500);
  } }, "Copy Code");
  return button;
}

/// Settings, as the Mac's panes have them, on one page.
async function settingsPage() {
  const s = await api("settings");
  const page = el("div", { class: "settings" });
  const again = async () => page.replaceChildren(...(await settingsPage()).flatMap((p) => [...p.childNodes]));
  /// Does `name` with `body`, then shows settings again; a failure said.
  const act = (name, body) => api(name, body).then(again, (e) => problem(said(e)));
  const nameOf = (x, fallback) => x.name || fallback;

  // People, and this person's devices: their lists shown again in place as
  // one's added (while adding goes on) or removed, a note under each saying
  // what was removed, and what comes of it.
  const peopleNote = el("p", { class: "dim note", role: "status" });
  const devicesNote = el("p", { class: "dim note", role: "status" });
  const shownAgain = async () => {
    const now = await api("settings");
    peopleList.replaceChildren(...people(now));
    devicesList.replaceChildren(...devices(now));
  };
  /// Removes one, its row saying so meanwhile, then says it's done.
  async function remove(rowOf, name, body, note, said_) {
    rowOf.querySelectorAll("button").forEach((b) => { b.disabled = true; });
    rowOf.querySelector(".dim").textContent = "Removing…";
    try {
      await api(name, body);
      note.textContent = said_;
      await shownAgain();
    } catch (e) {
      problem(said(e));
      await shownAgain();
    }
  }
  const people = (s) => s.members.map((m) => {
    // Your own name, renamed in place by its pencil, as a device's is.
    const [name, rename] = m.you ? renamable(m.name, "Your name", "your name", (name) => act("name-person", { id: m.id, name })) : [nameOf(m, "Someone unnamed"), null];
    const r = row(name, m.you ? "You" : null, rename,
      m.you ? dimmed(minus, "Only another member can remove you") : icon(minus, "Remove…", `Remove ${nameOf(m, "this person")}…`, () => confirm(`Remove ${nameOf(m, "them")} from the library? They come back only by joining again, as someone new.`) &&
        remove(r, "member-remove", { id: m.id }, peopleNote, `Removed ${nameOf(m, "them")}. Their devices leave the library as each next syncs.`)));
    return r;
  });
  const devices = (s) => s.devices.map((d) => {
    // Every device's name, this server's too, renamed in place by its pencil.
    const [name, rename] = renamable(d.this ? d.name || standing.host : d.name, d.this ? standing.host : "Unnamed device", nameOf(d, "the device"), (name) => act("name-device", { id: d.id, name }));
    const r = row(name, d.this ? "This server" : seenText(d.seen), rename,
      d.this ? dimmed(minus, "This server leaves the library only by Leave This Library") : icon(minus, "Remove", `Remove ${nameOf(d, "the device")}`, () => remove(r, "device-remove", { id: d.id }, devicesNote, `Removed ${nameOf(d, "the device")}. It leaves the library as it next syncs, in a moment if it’s on; it can join again as a new device.`)));
    return r;
  });
  const peopleList = el("div", {}, ...people(s));
  const devicesList = el("div", {}, ...devices(s));
  // A note says only what was done last: adding (or starting to) clears it.
  const quiet = () => {
    peopleNote.textContent = "";
    devicesNote.textContent = "";
  };
  const added = () => {
    quiet();
    return shownAgain();
  };
  page.append(group("Sharing"));
  // Devices offering to be added, listed in each section, as the apps
  // list them.
  const feed = nearbyFeed(page);
  page.append(section("People", null, peopleList, peopleNote, newDevices("Add Someone", "join", feed, added, quiet)));
  page.append(section("Your Devices", null, devicesList, devicesNote, newDevices("Add a Device", "pair", feed, added, quiet)));

  page.append(group("Library"));

  // Sources, as the core orders and names them (by server and folders),
  // devices' downloads left out, as the apps leave them; each opened in a
  // new window by the web's external-link symbol (the Mac's Open in
  // Browser shows Safari's compass, macOS's own), and removed by its ⊖.
  const files = (n) => `${n.toLocaleString()} ${n === 1 ? "file" : "files"}`;
  const addServer = el("input", { type: "url", placeholder: "http://nas.local/videos/", "aria-label": "Server address" });
  page.append(section("Sources", "Folders and servers of videos. Cinematheque only reads them.",
    ...s.sources.map((src) => {
      const name = src.path.join(" › ");
      const removing = `Remove ${name}? Its ${files(src.copies)} leave the library on every device; they stay where they are.`;
      // How its last look here went, as Mail shows an account's: a ⚠︎ by
      // its name, the reason its tooltip; away (its device off) dimmed, no
      // failure.
      const outcome = src.last?.outcome;
      const shown = outcome === "failed"
        ? el("span", {}, name, " ", el("span", { class: "warn", title: `Couldn’t be reached: ${src.last.reason}`, "aria-label": `Couldn’t be reached: ${src.last.reason}` }, "⚠︎"))
        : name;
      return el("div", { class: "source" },
        row(shown, outcome === "away" ? `Away · ${files(src.copies)}` : files(src.copies),
          // Where it's reached: a device's own folder where it serves now,
          // none (dimmed) until it says.
          el("a", { class: "icon", href: src.address ?? undefined, "aria-disabled": src.address ? undefined : "true", target: "_blank", rel: "noopener noreferrer", title: "Open in a New Window", "aria-label": `Open ${name} in a new window` }, symbol(external)),
          icon(minus, "Remove…", `Remove ${name}…`, () => confirm(removing) && act("source-remove", { id: src.id }))),
      ...src.unavailable.map((u) => row(`/${u.dir} is unavailable`, `since ${new Date(u.since).toLocaleDateString()}`, null,
        icon(minus, "Remove Videos", `Remove the videos in /${u.dir}`, () => act("unavailable-remove", { id: src.id, dir: u.dir })))));
    }),
    // Once added, dimmed, saying so.
    s.media ? el("div", { class: "line" }, el("button", { type: "button", disabled: s.media.added, title: s.media.added ? "Already a source, above" : null, onclick: () => act("source-add-media", {}) }, `Add This Server’s Folder (${s.media.dir})`)) : null,
    el("form", { class: "line", onsubmit: (e) => { e.preventDefault(); act("source-add", { url: addServer.value }); } }, addServer, el("button", { type: "submit" }, "Add Server"))));

  // Looking for new videos.
  const every = el("select", { "aria-label": "Look for new videos", onchange: () => act("crawl-every", { hours: Number(every.value) }) },
    ...[[1, "Every Hour"], [3, "Every 3 Hours"], [24, "Every Day"], [168, "Every Week"], [0, "Manually"]].map(([h, label]) => el("option", { value: h, selected: h === s.crawl_every }, label)));
  const refreshing = el("p", { class: "dim", role: "status" });
  page.append(section("Looking for New Videos", "How often devices look through the sources by themselves (a NAS’s disks wake each time). Refresh Library looks at once; Refresh Fully also reads folders whose files changed in place, as retagging does.",
    el("div", { class: "line" }, every),
    el("div", { class: "line" }, button("Refresh Library", () => startRefresh("refresh")), button("Refresh Fully", () => startRefresh("refresh-fully"))),
    refreshing));
  showRefreshing(refreshing, s);
  async function startRefresh(name) {
    await api(name, {}).catch((e) => problem(said(e)));
    followRefresh(refreshing);
  }
  if (s.refreshing.phase !== "idle") followRefresh(refreshing);

  // Leaving.
  page.append(section("Leave This Library", "This server forgets the library, and can then create or join one afresh. What it added stays in the library.",
    el("div", { class: "line" }, button("Leave This Library…", leaveLibrary))));
  return [page];
}

/// Symbols for buttons that show no words, drawn as the web's are, in the
/// text's color: an external link, a square with an arrow leaving its
/// corner (opening in a new window, as Material's `open_in_new` and SF
/// Symbols' `arrow.up.right.square` show it); a pencil (renaming in place); and a
/// minus in a circle (removing from a list or the library, as macOS and iOS
/// show it; a trash is for deleting, files leaving a disk, which nothing
/// here does).
const external = '<path d="M13.5 4.5h6v6M19.5 4.5l-8 8M17.5 13.5v4.5a1.5 1.5 0 0 1-1.5 1.5H6a1.5 1.5 0 0 1-1.5-1.5V8A1.5 1.5 0 0 1 6 6.5h4.5"/>';
const minus = '<circle cx="12" cy="12" r="8.5"/><path d="M8 12h8"/>';
const pencil = '<path d="M15.5 5.5l3 3M4.5 19.5l1-4 10.5-10.5 3 3L8.5 18.5z"/>';

/// A row's action, a symbol alone: its name its tooltip, and what it acts
/// on its spoken label, as rows' actions are; buttons that start a flow
/// (Add a Device) keep their words.
function icon(shapes, title, label, onclick) {
  return el("button", { type: "button", class: "icon", title, "aria-label": label, onclick }, symbol(shapes));
}

/// A row's symbol that can't act now, dimmed, `why` its tooltip.
function dimmed(shapes, why) {
  return el("button", { type: "button", class: "icon", disabled: true, title: why, "aria-label": why }, symbol(shapes));
}

/// A symbol, from its SVG's shapes (constants above, never data).
function symbol(shapes) {
  const holder = el("span", { "aria-hidden": "true" });
  holder.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">${shapes}</svg>`;
  return holder;
}

/// A settings section: its heading (none for a group's only one), an
/// explanation, and its rows.
function section(name, note, ...rows) {
  return el("section", {}, name ? el("h3", {}, name) : null, note ? el("p", { class: "dim" }, note) : null, ...rows);
}

/// A group of sections' heading, as the apps' Settings head theirs:
/// Sharing, Library.
function group(name) {
  return el("h2", { class: "group" }, name);
}

/// A row: what it is, a note at its end, and two places for what's done
/// to it, `action` (renaming, opening) then `removal`, each kept empty
/// where a row has none, so every row's symbols line up in two columns.
function row(name, note, action, removal) {
  const slot = (symbol) => symbol ?? el("span", { class: "icon slot", "aria-hidden": "true" });
  return el("div", { class: "row" }, el("span", { class: "name" }, name), el("span", { class: "dim" }, note || ""), slot(action), slot(removal));
}

function button(label, onclick) {
  return el("button", { type: "button", onclick }, label);
}

/// A row's name and its pencil, for renaming in place: the name shown as
/// text (`placeholder`, dim, while there's none); the pencil swaps it for a
/// field holding it, Return or leaving the field saving a changed name,
/// Escape putting it back. `label` is what's renamed, spoken.
function renamable(value, placeholder, label, save) {
  const shown = el("span", { class: value ? null : "dim" }, value || placeholder);
  const button = icon(pencil, "Rename", `Rename ${label}`, () => {
    button.hidden = true;
    editInPlace(shown, value, placeholder, `Name for ${label}`, save, () => {
      button.hidden = false;
      button.focus();
    });
  });
  return [shown, button];
}

/// When a device last synced with this one, as "Seen 5 minutes ago", or
/// "Not seen yet".
function seenText(ms) {
  return ms ? `Seen ${ago(ms)}` : "Not seen yet";
}

/// How long ago `ms` was: "just now", "5 minutes ago", "yesterday".
function ago(ms) {
  const minutes = Math.round((Date.now() - ms) / 60000);
  const format = new Intl.RelativeTimeFormat(undefined, { numeric: "auto" });
  return minutes < 1 ? "just now" : minutes < 60 ? format.format(-minutes, "minute") : minutes < 1440 ? format.format(-Math.round(minutes / 60), "hour") : format.format(-Math.round(minutes / 1440), "day");
}

/// What went wrong, in words (an API failure is `name: status ErrorName`).
function said(e) {
  const why = String(e.message).split(" ").pop();
  return {
    WrongCode: "That isn’t the code the new device shows.",
    Closed: "That device stopped after too many wrong codes: it shows a new one.",
    TooManyWrongCodes: "That device stopped after too many wrong codes: it shows a new one.",
    BadAddress: "That isn’t a web address (http:// or https://, with a host).",
    ThisDevice: "That’s this server.",
    NoOneReached: "No other device of the library could be reached to take the change: try again once one is on.",
    Busy: "Something else is under way: try again once it’s done.",
  }[why] || e.message;
}

/// Devices offering to be added, polled while Settings shows (a look
/// takes 2 seconds), for each list of them to take: People's and Your
/// Devices', as the Mac's Devices pane lists New Devices.
function nearbyFeed(page) {
  const listeners = [];
  (async () => {
    let shown = false;
    for (;;) {
      if (!page.isConnected) {
        if (shown) return;
        await sleep(200);
        continue;
      }
      shown = true;
      const offering = await api("nearby").catch(() => null);
      if (offering && page.isConnected) for (const f of listeners) f(offering);
      await sleep(1000);
    }
  })();
  return { listen: (f) => listeners.push(f) };
}

/// Adding a device, in its section, as the apps' lists have it: those
/// offering nearby (from `feed`), each with its name, what kind it is, and a
/// box for its code; or one it can't find, by the address its command line
/// prints. As this person's own (`pair`) or someone new's (`join`). Added,
/// it's listed above (`added`); `quiet` clears what was said last.
function newDevices(title, kind, feed, added, quiet) {
  const status = el("p", { class: "dim", role: "status" }, "Looking for new devices nearby…");
  // What was added last, said in place of looking.
  let addedNote = "";
  const addedOne = (name) => {
    addedNote = `Added ${name || "a device"}.`;
    status.textContent = addedNote;
  };
  const list = el("div");
  const rows = new Map();
  // The devices added, by address, so one still offering a moment isn't
  // listed again.
  const taken = new Set();
  // A device it can't find, by the address its command line prints.
  const address = el("input", { type: "url", placeholder: "http://new.local:54863/pair", "aria-label": "Its address" });
  const byAddress = codeRow(address, () => address.value, "", () => {
    address.value = "";
    addedOne("");
  });
  byAddress.hidden = true;
  const toggle = button("Add by Address…", () => {
    byAddress.hidden = false;
    toggle.hidden = true;
    address.focus();
  });
  feed.listen((offering) => {
    const now = new Set(offering.map((o) => o.url));
    // Gone ones go, but one being typed into stays.
    for (const [url, row] of rows) if (!now.has(url) && !row.contains(document.activeElement)) {
      row.remove();
      rows.delete(url);
    }
    for (const o of offering) if (!rows.has(o.url) && !taken.has(o.url)) {
      // Its name, and under it what kind of device it is, if it says.
      const shown = el("span", { class: "name" }, o.name, o.model ? el("small", { class: "model" }, o.model) : null);
      const row = codeRow(shown, () => o.url, o.name, () => {
        taken.add(o.url);
        row.remove();
        rows.delete(o.url);
        addedOne(o.name);
      });
      rows.set(o.url, row);
      list.append(row);
    }
    status.textContent = addedNote || (rows.size ? "" : "Looking for new devices nearby…");
  });
  /// A device's row: its name (or a box for its address), and a box for
  /// its code; `onAdded` once it's added.
  function codeRow(name, url, named, onAdded) {
    const code = el("input", { inputmode: "numeric", pattern: "[0-9]{6}", maxlength: 6, placeholder: "Code", "aria-label": "Code", class: "code-input", required: true, oninput: () => { addedNote = ""; quiet(); } });
    return el("form", { class: "row", onsubmit: async (e) => {
      e.preventDefault();
      try {
        await api("pair", { url: url(), code: code.value, kind, name: named });
        code.value = "";
        onAdded();
        added();
      } catch (err) {
        code.value = "";
        problem(said(err));
      }
    } }, typeof name === "string" ? el("span", { class: "name" }, name) : name, code, el("button", { type: "submit", class: "primary" }, "Add"));
  }
  return el("div", { class: "adding" },
    el("h4", {}, title),
    el("p", { class: "dim" }, `On ${kind === "pair" ? "your" : "their"} new device, choose Join a Library; it shows here, with a code to enter.`),
    list, status, byAddress,
    el("div", { class: "line" }, toggle));
}

/// How Refresh Library is going, in `line`; else when this server last
/// refreshed, and how many sources couldn't be reached (not those away).
function showRefreshing(line, s) {
  const r = s.refreshing;
  const phase = { syncing: "Catching up…", crawling: `Looking for new videos: ${r.done} of ${r.total} sources`, describing: `Reading covers and descriptions: ${r.done} of ${r.total}` }[r.phase];
  line.textContent = phase || updatedText(s);
}

/// "Updated 5 minutes ago · 1 source couldn’t be reached".
function updatedText(s) {
  if (!s.refreshed) return "Not updated yet";
  const failed = s.sources.filter((src) => src.last?.outcome === "failed").length;
  return `Updated ${ago(s.refreshed)}` + (failed ? ` · ${failed} ${failed === 1 ? "source" : "sources"} couldn’t be reached` : "");
}

/// Follows Refresh Library until it's done, then shows the library afresh,
/// saying briefly in the status line if it failed whole.
async function followRefresh(line) {
  for (;;) {
    await new Promise((r) => setTimeout(r, 1000));
    const s = await api("settings").catch(() => null);
    if (!s) return;
    showRefreshing(line, s);
    if (s.refreshing.phase === "idle") {
      await reload();
      if (s.refreshing.said) show(s.refreshing.said);
      return;
    }
  }
}

/// Leaves the library, confirmed first.
async function leaveLibrary() {
  if (!confirm("Leave this library? This server forgets it, and its other devices stop syncing with it. It can't be undone; it can join again as a new device.")) return;
  try {
    await api("leave", {});
    location.replace("#");
    location.reload();
  } catch (e) {
    problem(said(e));
  }
}
