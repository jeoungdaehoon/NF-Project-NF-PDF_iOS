// Bundled from nf-project-portal/src/lib/html-attachment-controls.ts for offline previews.
(() => {
  "use strict";
  const root = document.querySelector("main") || document.body;
  if (!root || document.querySelector("nf-document-filter,input,button,form,iframe,textarea,select")) return;
  // Native viewers also run this as an isolated, bundled user script.
  if (!document.currentScript && document.querySelector("script:not([data-nf-document-controls])")) return;
  if (!root.querySelector("h1,h2,h3,h4,article,section,details,table,ul,ol,p")) return;
  const all = (element, selector) => Array.from(element.querySelectorAll(selector));
  const normalize = text => text.normalize("NFKC").toLowerCase().replace(/\s+/g, " ").trim();
  const headings = all(root, "h2").filter(h => h.textContent.trim() && !h.closest("header,nav,aside,footer"));
  const groups = [];
  for (const heading of headings) {
    const container = heading.closest("section,article,details");
    const parent = heading.parentElement;
    if (container && container !== root && container.querySelectorAll("h2").length === 1) {
      groups.push({label: heading.textContent.trim(), nodes: [container]});
    } else if (parent !== root && parent.matches("div") && !parent.querySelector("h1") && parent.querySelectorAll("h2").length === 1) {
      groups.push({label: heading.textContent.trim(), nodes: [parent]});
    } else {
      const nodes = [heading];
      for (let el = heading.nextElementSibling; el && !el.matches("h2,footer") && !el.querySelector("h2"); el = el.nextElementSibling) nodes.push(el);
      groups.push({label: heading.textContent.trim(), nodes});
    }
  }
  if (!groups.length) {
    for (const node of all(root,"section,details,article").filter(el => !el.parentElement.closest("section,details,article"))) {
      const label = node.querySelector("summary,h3,h4,h1")?.textContent.trim();
      if (label) groups.push({label, nodes: [node]});
    }
  }
  const first = groups[0]?.nodes[0];
  if (!first) groups.push({label: "", nodes: [root]});
  const card = "article,.card,[data-nf-card],details";
  const units = "li,tbody > tr,p,pre,blockquote";
  for (const group of groups) {
    const items = new Set();
    for (const node of group.nodes) {
      const candidates = [node, ...all(node,card + "," + units)];
      for (const el of candidates) {
        if (!el.matches(card + "," + units) || el.closest("header,nav,footer,aside") || el.hidden) continue;
        if (el.matches("tr") && !el.querySelector("td")) continue;
        if (el === node && (node === root || node.querySelector("h2")) && !el.matches("details")) continue;
        let outer = el.parentElement;
        while (outer && !items.has(outer)) outer = outer.parentElement;
        if (outer) continue;
        if (el.matches("p,pre,blockquote") && el.parentElement.closest("li,tr,blockquote")) continue;
        items.add(el);
      }
    }
    group.containers = group.nodes.filter(el => el !== root && !items.has(el));
    group.items = Array.from(items, el => ({el, text: normalize(el.textContent), open: el.open}));
    group.text = group.items.length ? "" : normalize(group.nodes.map(el => el.innerText).join(" "));
  }
  const host = document.createElement("nf-document-filter");
  host.style.cssText = "display:block;grid-column:1/-1;flex:1 0 100%;min-width:0;width:100%;box-sizing:border-box;margin:0 0 20px";
  const ui = host.attachShadow({mode:"open"});
  ui.innerHTML = '<style>' +
    ':host{color:inherit}*{box-sizing:border-box}section{font:14px/1.5 system-ui,-apple-system,sans-serif;text-align:left}' +
    'button,input{appearance:none;font:inherit;color:inherit;background:none;border:none;box-shadow:none;margin:0;padding:0}' +
    'button{cursor:pointer;white-space:nowrap;min-height:42px;padding:0 4px}button:focus-visible{outline:2px solid currentColor;outline-offset:-3px}' +
    'nav{display:flex;gap:18px;overflow-x:auto;scrollbar-width:thin;border-bottom:1px solid color-mix(in srgb,currentColor 16%,transparent)}' +
    'nav button{opacity:.68;border-bottom:2px solid transparent}nav button[aria-pressed=true]{opacity:1;font-weight:700;border-color:currentColor}' +
    'div{display:flex;align-items:center;gap:10px;padding:0 12px;border-radius:9px;margin-top:12px;background:color-mix(in srgb,currentColor 7%,transparent)}' +
    'input{flex:1;min-width:0;height:44px;font-size:16px;outline:none}input::placeholder{color:inherit;opacity:.58}' +
    'output{font-size:13px;opacity:.75;white-space:nowrap;font-variant-numeric:tabular-nums}p{margin:18px 0;text-align:center}button[hidden],nav[hidden]{display:none}' +
    '@media print{:host{display:none!important}}</style>' +
    '<section><nav aria-label="문서 구분"></nav><div role="search"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="10" cy="10" r="7"/><path d="M15 15l6 6"/></svg>' +
    '<input aria-label="문서 내용 검색" placeholder="문서 내용 검색" autocomplete="off" enterkeyhint="search"><button type="button" aria-label="검색어 지우기" hidden>✕</button><output aria-live="polite"></output></div><p hidden>검색 결과가 없습니다.</p></section>';
  const nav = ui.querySelector("nav"), input = ui.querySelector("input"), clear = ui.querySelector("button");
  const empty = ui.querySelector("p"), total = ui.querySelector("output");
  const labels = [...new Set(groups.map(group => group.label).filter(label => label && label !== "전체"))];
  let selected = "";
  const style = document.createElement("style");
  style.textContent = "[data-nf-filtered]{display:none!important}";
  document.head.append(style);
  function update() {
    const query = normalize(input.value);
    let count = 0;
    for (const group of groups) {
      const active = !selected || group.label === selected;
      let matches = 0;
      for (const item of group.items) {
        const show = active && item.text.includes(query);
        item.el.toggleAttribute("data-nf-filtered", !show);
        if (item.el.matches("details")) item.el.open = query && show ? true : item.open;
        if (show) matches++;
      }
      if (!group.items.length && active && group.text.includes(query)) matches++;
      for (const node of group.containers) node.toggleAttribute("data-nf-filtered", !matches);
      count += matches;
    }
    for (const button of nav.children) button.setAttribute("aria-pressed", String(button.value === selected));
    clear.hidden = !input.value;
    empty.hidden = count !== 0;
    total.textContent = count + "건";
  }
  nav.hidden = !labels.length;
  for (const label of ["", ...labels]) {
    const button = document.createElement("button");
    button.type = "button";
    button.value = label;
    button.textContent = label || "전체";
    button.addEventListener("click", () => {
      selected = label;
      update();
      button.scrollIntoView({block:"nearest",inline:"nearest"});
    });
    nav.append(button);
  }
  function reset() { input.value = ""; update(); input.focus(); }
  clear.addEventListener("click", reset);
  input.addEventListener("input", update);
  input.addEventListener("keydown", e => { if (e.key === "Escape") reset(); });
  if (first) first.before(host);
  else {
    const title = root.querySelector("header,h1");
    if (title) title.after(host); else root.prepend(host);
  }
  update();
})();
