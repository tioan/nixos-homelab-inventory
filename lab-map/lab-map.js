/* The lab map (the page gen-lab-map.py filled in):
   the page brings sites, hosts and service chips as plain HTML plus a data
   block; this script adds what needs a browser.

   - A click on a service or host selects it: its relations are drawn as
     lines over the map (dependsOn, uses, backup target, endpoint via), the
     rest fades, and the detail panel shows its inventory entry. Names in
     the panel select too; a second click or Escape clears the selection.
   - A click on an endpoint tag of a chip selects the service with that
     endpoint: only its via line is drawn, and the panel marks it among the
     service's endpoints.
   - A click on an empty spot of the map, or the Enlarge button, opens a
     copy in the theme's GLightbox, where the page loads one;
     the copy works the same way.

   The selection is remembered per browser (localStorage). With instant
   navigation the theme swaps pages without a reload, so maps are set up on
   every page it shows (document$), not once. Only the site loads this
   file; the PDF shows the plain HTML. */
(() => {
  const NS = "http://www.w3.org/2000/svg";
  const KEY = "nx-labmap-selection";
  const TYPES = ["dep", "use", "bak", "via"];
  const esc = (s) => String(s ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const maps = new WeakMap();
  let lightbox = null;

  function setup(fig) {
    if (maps.has(fig)) return;
    const D = JSON.parse(fig.querySelector(".nx-lm-data").textContent);
    const H = D.hosts, S = D.services, T = D.text;
    const prov = (id) => D.providers[id]?.name || id;
    const svcOf = {}, guests = {};
    for (const [id, s] of Object.entries(S)) for (const h of s.hosts || []) (svcOf[h] ||= []).push(id);
    const parent = (h) => h?.runsOn || h?.inside;
    for (const [id, h] of Object.entries(H)) if (parent(h)) (guests[parent(h)] ||= []).push(id);
    const siteOf = (id) => H[id]?.site || (parent(H[id]) && siteOf(parent(H[id])));
    const edges = [];
    for (const [id, s] of Object.entries(S)) {
      for (const t of s.dependsOn || []) edges.push({ from: id, to: t, type: "dep" });
      for (const t of s.uses || []) edges.push({ from: id, to: t, type: "use" });
      for (const b of s.backup || []) if (b.to) edges.push({ from: id, to: b.to, type: "bak" });
      for (const [i, e] of (s.endpoints || []).entries()) if (e.via) edges.push({ from: id, to: e.via, type: "via", ep: i });
    }

    const map = fig.querySelector(".nx-lm-map");
    const svg = fig.querySelector(".nx-lm-edges");
    const detailEl = fig.querySelector(".nx-lm-detail");
    const state = { sel: null, showAll: false };
    try {
      const s = JSON.parse(localStorage.getItem(KEY));
      if (s && (s.kind === "svc" ? S[s.id] : H[s.id])) state.sel = s;
      // An endpoint the inventory no longer has: the service alone.
      if (state.sel?.ep != null && !S[state.sel.id]?.endpoints?.[state.sel.ep]) delete state.sel.ep;
    } catch { /* no storage: start with the default */ }
    if (!state.sel && S[fig.dataset.default]) state.sel = { kind: "svc", id: fig.dataset.default };

    function related() {
      const sel = state.sel;
      if (!sel) return { svcs: new Set(), hosts: new Set(), list: [] };
      const roots = new Set(sel.kind === "svc" ? [sel.id] : svcOf[sel.id] || []);
      const list = edges.filter((e) => (roots.has(e.from) || (sel.kind === "svc" && roots.has(e.to))) &&
        // With an endpoint picked, the via lines of the others stay out.
        !(sel.ep != null && e.type === "via" && e.from === sel.id && e.ep !== sel.ep));
      const svcs = new Set([...roots, ...list.flatMap((e) => [e.from, e.to])]);
      const hosts = new Set([...svcs].flatMap((s) => S[s]?.hosts || []));
      if (sel.kind === "host") {
        hosts.add(sel.id);
        if (parent(H[sel.id])) hosts.add(parent(H[sel.id]));
        (guests[sel.id] || []).forEach((g) => hosts.add(g));
      }
      return { svcs, hosts, list };
    }

    // Where a line between the centres of a and b leaves box a.
    function anchor(r, tx, ty) {
      const cx = r.x + r.w / 2, cy = r.y + r.h / 2, dx = tx - cx, dy = ty - cy;
      const t = Math.min(dx ? r.w / 2 / Math.abs(dx) : Infinity, dy ? r.h / 2 / Math.abs(dy) : Infinity);
      return [cx + dx * t, cy + dy * t];
    }
    function curve(a, b) {
      const p1 = anchor(a, b.x + b.w / 2, b.y + b.h / 2), p2 = anchor(b, a.x + a.w / 2, a.y + a.h / 2);
      const dx = p2[0] - p1[0], dy = p2[1] - p1[1], len = Math.hypot(dx, dy) || 1;
      const bend = Math.min(60, len * 0.18);
      const mx = (p1[0] + p2[0]) / 2 - (dy / len) * bend, my = (p1[1] + p2[1]) / 2 + (dx / len) * bend;
      // Arrow head as a path of its own, not a marker (conventions page).
      const ang = Math.atan2(p2[1] - my, p2[0] - mx), s = 6;
      const head = [ang - 0.45, ang + 0.45].map((t) => `${(p2[0] - s * Math.cos(t)).toFixed(1)} ${(p2[1] - s * Math.sin(t)).toFixed(1)}`);
      return [`M${p1[0].toFixed(1)} ${p1[1].toFixed(1)} Q${mx.toFixed(1)} ${my.toFixed(1)} ${p2[0].toFixed(1)} ${p2[1].toFixed(1)}`,
        `M${head[0]} L${p2[0].toFixed(1)} ${p2[1].toFixed(1)} L${head[1]}`];
    }
    function draw() {
      const base = map.getBoundingClientRect();
      // The lightbox scales nothing, but a zero-size map (hidden tab) has
      // nothing to draw on.
      if (!base.width) return;
      svg.setAttribute("width", map.offsetWidth);
      svg.setAttribute("height", map.offsetHeight);
      const boxes = {};
      map.querySelectorAll("[data-svc]").forEach((el) => {
        const r = el.getBoundingClientRect();
        (boxes[el.dataset.svc] ||= []).push({ x: r.left - base.left, y: r.top - base.top, w: r.width, h: r.height });
      });
      const R = related(), strong = new Set(R.list);
      svg.replaceChildren();
      for (const e of state.showAll ? edges : R.list) {
        const B = boxes[e.to] || [];
        if (!B.length) continue;
        for (const a of boxes[e.from] || []) {
          // A service on several hosts: from each copy to the nearest target.
          const b = B.reduce((m, r) => (Math.hypot(r.x - a.x, r.y - a.y) < Math.hypot(m.x - a.x, m.y - a.y) ? r : m));
          for (const [i, d] of curve(a, b).entries()) {
            const p = document.createElementNS(NS, "path");
            p.setAttribute("d", d);
            p.setAttribute("class", `e-${e.type}${i ? " head" : ""}${strong.has(e) ? "" : " faint"}`);
            svg.append(p);
          }
        }
      }
    }

    const pickSvc = (i) => `<button type="button" class="pick" data-pick-svc="${esc(i)}">${esc(S[i]?.name || i)}</button>`;
    const pickHost = (i) => `<button type="button" class="pick mono" data-pick-host="${esc(i)}">${esc(i)}</button>`;
    const list = (ids, f) => (ids.length ? `<span class="list">${ids.map(f).join("")}</span>` : "–");
    const rows = (r) => `<dl>${r.filter(Boolean).map(([k, v]) => `<dt>${k}</dt><dd>${v}</dd>`).join("")}</dl>`;
    const note = (n) => (n ? `<div class="note">${esc(n)}</div>` : "");

    function detail() {
      const sel = state.sel;
      if (!sel) {
        detailEl.innerHTML = `<div class="box-title">${T.selection}</div><p class="hint">${T.hint}</p>`;
        return;
      }
      if (sel.kind === "svc") {
        const s = S[sel.id];
        const by = (type) => edges.filter((e) => e.to === sel.id && e.type === type).map((e) => e.from);
        const endpoints = (s.endpoints || []).map((e, i) =>
          `<span class="ep${sel.ep == null ? "" : i === sel.ep ? " on" : " off"}">` +
          `<span class="mono">${esc(e.fqdn)}${e.port ? ":" + e.port : ""}</span> · ${T.expo[e.exposure] || esc(e.exposure)}` +
          (e.via ? ` ${T.via} ${pickSvc(e.via)}` : "") + "</span>").join("<br>");
        const backup = (s.backup || []).map((b) => esc(b.method) + (b.to ? ` → ${pickSvc(b.to)}` : "")).join("<br>");
        detailEl.innerHTML = `<div class="box-title">${T.service}</div><div class="ttl">${esc(s.name)}</div><div class="sub">${esc(s.software || "")}</div>` +
          rows([
            [T.runs_on, s.hosts ? list(s.hosts, pickHost) : esc(prov(s.provider))],
            [T.criticality, esc(s.criticality || "–")],
            [T.data, s.data === "stateful" ? T.stateful : T.stateless],
            [T.reachable, endpoints || "–"],
            [T.depends_on, list(s.dependsOn || [], pickSvc)],
            [T.uses, list(s.uses || [], pickSvc)],
            [T.backup, backup || `<span class="none">${T.none}</span>`],
            [T.needed_by, list([...new Set([...by("dep"), ...by("use")])], pickSvc)],
            by("bak").length && [T.backs_up, list(by("bak"), pickSvc)],
            by("via").length && [T.forwards, list(by("via"), pickSvc)],
          ]) + note(s.note);
      } else {
        const h = H[sel.id];
        const ifs = Object.entries(h.interfaces || {}).map(([n, i]) => `<span class="mono">${esc(n)}</span> ` +
          esc([i.medium === "wifi" ? T.wifi : i.medium === "ethernet" ? T.ethernet : null, i.network,
            i.ipv4 ? i.ipv4.address || i.ipv4.mode : null].filter(Boolean).join(" · "))).join("<br>");
        const contracts = (h.contracts || []).map((c) => esc(`${prov(D.contracts[c]?.provider)} (${c})`)).join(", ");
        const unlock = h.unlock && [h.unlock.methods.join(", ") || null, h.unlock.fallback ? `${T.fallback} ${h.unlock.fallback}` : null].filter(Boolean).join(" · ");
        const site = siteOf(sel.id), siteInfo = D.sites[site];
        detailEl.innerHTML = `<div class="box-title">${T.host}</div><div class="ttl mono">${esc(sel.id)}</div>` +
          rows([
            [T.kind, esc([T.kinds[h.kind] || h.kind, h.model?.startsWith(h.vendor) ? null : h.vendor, h.model].filter(Boolean).join(" · "))],
            [T.site, esc([site, siteInfo?.city].filter(Boolean).join(" · "))],
            h.runsOn && [T.runs_on, list([h.runsOn], pickHost)],
            h.inside && [T.inside, list([h.inside], pickHost)],
            guests[sel.id] && [T.guests, list(guests[sel.id], pickHost)],
            [T.owner, esc(D.owners[h.owner]?.name || h.owner)],
            [T.managed, h.managed ? T.managed_yes : T.managed_no],
            [T.criticality, esc(h.criticality || "–")],
            unlock && [T.unlock, esc(unlock)],
            ifs && [T.interfaces, ifs],
            contracts && [T.contract, contracts],
            [T.services, list(svcOf[sel.id] || [], pickSvc)],
          ]) + note(h.note);
      }
    }

    function apply() {
      const R = related(), sel = state.sel;
      fig.classList.toggle("focus", Boolean(sel));
      fig.querySelectorAll("[data-svc]").forEach((el) => {
        const on = Boolean(sel) && sel.kind === "svc" && el.dataset.svc === sel.id;
        el.classList.toggle("sel", on);
        el.classList.toggle("sel-ep", on && sel.ep != null);
        el.classList.toggle("rel", R.svcs.has(el.dataset.svc));
        el.querySelectorAll("[data-ep]").forEach((t) => t.classList.toggle("sel", on && sel.ep === Number(t.dataset.ep)));
      });
      fig.querySelectorAll("[data-hostcard]").forEach((el) => {
        el.classList.toggle("sel", Boolean(sel) && sel.kind === "host" && el.dataset.hostcard === sel.id);
        el.classList.toggle("rel", R.hosts.has(el.dataset.hostcard));
      });
      detail();
      draw();
    }
    function pick(kind, id, ep) {
      const same = state.sel && state.sel.kind === kind && state.sel.id === id && state.sel.ep === ep;
      state.sel = same ? null : ep == null ? { kind, id } : { kind, id, ep };
      try { localStorage.setItem(KEY, JSON.stringify(state.sel)); } catch { /* not remembered */ }
      apply();
    }

    const all = fig.querySelector(".nx-lm-all");
    all.checked = false;
    all.addEventListener("change", () => { state.showAll = all.checked; draw(); });
    new ResizeObserver(draw).observe(map);
    maps.set(fig, { pick, apply, clear: () => { state.sel = null; apply(); } });
    apply();
  }

  // Enlarge: a copy of the map in the theme's GLightbox, set up anew once
  // GLightbox has put it into the page.
  function enlarge(fig) {
    if (typeof GLightbox !== "function") return;
    const copy = fig.cloneNode(true);
    copy.classList.add("nx-labmap-enlarged");
    copy.querySelector(".nx-lm-edges").replaceChildren();
    if (lightbox) lightbox.destroy();
    lightbox = GLightbox({
      elements: [{ content: copy.outerHTML, width: "min(96vw, 1500px)", height: "auto" }],
      openEffect: "fade",
      closeEffect: "fade",
      draggable: false,
      touchNavigation: false,
    });
    lightbox.on("slide_after_load", () => document.querySelectorAll(".glightbox-container figure.nx-labmap").forEach(setup));
    lightbox.on("close", () => document.querySelectorAll("figure.nx-labmap").forEach((f) => maps.get(f)?.apply()));
    lightbox.open();
  }

  document.addEventListener("click", (ev) => {
    const fig = ev.target.closest?.("figure.nx-labmap");
    const m = fig && maps.get(fig);
    if (!m) return;
    const tag = ev.target.closest("[data-svc] [data-ep]");
    if (tag) return m.pick("svc", tag.closest("[data-svc]").dataset.svc, Number(tag.dataset.ep));
    const svc = ev.target.closest("[data-svc]:not(.demo),[data-pick-svc]");
    if (svc) return m.pick("svc", svc.dataset.svc || svc.dataset.pickSvc);
    const host = ev.target.closest("[data-hostcard],[data-pick-host]");
    if (host) return m.pick("host", host.dataset.pickHost || host.dataset.hostcard);
    const inLightbox = fig.closest(".glightbox-container");
    if (!inLightbox && (ev.target.closest(".nx-lm-zoom") || (ev.target.closest(".nx-lm-map") && !ev.target.closest("button,a,label")))) enlarge(fig);
  });
  document.addEventListener("keydown", (ev) => {
    const host = ev.target.closest?.("figure.nx-labmap [data-hostcard]");
    if (host && ev.target === host && (ev.key === "Enter" || ev.key === " ")) {
      ev.preventDefault();
      maps.get(host.closest("figure.nx-labmap"))?.pick("host", host.dataset.hostcard);
    } else if (ev.key === "Escape" && !document.querySelector(".glightbox-container")) {
      document.querySelectorAll("figure.nx-labmap").forEach((f) => maps.get(f)?.clear());
    }
  });

  const init = () => document.querySelectorAll("figure.nx-labmap").forEach(setup);
  if (typeof window.document$?.subscribe === "function") window.document$.subscribe(init);
  else if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init);
  else init();
  document.fonts?.ready.then(() => document.querySelectorAll("figure.nx-labmap").forEach((f) => maps.get(f)?.apply()));
})();
