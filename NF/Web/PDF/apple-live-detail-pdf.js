((token, noteID, saved, useNativeEditor = false, pageZoom = 1, documentPath, backgroundTiles) => {
  const panels = '[data-linked-document-panel="true"]';
  const visible = node => node?.getClientRects().length && !node.hasAttribute('data-linked-document-closing');
  const matchesDetail = node => {
    if (!visible(node)) return false;
    const href = node.dataset.detailMarkupSource;
    return !documentPath || !href || decodeURIComponent(href.split('?')[0]) === documentPath;
  };
  const sourceFocus = document.activeElement;
  const focusedPanel = sourceFocus?.closest(panels);
  const note = noteID && Array.from(document.querySelectorAll('[data-nf-live-note-id]'))
    .find(node => node.dataset.nfLiveNoteId === noteID && visible(node));
  const detail = matchesDetail(focusedPanel) ? focusedPanel
    : !note && Array.from(document.querySelectorAll(panels)).reverse().find(matchesDetail);
  const panel = detail || note?.closest('#portal-content');
  const body = detail ? panel.querySelector('[data-linked-document-body="true"]') : panel;
  const bridge = window.webkit?.messageHandlers?.NFAppleLiveDetailPDF;
  if (!panel || !body || !bridge) return false;
  const isAttached = () => body.isConnected && (!note || detail || (note.isConnected && note.dataset.nfLiveNoteId === noteID));
  const header = detail ? panel.querySelector('[data-linked-document-header]') : panel.querySelector(':scope > .portal-titlebar');
  let nativePageZoom = useNativeEditor ? pageZoom : 0;
  let nativeWidth = 0, nativeHeight = 0;
  let previousViewport = '';

  let objects;
  let savedLayout;
  try {
    const value = saved ? JSON.parse(saved) : [];
    objects = Array.isArray(value) ? value : value.annotations;
    const dimensions = value.layout;
    if (dimensions?.width > 0 && dimensions.width <= 16384 && dimensions.content > 0 && dimensions.content <= dimensions.width) {
      savedLayout = dimensions;
    }
    if (!Array.isArray(objects) || objects.some(item => !item || typeof item.id !== 'string' || typeof item.kind !== 'string')) return false;
  } catch { return false; }

  // macOS uses the PDF editor. Keep older portal-link markers available to the page.
  const legacyObjects = objects;
  if (useNativeEditor) objects = objects.filter(item => ['document', 'link'].includes(item.kind));
  const life = new AbortController();
  const listen = (node, event, action, options = {}) => node.addEventListener(event, action, { ...options, signal: life.signal });
  const element = (tag, attributes = {}) => {
    const node = document.createElement(tag);
    for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
    return node;
  };
  const svg = (tag, attributes = {}) => {
    const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
    for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
    return node;
  };

  const icons = {
    close: 'M10 5H4v14h6m6-12 5 5-5 5m5-5H9',
    view: 'M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12m10-3a3 3 0 1 0 0 6 3 3 0 0 0 0-6',
    hand: 'M7 13V8a1 1 0 0 1 2 0v4-7a1 1 0 0 1 2 0v7-8a1 1 0 0 1 2 0v8-6a1 1 0 0 1 2 0v8l2-2a2 2 0 0 1 2 2l-3 6H9l-5-6a2 2 0 0 1 3-1Z',
    pen: 'M5 19l1-5L17 3l4 4-11 11-5 1zm10-14 4 4',
    handwriting: 'M3 18c4-9 8-13 10-13 4 0-2 11-5 11-2 0 0-6 4-6 5 0 0 7 4 7 2 0 4-2 5-3',
    highlighter: 'm4 16 4-5L17 2l5 5-9 9-5 4H4Zm4-5 5 5M3 22h12',
    sticker: 'M3 14 14 3Q17 0 21 4T21 10L10 21Q7 24 3 20T3 14ZM8 9l7 7m-5-9 7 7',
    neon: 'M12 2v4m6 0-2 3m5 3h-4M4 12H1m5-6 2 3m0 12v-7a4 4 0 0 1 8 0v7m-11 0h14',
    eraser: 'm3 15 11-12 8 7-10 11H9Zm5-5 8 7m-4 4h10',
    select: 'M6 3v17l5-5 4 7 3-2-4-7 7-1Z',
    shape: 'M4 4h16v16H4Z',
    text: 'M4 6V3h16v3M12 3v18m-4 0h8',
    image: 'M3 4h18v16H3Zm0 13 6-6 5 5 3-3 4 4M17 8h.1',
    connector: 'M6 6h8q4 0 4 4v4m-12-8a2 2 0 1 1-4 0 2 2 0 0 1 4 0m14 12a2 2 0 1 1-4 0 2 2 0 0 1 4 0',
    document: 'M6 3h9l5 5v13H6Zm9 0v5h5M9 12h8m-8 4h8',
    link: 'm10 13 4-4m-5 8-2 2a4 4 0 0 1-6-6l4-4a4 4 0 0 1 6 0m2-2 2-2a4 4 0 0 1 6 6l-4 4a4 4 0 0 1-6 0',
    undo: 'm9 5-5 5 5 5m-5-5h10q7 0 7 7',
    redo: 'm15 5 5 5-5 5m5-5H10q-7 0-7 7',
    minus: 'M4 12h16', plus: 'M4 12h16M12 4v16',
    settings: 'M4 6h16M4 12h16M4 18h16M8 3v6m8 0v6m-6 0v6',
    more: 'M4 12a1 1 0 1 0 2 0 1 1 0 1 0-2 0M11 12a1 1 0 1 0 2 0 1 1 0 1 0-2 0M18 12a1 1 0 1 0 2 0 1 1 0 1 0-2 0',
    front: 'M2 12l10 5 10-5M2 17l10 5 10-5M2 7l10-5 10 5-10 5zM7 7h10M10 5.5h4M10 8.5h4',
    back: 'M2 7l10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5M5 16l7 3.5 7-3.5',
    ruler: 'M2 16L16 2l6 6L8 22zM6 12l3 3M10 8l2 2M14 4l3 3',
    assign: 'M5 12l4 4L19 6',
    unassign: 'M4 12h16',
    list: 'M8 6h13M8 12h13M8 18h13M3 6h.1M3 12h.1M3 18h.1',
    dismiss: 'M6 6l12 12M6 18 18 6',
    trash: 'M3 6h18M8 6V3h8v3M5 6l1 15h12l1-15m-9 4v7m4-7v7',
  };
  if (backgroundTiles) {
    // A separate tight SVG per sticker keeps the path tappable, including when transparent.
    const tapes = backgroundTiles.filter(tile => tile.sticker);
    backgroundTiles = backgroundTiles.filter(tile => !tile.sticker);
    for (const item of objects) {
      if (item.kind === 'sticker' && item.markupLayer) tapes.push({
        layer: item.markupLayer, sticker: {points:item.points, stroke:item.color,
          thickness:item.width, roundness:item.roundness, pattern:item.pattern, visible:item.stickerVisible !== false}
      });
    }
    for (const layer of ['back', 'front']) {
      const visible = objects.filter(item => item.markupLayer === layer && item.kind !== 'sticker');
      if (!visible.length) continue;
      let width = 1, height = 1;
      const root = svg('svg');
      for (const object of visible) {
        const anchors = object.source && object.target
          ? objects.filter(item => item.id === object.source || item.id === object.target) : [object];
        for (const anchor of anchors) {
          const r = box(anchor);
          width = Math.max(width, Math.ceil(r.x + r.w + 18));
          height = Math.max(height, Math.ceil(r.y + r.h + 18));
        }
        root.append(renderObject(object));
      }
      root.setAttribute('width', width);
      root.setAttribute('height', height);
      const xml = new XMLSerializer().serializeToString(root);
      const bytes = new TextEncoder().encode(xml);
      let raw = '';
      for (let i = 0; i < bytes.length; i += 8192) raw += String.fromCharCode(...bytes.subarray(i, i + 8192));
      backgroundTiles.push({ layer, x: 0, y: 0, width, height, src: 'data:image/svg+xml;base64,' + btoa(raw) });
    }
    for (const {layer, sticker} of tapes) {
      if (!sticker.points?.length || !/^#[0-9a-f]{6}$/i.test(sticker.stroke)) continue;
      const pad = sticker.thickness + 1;
      const r = box({points:sticker.points});
      const x = r.x-pad, y = r.y-pad, width = r.w+pad*2, height = r.h+pad*2;
      const points = sticker.points.map(([px,py]) => [px-x,py-y].join(',')).join(' ');
      const root = svg('svg',{width,height});
      const tape = svg('polyline', {points, fill:'none', stroke:sticker.stroke,
        'stroke-width':sticker.thickness, 'stroke-linejoin':'round', opacity:sticker.visible ? 1 : 0});
      root.append(printedTape(tape, sticker.stroke, sticker.thickness, sticker.roundness, sticker.pattern));
      const src = 'data:image/svg+xml;base64,' + btoa(new XMLSerializer().serializeToString(root));
      backgroundTiles.push({layer,x,y,width,height,src,sticker:{...sticker,points}});
    }
    window.dispatchEvent(new CustomEvent('nf-markup-background', {
      detail: { ...savedLayout, request: token, tiles: backgroundTiles, pageZoom },
    }));
    return true;
  }
  const scrollAtEntry = { left: body.scrollLeft, top: body.scrollTop };
  const main = body.querySelector(':scope > #portal-main');
  const style = element('style');
  style.textContent = `
    [data-apple-live-detail] > [data-linked-document-viewport] { margin-top: var(--nf-apple-pdf-toolbar-height, 0px); }
    [data-apple-pdf-native-toolbar] > :is([data-apple-pdf-tools], [data-apple-pdf-popover], [data-apple-pdf-zoom-label]) { display: none !important; }
    #portal-content[data-apple-live-detail] > :is([data-apple-pdf-tools], [data-apple-pdf-popover], [data-apple-pdf-zoom-label]) { position: fixed; }
    #portal-content[data-apple-live-detail] > :is([data-apple-pdf-tools], [data-apple-pdf-popover]) {
      left: var(--nf-apple-pdf-note-left); max-width: var(--nf-apple-pdf-note-width);
    }
    #portal-content[data-apple-live-detail] > [data-apple-pdf-zoom-label] {
      right: var(--nf-apple-pdf-note-right); bottom: var(--nf-apple-pdf-note-bottom);
    }
    [data-apple-pdf-positioned] { position: relative; }
    [data-apple-pdf-body] { overflow: auto !important; overflow-anchor: none; touch-action: pan-x pan-y; }
    html [data-linked-document-body][data-apple-pdf-fixed-width], #portal-content[data-apple-pdf-fixed-width] > #portal-main {
      padding-left: var(--nf-apple-pdf-left) !important;
      padding-right: var(--nf-apple-pdf-right) !important;
      padding-top: var(--nf-apple-pdf-top) !important;
    }
    [data-linked-document-body][data-apple-pdf-fixed-width] > :not([data-apple-pdf-layer]),
    #portal-content[data-apple-pdf-fixed-width] > #portal-main {
      box-sizing: border-box;
      width: var(--nf-apple-pdf-content) !important;
      min-width: var(--nf-apple-pdf-content) !important;
      max-width: none !important;
      zoom: var(--nf-apple-pdf-inverse);
      transform-origin: top left;
      transform: scale(var(--nf-apple-pdf-scale));
    }
    #portal-content[data-apple-pdf-fixed-width] > .portal-titlebar {
      margin-bottom: var(--nf-apple-pdf-header-gap) !important;
    }
    #portal-content[data-apple-pdf-fixed-width] > #portal-main {
      margin-inline: var(--nf-apple-pdf-inset) 0 !important;
      overflow: visible !important;
    }
    [data-linked-document-body][data-apple-pdf-fixed-width] > .contents { display: block !important; }
    [data-apple-pdf-layer] { position: absolute; top: 0; left: 0; display: block; z-index: 2; pointer-events: none; }
    [data-apple-pdf-layer][data-drawing] { pointer-events: auto; touch-action: none; cursor: crosshair; }
    [data-apple-pdf-layer][data-hand] { pointer-events: auto; touch-action: pan-x pan-y pinch-zoom; cursor: grab; }
    [data-apple-pdf-layer] [data-pdf-object] { pointer-events: visiblePainted; cursor: pointer; }
    [data-apple-pdf-tools] {
      position: absolute; z-index: 5; inset: 6px 8px auto; display: flex; width: fit-content; max-width: calc(100% - 16px);
      align-items: center; gap: 4px; box-sizing: border-box; padding: 4px; border: 1px solid var(--card-border, #8886);
      border-radius: 10px; color: var(--foreground, CanvasText); background: var(--theme-surface-raised, Canvas);
      box-shadow: 0 4px 16px #0003;
    }
    [data-apple-pdf-tools] > [data-tool-scroll] {
      display: flex; align-items: center; gap: 2px; min-width: 0; overflow-x: auto; scrollbar-width: none;
    }
    [data-apple-pdf-tools] > [data-tool-actions] { display: flex; flex: none; align-items: center; gap: 2px; }
    [data-apple-pdf-tools] button, [data-apple-pdf-popover] button, [data-apple-pdf-dialog] button {
      border: 0; background: transparent; color: inherit; border-radius: 6px;
    }
    [data-apple-pdf-tools] button {
      flex: none; display: inline-flex; align-items: center; justify-content: center; gap: 5px;
      padding: 0 8px; min-width: 32px; height: 32px; white-space: nowrap; font-size: 12px;
    }
    [data-apple-pdf-tools] button:enabled:hover,
    [data-apple-pdf-popover] button:hover { background: var(--theme-surface-hover, #8883); }
    [data-apple-pdf-tools] button:is([aria-pressed="true"], [aria-expanded="true"]),
    [data-apple-pdf-popover] button[aria-pressed="true"] {
      background: color-mix(in srgb, var(--detail-animation-color, currentColor) 20%, var(--theme-surface-raised, Canvas));
      color: var(--detail-animation-color, currentColor);
      box-shadow: inset 0 0 0 1px var(--detail-animation-color, currentColor);
    }
    [data-apple-pdf-tools] button:disabled { opacity: .4; }
    :is([data-apple-pdf-tools], [data-apple-pdf-popover]) svg { width: 17px; height: 17px; flex: none; }
    [data-apple-pdf-popover] {
      position: absolute; z-index: 6; top: var(--nf-apple-pdf-popover-top, 49px); left: 8px;
      display: grid; gap: 6px; align-content: start; padding: 8px;
      border: 1px solid var(--card-border, #8886); border-radius: 10px;
      color: var(--foreground, CanvasText); background: var(--theme-surface-raised, Canvas);
      width: min(320px, calc(100% - 16px)); max-height: calc(100% - var(--nf-apple-pdf-popover-top, 49px) - 8px);
      overflow: auto; overscroll-behavior: contain; box-sizing: border-box; font-size: 13px; box-shadow: 0 8px 28px #0004;
    }
    [data-apple-pdf-layers] { width: min(224px, calc(100% - 16px)); gap: 2px; }
    [data-apple-pdf-layers] [data-placement-heading] {
      margin-top: 6px; border-top: 1px solid var(--card-border, #8886); padding: 12px 8px 6px;
      color: var(--theme-muted, GrayText); font-size: 12px; font-weight: 500;
    }
    [data-apple-pdf-layers] [aria-pressed="true"]::after { content: '✓'; margin-left: auto; color: var(--detail-animation-color, currentColor); }
    [data-apple-pdf-popover] header, [data-apple-pdf-options] label {
      display: flex; align-items: center; justify-content: space-between; gap: 8px; padding: 4px 8px;
    }
    [data-apple-pdf-popover] header { border-bottom: 1px solid var(--card-border, #8886); }
    [data-apple-pdf-popover] header button { display: grid; place-items: center; width: 28px; height: 28px; }
    [data-apple-pdf-popover] [data-popup-menu-row] {
      display: flex; align-items: center; gap: 8px; width: 100%; min-height: 32px; padding: 5px 8px; text-align: left;
    }
    [data-apple-pdf-tool-menu] [data-tool-check] { margin-inline-start: auto; }
    [data-apple-pdf-options] {
      width: min(382px, calc(100% - 16px)); gap: 10px; padding: 0 14px 14px; border-radius: 16px;
      font-variant-numeric: tabular-nums; accent-color: var(--detail-animation-color, currentColor);
    }
    [data-apple-pdf-options] header {
      position: sticky; top: 0; z-index: 1; padding: 10px 0; font-size: 16px; background: inherit;
    }
    [data-apple-pdf-options] header strong { margin-right: auto; }
    [data-apple-pdf-options] header > svg { color: var(--detail-animation-color, currentColor); }
    [data-apple-pdf-options] label { padding: 0; min-height: 34px; }
    [data-apple-pdf-options] [role="group"] { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); gap: 5px; }
    [data-apple-pdf-options] [data-sticker-picker]:not([hidden]) {
      grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 6px;
    }
    [data-sticker-picker] button {
      display: grid; justify-items: center; gap: 3px; padding: 5px 3px; border-radius: 8px;
      background: #8882; font-size: 12px; line-height: 18px;
    }
    [data-apple-pdf-options] [data-sticker-picker] svg { width: 100%; height: 24px; }
    [data-apple-pdf-options] [data-pdf-shape] {
      display: grid; place-items: center; border-radius: 8px; height: 40px; background: #8882;
    }
    [data-apple-pdf-options] [data-pdf-shape] svg { width: 23px; height: 23px; }
    [data-apple-pdf-options] [data-neon-modes]:not([hidden]) {
      display: flex; gap: 2px; padding: 3px; background: #8882; border-radius: 9px;
    }
    [data-neon-modes] button { flex: 1; height: 34px; }
    [data-apple-pdf-options] [data-neon-modes] button[aria-pressed=true] {
      color: var(--detail-animation-color, currentColor);
      background: color-mix(in srgb, currentColor 16%, transparent);
    }
    [data-apple-pdf-options] [data-clear-neon]:not([hidden]) {
      display: flex; align-items: center; gap: 8px; min-height: 40px; padding-inline: 8px;
    }
    [data-apple-pdf-options] [data-pdf-preview] {
      width: 100%; height: 74px; border-radius: 9px;
      background: radial-gradient(circle, #8884 1px, transparent 1px) 0 0 / 13px 13px, #8881;
    }
    [data-apple-pdf-options] input[type="range"] { flex: 1; min-width: 0; }
    [data-apple-pdf-options] input[type="color"] { width: 42px; height: 30px; padding: 0; border: 0; }
    [data-apple-pdf-options] output { text-align: right; min-width: 42px; color: var(--theme-muted, GrayText); }
    [data-apple-pdf-options] label:last-child { border-top: 1px solid var(--card-border, #8886); padding-top: 10px; }
    [data-apple-pdf-dialog] {
      border: 1px solid var(--card-border, #8886); border-radius: 12px; width: min(420px, calc(100% - 24px));
      color: var(--foreground, CanvasText); background: var(--theme-surface-raised, Canvas); padding: 14px;
    }
    [data-apple-pdf-dialog]::backdrop { background: #0004; }
    [data-apple-pdf-dialog] form { display: grid; gap: 10px; }
    [data-apple-pdf-dialog] :is(input:not([type="hidden"]), textarea) {
      width: 100%; box-sizing: border-box; padding: 10px; border: none; outline: none; box-shadow: none;
      border-radius: 6px; color: inherit; background: var(--background, Canvas);
    }
    [data-apple-pdf-dialog] footer { display: flex; justify-content: flex-end; gap: 8px; }
    [data-apple-pdf-dialog] footer button { padding: 5px 12px; background: var(--theme-surface-hover, #8883); }
    [data-apple-pdf-dialog] [data-popup-menu-list] { max-height: 220px; overflow-y: auto; }
    [data-apple-pdf-document] {
      position: absolute; z-index: 7; inset: 54px 10px auto auto; width: min(460px, calc(100% - 20px));
      height: min(70%, 640px); display: flex; flex-direction: column; overflow: hidden;
      border: 1px solid var(--card-border, #8886); border-radius: 12px; background: var(--theme-surface-raised, Canvas);
      color: var(--foreground, CanvasText); box-shadow: 0 8px 28px #0004;
    }
    [data-apple-pdf-document] header { display: flex; padding: 8px 10px; justify-content: space-between; }
    [data-apple-pdf-document] iframe { flex: 1; min-height: 0; width: 100%; border: 0; }
    [data-apple-pdf-tools] [role="status"] { max-width: 160px; font-size: 11px; }
    [data-apple-pdf-zoom-label] {
      position: absolute; z-index: 4; right: 12px; bottom: 12px; border-radius: 999px; padding: 4px 8px;
      background: color-mix(in srgb, var(--theme-surface-raised, Canvas) 76%, transparent);
      color: var(--foreground, CanvasText); font: 12px system-ui; font-variant-numeric: tabular-nums; pointer-events: none;
    }
    @media (max-width: 580px) {
      [data-apple-pdf-tools] button { min-width: 36px; height: 36px; }
    }
    :is([data-apple-pdf-popover], [data-apple-pdf-popover] *, [data-apple-pdf-tools] *)[hidden] { display: none !important; }
  `;

  panel.setAttribute('data-apple-live-detail', '');
  panel.toggleAttribute('data-apple-pdf-native-toolbar', nativePageZoom > 0);
  body.toggleAttribute('data-apple-pdf-positioned', getComputedStyle(body).position === 'static');
  body.setAttribute('data-apple-pdf-body', '');
  document.head.append(style);

  const layer = svg('svg', { 'data-apple-pdf-layer': '', 'aria-label': 'PDFView 주석' });
  const drawing = svg('g');
  const preview = svg('g', { 'pointer-events': 'none' });
  layer.append(drawing, preview);
  body.append(layer);

  const toolbar = element('div', { 'data-apple-pdf-tools': '', role: 'toolbar', 'aria-label': '상세페이지 PDF 도구' });
  const toolScroll = element('div', { 'data-tool-scroll': '' });
  const toolActions = element('div', { 'data-tool-actions': '' });
  const options = element('div', { id: 'nf-apple-pdf-tool-options', 'data-apple-pdf-popover': '', 'data-apple-pdf-options': '', role: 'region', hidden: '' });
  const toolMenu = element('div', { id: 'nf-apple-pdf-tool-menu', 'data-apple-pdf-popover': '', 'data-apple-pdf-tool-menu': '', 'data-popup-menu-list': '', role: 'region', 'aria-label': '도구 지원', hidden: '' });
  const status = element('span', { role: 'status', hidden: '' });
  const zoomLabel = element('span', { 'data-apple-pdf-zoom-label': '', 'aria-label': '마크업 배율' });
  const fileInput = element('input', { type: 'file', accept: 'image/*', hidden: '' });
  toolbar.append(toolScroll, toolActions, status, fileInput);
  const layerMenu = element('div', { id: 'nf-apple-pdf-layers', 'data-apple-pdf-popover': '', 'data-apple-pdf-layers': '', 'data-popup-menu-list': '', role: 'region', 'aria-label': '쌓는 순서', hidden: '' });
  panel.append(toolbar, options, toolMenu, layerMenu, zoomLabel);

  function button(icon, label, action, parent = toolScroll) {
    const node = element('button', { type: 'button', title: label, 'aria-label': label });
    const graphic = svg('svg', { viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'stroke-width': 1.6, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true' });
    graphic.append(svg('path', { d: icons[icon] }));
    node.append(graphic);
    listen(node, 'click', action);
    parent.append(node);
    return node;
  }
  const closeButton = button('close', '마크업 비활성화', () => { void close(true); }, toolbar);

  const previous = [];
  const next = [];
  const transient = [];
  let active = 'view';
  let selected = null;
  let connectorSource = null;
  let gesture = null;
  let color = '#2563eb';
  let lineWidth = 2;
  let roundness = 40;
  let stickerPattern = 'flower';
  const inkStyles = new Map([['sticker', ['#f29db5', 32]], ['neon', ['#51e8a6', 4]]]);
  let neonMode = 'line';
  let shape = 'rectangle';
  let fill = false;
  let textSize = 17;
  let eraserSize = 8;
  let zoom = 1;
  let pinch = null;
  const initialPageZoom = pageZoom;
  const initialHeader = main && header ? header.offsetHeight : undefined;
  const initialCSS = getComputedStyle(main || body);
  const initialLeft = parseFloat(initialCSS.paddingLeft), initialRight = parseFloat(initialCSS.paddingRight);
  const initialTop = parseFloat(initialCSS.paddingTop);
  let documentLayout = savedLayout || null;
  let documentPopup = null;
  let dialog = null;
  let closed = false;
  let closing = false;
  let needsSave = false;
  let saving = null;
  let pendingLayout = 0;
  const timers = new Set();

  const undoButton = button('undo', 'PDF 실행 취소', () => restore(previous, next));
  const redoButton = button('redo', 'PDF 다시 실행', () => restore(next, previous));
  const minus = button('minus', '상세페이지 축소', () => changeZoom(zoom / 1.25));
  const plus = button('plus', '상세페이지 확대', () => changeZoom(zoom * 1.25));
  let guides = true;
  try { guides = localStorage.getItem('nf.markup.guides') !== 'false'; } catch {}
  const ruler = button('ruler', '자 및 정렬 가이드', () => {
    guides = !guides;
    ruler.setAttribute('aria-pressed', String(guides));
    try { localStorage.setItem('nf.markup.guides', String(guides)); } catch {}
    if (!guides) preview.querySelector('[data-markup-guides]')?.remove();
  });
  ruler.setAttribute('aria-pressed', String(guides));
  const supportedTools = new Map([
    ['view', '원본 보기·편집'], ['hand', '손 도구'], ['select', '선택'], ['pen', '펜'],
    ['handwriting', '손글씨'], ['highlighter', '형광펜'], ['sticker', '스티커'], ['neon', '네온'], ['eraser', '지우개'],
    ['shape', '도형'], ['text', '텍스트 주석'], ['image', '이미지 삽입'],
    ['connector', '연결선'], ['document', '문서 연결'], ['link', '웹 링크 연결'],
  ]);
  const inkTools = new Set(['pen', 'handwriting', 'highlighter', 'sticker', 'neon', 'shape', 'connector', 'document', 'link', 'text']);
  const passiveTools = new Set(['view', 'hand', 'image']);
  const toolsWithOptions = new Set([...inkTools, 'eraser', 'image', 'select']);
  const autoShowOptions = new Set(['shape', 'text', 'image', 'connector']);
  const toolButtons = new Map();
  const menuButtons = new Map();
  for (const [key, label] of supportedTools) {
    const node = button(key, label, () => chooseTool(key));
    node.setAttribute('data-apple-pdf-tool', key);
    toolButtons.set(key, node);
  }
  const remove = button('trash', '선택 주석 삭제', removeSelected);
  const more = button('more', '더보기', () => togglePopover(layerMenu), toolActions);
  more.setAttribute('aria-controls', layerMenu.id);
  const menuToggle = button('list', '도구 지원', () => togglePopover(toolMenu), toolActions);
  const settings = button('settings', '도구 상세 설정', () => togglePopover(options), toolActions);
  menuToggle.setAttribute('aria-controls', toolMenu.id);
  settings.setAttribute('aria-controls', options.id);

  function showPopover(popover = null) {
    layerMenu.hidden = popover !== layerMenu;
    if (!layerMenu.hidden) positionLayerMenu();
    more.setAttribute('aria-expanded', String(!layerMenu.hidden));
    toolMenu.hidden = popover !== toolMenu;
    options.hidden = popover !== options;
    menuToggle.setAttribute('aria-expanded', String(!toolMenu.hidden));
    settings.setAttribute('aria-expanded', String(!options.hidden));
  }
  function togglePopover(popover) {
    showPopover(popover.hidden ? popover : null);
    if (popover === toolMenu && !popover.hidden) menuButtons.get(active)?.focus();
  }
  function popoverHeader(popover, title, toggle) {
    const header = element('header');
    const heading = element('strong');
    heading.textContent = title;
    header.append(heading);
    button('dismiss', title + ' 닫기', () => {
      showPopover();
      toggle.focus({ preventScroll: true });
    }, header);
    popover.append(header);
    return heading;
  }
  popoverHeader(layerMenu, '쌓는 순서', more);
  for (const [icon, label] of [['front', '최상단'], ['back', '최하단']]) {
    const row = button(icon, label, () => {
      showPopover();
      more.focus({ preventScroll: true });
      const index = objects.findIndex(item => item.id === selected);
      const front = icon === 'front';
      if (gesture || index < 0 || index === (front ? objects.length - 1 : 0)) return;
      const reordered = objects.slice();
      const [item] = reordered.splice(index, 1);
      if (front) reordered.push(item);
      else reordered.unshift(item);
      change(reordered);
    }, layerMenu);
    row.setAttribute('data-popup-menu-row', '');
    row.append(document.createTextNode(label));
  }
  const placementHeading = element('div', { 'data-placement-heading': '' });
  placementHeading.textContent = '마크업 활성화';
  layerMenu.append(placementHeading);
  const placements = new Map();
  for (const [side, title] of [['front', '최상단'], ['back', '최하단']]) {
    const row = button(side, '마크업 활성화 ' + title, () => {
      showPopover();
      more.focus({ preventScroll: true });
      setPlacement(side);
    }, layerMenu);
    row.setAttribute('data-popup-menu-row', '');
    row.append(document.createTextNode(title));
    placements.set(side, row);
  }

  function setPlacement(side) {
    const mark = objects.find(item => item.id === selected);
    if (gesture || !mark || mark.markupLayer === side) return;
    change(objects.map(item => item === mark ? { ...item, markupLayer: side } : item));
  }
  const assignment = button('assign', '지정', () => {
    showPopover();
    more.focus({ preventScroll: true });
    setPlacement(objects.find(item => item.id === selected)?.markupLayer ? undefined : 'front');
  }, layerMenu);
  assignment.setAttribute('data-popup-menu-row', '');
  const assignmentLabel = document.createTextNode('');
  assignment.append(assignmentLabel);

  popoverHeader(toolMenu, '도구 지원', menuToggle);
  for (const [key, label] of supportedTools) {
    const node = button(key, label, () => {
      chooseTool(key);
      const button = toolButtons.get(key);
      button.focus({ preventScroll: true });
      const frame = button.getBoundingClientRect();
      const scroller = toolScroll.getBoundingClientRect();
      toolScroll.scrollLeft += Math.min(0, frame.left - scroller.left) + Math.max(0, frame.right - scroller.right);
    }, toolMenu);
    node.setAttribute('data-popup-menu-row', '');
    node.append(document.createTextNode(label));
    const check = element('span', { 'data-tool-check': '', 'aria-hidden': 'true', hidden: '' });
    check.textContent = '✓';
    node.append(check);
    menuButtons.set(key, node);
  }
  const optionTitle = popoverHeader(options, '도구 설정', settings);

  const optionIcon = svg('svg', { viewBox: '0 0 24 24', stroke: 'currentColor', 'stroke-width': 1.7, fill: 'none', 'aria-hidden': true });
  const optionPath = svg('path');
  optionIcon.append(optionPath);
  optionTitle.before(optionIcon);
  const toolPreview = svg('svg', { viewBox: '0 0 320 74', 'data-pdf-preview': '', 'aria-hidden': true });
  options.append(toolPreview);
  const neonModes = element('div', { 'data-neon-modes': '', role: 'group', 'aria-label': '네온 모양' });
  for (const [mode, title] of [['line','라인'], ['box','박스'], ['arrow','화살표']]) {
    const node = element('button', { type: 'button', 'aria-pressed': String(mode === neonMode) });
    node.textContent = title;
    listen(node, 'click', () => {
      neonMode = mode;
      for (const child of neonModes.children) child.setAttribute('aria-pressed', String(child === node));
      updatePreview();
    });
    neonModes.append(node);
  }
  options.append(neonModes);

  const stickerPicker = element('div', {role:'group', 'aria-label':'스티커 종류', 'data-sticker-picker':''});
  for (const [pattern, title] of [['flower','플라워'], ['heart','하트'], ['star','스타'], ['character','캐릭터'], ['fruit','과일'], ['check','체크'], ['ribbon','리본'], ['solid','기본']]) {
    const button = element('button', {type:'button', 'data-pattern':pattern});
    button.append(svg('svg', {viewBox:'0 0 68 24', 'aria-hidden':'true'}), document.createTextNode(title));
    listen(button, 'click', () => {
      stickerPattern = pattern;
      updatePreview();
    });
    stickerPicker.append(button);
  }
  options.append(stickerPicker);

  function field(label, input) {
    const node = element('label');
    node.append(document.createTextNode(label), input);
    if (input.type === 'range') {
      const value = element('output');
      const sync = () => { value.textContent = input.value + (label === '모서리 둥글기' ? '%' : ' px'); };
      input.setAttribute('aria-label', label);
      sync();
      listen(input, 'input', sync);
      node.append(value);
    }
    options.append(node);
    return input;
  }
  let moveStep = 2;
  try {
    const savedStep = Number(localStorage.getItem('nf.markup.moveStep'));
    if (Number.isInteger(savedStep) && savedStep >= 1 && savedStep <= 20) moveStep = savedStep;
  } catch {}
  const stepInput = field('이동 간격', element('input', {
    type: 'range', min: '1', max: '20', step: '1', value: moveStep, 'aria-label': '이동 간격',
  }));
  listen(stepInput, 'input', () => {
    moveStep = Number(stepInput.value);
    try { localStorage.setItem('nf.markup.moveStep', String(moveStep)); } catch {}
  });
  const colorInput = field('색상', element('input', { type: 'color', value: color }));
  const widthInput = field('두께', element('input', { type: 'range', min: '1', max: '36', value: lineWidth }));
  const roundInput = field('모서리 둥글기', element('input', { type: 'range', min: '0', max: '100', value: roundness }));
  listen(roundInput, 'input', () => { roundness = Number(roundInput.value); });
  const fillInput = field('도형 채우기', element('input', { type: 'checkbox' }));
  const textSizeInput = field('글자 크기', element('input', { type: 'range', min: '10', max: '48', value: textSize }));
  const eraserSizeInput = field('지우개 크기', element('input', { type: 'range', min: '6', max: '100', value: eraserSize }));
  const imageButton = button('image', '이미지 파일 가져오기', () => fileInput.click(), options);
  imageButton.setAttribute('data-popup-menu-row', '');
  const imageActions = element('div', { 'data-popup-menu-list': '' });
  options.append(imageActions);
  imageActions.append(imageButton);
  imageButton.append(document.createTextNode('이미지 파일 가져오기'));
  const shapeName = element('span');
  const shapes = element('div', { role: 'group', 'aria-label': '도형 종류' });
  for (const [value, label] of [['rectangle', '사각형'], ['rounded', '둥근 사각형'], ['ellipse', '원'], ['triangle', '삼각형'], ['arrow', '화살표']]) {
    const node = element('button', { type: 'button', 'data-pdf-shape': value, 'aria-pressed': String(value === shape) });
    node.setAttribute('aria-label', label);
    node.title = label;
    const icon = svg('svg', { viewBox: '0 0 36 36', 'aria-hidden': true });
    icon.append(renderObject({ kind: 'shape', shape: value, x: 3, y: 6, w: 30, h: 24, color: 'currentColor', width: 2 }));
    node.append(icon);
    if (value === shape) shapeName.textContent = label;
    listen(node, 'click', () => {
      shape = value;
      shapeName.textContent = label;
      updatePreview();
      for (const sibling of shapes.children) sibling.setAttribute('aria-pressed', String(sibling === node));
    });
    shapes.append(node);
  }
  const clearNeon = button('eraser', '네온 전체 삭제', () => { transient.length = 0; render(); }, options);
  clearNeon.setAttribute('data-clear-neon','');
  clearNeon.append('네온 전체 삭제');
  options.append(shapeName, shapes, stepInput.parentElement);
  listen(colorInput, 'input', () => { color = colorInput.value; });
  listen(widthInput, 'input', () => { lineWidth = Number(widthInput.value); });
  listen(fillInput, 'change', () => { fill = fillInput.checked; });
  listen(textSizeInput, 'input', () => { textSize = Number(textSizeInput.value); });
  listen(eraserSizeInput, 'input', () => { eraserSize = Number(eraserSizeInput.value); });
  function updatePreview() {
    const visible = inkTools.has(active) || active === 'eraser';
    toolPreview.toggleAttribute('hidden', !visible);
    if (!visible) return;
    const base = { kind: active, color, width: lineWidth, roundness, pattern: stickerPattern };
    if (active === 'sticker') {
      for (const button of stickerPicker.children) {
        const pattern = button.dataset.pattern;
        button.setAttribute('aria-pressed', String(pattern === stickerPattern));
        if (button.dataset.color !== color) {
          button.firstChild.replaceChildren(renderObject({ ...base, points:[[5,12],[63,12]], width:20, roundness:40, pattern }));
          button.dataset.color = color;
        }
      }
    }
    if (active === 'neon') {
      const d = {line:'M48 52C120 6 160 72 252 23',box:'M78 18H222V60H78Z',arrow:'M65 37H235M213 18L235 37 213 56'}[neonMode];
      const sample = svg('path', {d, fill:'none', stroke:color, 'stroke-width':lineWidth,
        'stroke-linecap':'round', 'stroke-linejoin':'round'});
      sample.style.filter = 'drop-shadow(0 0 4px ' + color + ')';
      toolPreview.replaceChildren(sample);
    } else if (active === 'shape') {
      toolPreview.replaceChildren(renderObject({ ...base, shape, fill, x: 116, y: 19, w: 88, h: 36 }));
    } else if (active === 'text') {
      const sample = svg('text', { x: 160, y: 37, 'text-anchor': 'middle', 'dominant-baseline': 'central', 'font-size': textSize, fill: color });
      sample.textContent = '텍스트 박스';
      toolPreview.replaceChildren(sample);
    } else if (active === 'document' || active === 'link') {
      const marker = renderObject({ ...base, x: 0, y: 0, w: 26, h: 26 });
      marker.removeAttribute('tabindex');
      marker.setAttribute('transform', 'translate(140.5 17.5) scale(1.5)');
      toolPreview.replaceChildren(marker);
    } else if (active === 'eraser') {
      const r = Math.min(34, eraserSize);
      toolPreview.replaceChildren(svg('path', { d: 'M30 37H' + (160-r) + 'M' + (160+r) + ' 37H290', stroke: 'var(--detail-animation-color, currentColor)', 'stroke-width': 6 }),
        svg('circle', { cx: 160, cy: 37, r, fill: 'none', stroke: 'var(--detail-animation-color, currentColor)', 'stroke-dasharray': '4 3' }));
    } else {
      const points = active === 'connector' ? [[40, 21], [160, 21], [160, 53], [280, 53]] : [[40, 37], [280, 37]];
      toolPreview.replaceChildren(renderObject({ ...base, points, width: active === 'highlighter' ? Math.max(14, lineWidth) : lineWidth }));
    }
  }
  listen(options, 'input', updatePreview);
  listen(options, 'change', updatePreview);
  showPopover();

  function setStatus(message) {
    status.textContent = message || '';
    status.hidden = !message;
    if (useNativeEditor && message) void bridge.postMessage({ token, nativeError: message }).catch(() => {});
  }
  function updateTools() {
    for (const [key, node] of toolButtons) {
      const pressed = key === active;
      node.setAttribute('aria-pressed', String(pressed));
      node.title = supportedTools.get(key) + (pressed ? ' · 선택됨' : '');
      const menuButton = menuButtons.get(key);
      menuButton.setAttribute('aria-pressed', String(pressed));
      menuButton.querySelector('[data-tool-check]').hidden = !pressed;
    }
    const title = supportedTools.get(active) + ' 설정';
    if (optionTitle.textContent !== title) optionTitle.textContent = title;
    if (options.getAttribute('aria-label') !== title) {
      options.setAttribute('aria-label', title);
      optionPath.setAttribute('d', icons[active]);
      options.scrollTop = 0;
      updatePreview();
    }
    clearNeon.hidden = neonModes.hidden = active !== 'neon';
    settings.disabled = !toolsWithOptions.has(active);
    colorInput.parentElement.hidden = !inkTools.has(active);
    stickerPicker.hidden = roundInput.parentElement.hidden = active !== 'sticker';
    widthInput.parentElement.hidden = !inkTools.has(active) || ['text', 'document', 'link'].includes(active);
    fillInput.parentElement.hidden = shapeName.hidden = shapes.hidden = active !== 'shape';
    textSizeInput.parentElement.hidden = active !== 'text';
    eraserSizeInput.parentElement.hidden = active !== 'eraser';
    imageActions.hidden = active !== 'image';
    layer.toggleAttribute('data-drawing', !passiveTools.has(active));
    layer.toggleAttribute('data-hand', active === 'hand');
    undoButton.disabled = !previous.length;
    redoButton.disabled = !next.length;
    remove.hidden = more.hidden = !selected;
    const placement = selected && objects.find(item => item.id === selected)?.markupLayer;
    assignmentLabel.data = placement ? '미지정' : '지정';
    assignment.title = '마크업 활성화 ' + assignmentLabel.data;
    assignment.setAttribute('aria-label', assignment.title);
    assignment.querySelector('path').setAttribute('d', placement ? icons.unassign : icons.assign);
    for (const [side, row] of placements) row.setAttribute('aria-pressed', String(side === placement));
    if (!selected && !layerMenu.hidden) showPopover();
    minus.disabled = zoom <= 1;
    plus.disabled = zoom >= 4;
    zoomLabel.textContent = Math.round(zoom * 100) + '%';
  }
  function setTool(value) {
    if (gesture) cancelGesture();
    if (inkTools.has(active)) inkStyles.set(active, [color, lineWidth]);
    active = value;
    [color, lineWidth] = inkStyles.get(value) || ['#2563eb', 2];
    colorInput.value = color;
    widthInput.min = value === 'sticker' ? '12' : '1';
    widthInput.max = value === 'sticker' ? '80' : '36';
    widthInput.value = String(lineWidth);
    widthInput.parentElement.querySelector('output').textContent = lineWidth + ' px';
    connectorSource = null;
    if (value !== 'select') selected = null;
    updateTools();
    render();
  }
  function chooseTool(value) {
    const wasActive = active === value;
    const showOptions = toolsWithOptions.has(value) && (wasActive ? options.hidden : autoShowOptions.has(value));
    setTool(value);
    showPopover(showOptions ? options : null);
  }
  function visibleBodyFrame() {
    const rect = body.getBoundingClientRect();
    const originX = rect.left + body.clientLeft, originY = rect.top + body.clientTop;
    const left = Math.max(0, originX);
    const top = Math.max(0, originY, !detail ? header?.getBoundingClientRect().bottom ?? 0 : 0);
    return {
      left, top, originX, originY,
      right: Math.min(document.documentElement.clientWidth, originX + body.clientWidth),
      bottom: Math.min(document.documentElement.clientHeight, originY + body.clientHeight),
    };
  }
  function publishViewport() {
    if (!useNativeEditor || closed || !isAttached()) return;
    const { left, top, right, bottom, originX, originY } = visibleBodyFrame();
    if (right <= left || bottom <= top) return;
    const viewport = JSON.stringify({
      x: left * nativePageZoom, y: top * nativePageZoom,
      width: (right - left) * nativePageZoom, height: (bottom - top) * nativePageZoom,
      scrollX: (body.scrollLeft + left - originX) * nativePageZoom,
      scrollY: (body.scrollTop + top - originY) * nativePageZoom,
      scale: zoom * nativePageZoom, zoom, pageZoom: nativePageZoom,
      contentWidth: Number(layer.getAttribute('width')) / zoom,
      contentHeight: Number(layer.getAttribute('height')) / zoom,
    });
    if (viewport === previousViewport) return;
    previousViewport = viewport;
    void bridge.postMessage({ token, viewport }).catch(() => {});
  }
  function nativeCommand(sessionToken, command, x, y) {
    if (!useNativeEditor || sessionToken !== token || closed || closing) return false;
    switch (command) {
      case 'close': return close(true);
      case 'zoom':
        // Acknowledge only after this frame has applied the scale and its
        // scroll anchor. The native bridge can then submit its newest input.
        return new Promise((resolve, reject) => requestAnimationFrame(() => {
          if (closed || closing || !isAttached()) return resolve(false);
          try {
            changeZoom(x);
            resolve(true);
          } catch (error) { reject(error); }
        }));
      case 'scroll':
        body.scrollBy(x / nativePageZoom, y / nativePageZoom);
        publishViewport();
        break;
      case 'extent':
        nativeWidth = x; nativeHeight = y;
        layout();
        break;
      default: return false;
    }
    return true;
  }
  function changeZoom(value, focus) {
    const nextZoom = Math.min(useNativeEditor ? 10 : 4, Math.max(useNativeEditor ? 0.1 : 1, value));
    if (!Number.isFinite(nextZoom) || nextZoom === zoom) return;
    const frame = focus ? body.getBoundingClientRect() : null;
    const x = focus ? Math.max(0, focus[0] - frame.left) : body.clientWidth / 2;
    const y = focus ? Math.max(0, focus[1] - frame.top) : body.clientHeight / 2;
    const left = (body.scrollLeft + x) / zoom, top = (body.scrollTop + y) / zoom;
    zoom = nextZoom;
    if (pendingLayout) {
      cancelAnimationFrame(pendingLayout);
      pendingLayout = 0;
    }
    layout({ left: left * zoom - x, top: top * zoom - y });
    if (!useNativeEditor) updateTools();
  }
  function box(object) {
    if (object.points?.length) {
      const p = object.points[0];
      let left = p[0], right = p[0], top = p[1], bottom = p[1];
      for (const [x, y] of object.points) { left = Math.min(left, x); right = Math.max(right, x); top = Math.min(top, y); bottom = Math.max(bottom, y); }
      return { x: left, y: top, w: Math.max(1, right - left), h: Math.max(1, bottom - top) };
    }
    return { x: object.x, y: object.y, w: object.w, h: object.h };
  }
  function layout(scrollTarget) {
    if (closed || !isAttached()) return;
    const width = body.clientWidth;
    if (!width) return;
    if (!documentLayout && width <= 16384) {
      const css = getComputedStyle(main || body);
      const left = parseFloat(css.paddingLeft), right = parseFloat(css.paddingRight);
      documentLayout = {
        width, content: main ? main.offsetWidth : Math.max(1, width - left - right),
        left, right, top: parseFloat(css.paddingTop), zoom: pageZoom,
        header: initialHeader,
        inset: main ? Math.max(0, parseFloat(css.marginLeft) || 0) : undefined,
      };
      needsSave = true;
      void saveAnnotations();
    }
    if (documentLayout) {
      // Keep line breaks and pixel-rounded table borders at their original zoom.
      // Only scale the rendered document, matching the annotation layer.
      const d = documentLayout;
      const ratio = pageZoom / (d.zoom || initialPageZoom);
      let inverse = Math.fround(1 / ratio);
      if (Math.fround(Math.fround(pageZoom) * inverse) < Math.fround(d.zoom || initialPageZoom)) {
        inverse = Math.fround(inverse * (1 + 2 ** -23));
      }
      const scale = zoom * ratio;
      const pad = main ? 1 : zoom;
      const fallback = Math.max(0, (d.width - d.content) / 2);
      const set = (key, value) => body.style.setProperty('--nf-apple-pdf-' + key, String(value));
      // Sticky controls stay at UI size. Only their space in document coordinates scales.
      if (main && header) set('header-gap', ((d.header ?? initialHeader) * zoom - header.offsetHeight) + 'px');
      set('content', d.content + 'px');
      set('inset', (d.inset ?? fallback) * scale + 'px');
      set('left', (d.left ?? initialLeft) * pad + 'px');
      set('right', (d.right ?? initialRight) * pad + 'px');
      set('top', (d.top ?? initialTop) * pad + 'px');
      set('inverse', inverse);
      set('scale', scale);
      body.setAttribute('data-apple-pdf-fixed-width', '');
    }
    const left = scrollTarget?.left ?? body.scrollLeft, top = scrollTarget?.top ?? body.scrollTop;
    // Measure the document extent independently of the annotation canvas.
    layer.setAttribute('width', 0);
    layer.setAttribute('height', 0);
    let maxX = Math.max(nativeWidth, Math.max(body.clientWidth, body.scrollWidth) / zoom);
    let maxY = Math.max(nativeHeight, Math.max(body.clientHeight, body.scrollHeight) / zoom);
    for (const object of objects) {
      const rect = box(object);
      if (rect.x + rect.w > maxX) maxX = rect.x + rect.w + 16;
      if (rect.y + rect.h > maxY) maxY = rect.y + rect.h + 16;
    }
    layer.setAttribute('width', maxX * zoom);
    layer.setAttribute('height', maxY * zoom);
    layer.setAttribute('viewBox', [0, 0, maxX, maxY].join(' '));
    body.scrollTo({ left, top, behavior: 'instant' });
    if (useNativeEditor) {
      publishViewport();
      return;
    }
    positionWebControls();
  }
  function positionLayerMenu() {
    const offset = Math.max(0, toolbar.offsetWidth - layerMenu.offsetWidth);
    layerMenu.style.left = toolbar.offsetLeft + offset + 'px';
  }
  function positionWebControls() {
    const height = toolbar.offsetHeight;
    const frame = !detail && visibleBodyFrame();
    const toolbarTop = frame ? frame.top : header?.offsetHeight ?? 0;
    panel.style.setProperty('--nf-apple-pdf-popover-top', toolbarTop + height + 11 + 'px');
    toolbar.style.top = toolbarTop + 6 + 'px';
    if (detail) {
      panel.style.setProperty('--nf-apple-pdf-toolbar-height', height + 12 + 'px');
    } else {
      panel.style.setProperty('--nf-apple-pdf-note-left', frame.left + 8 + 'px');
      panel.style.setProperty('--nf-apple-pdf-note-width', Math.max(1, frame.right - frame.left - 16) + 'px');
      panel.style.setProperty('--nf-apple-pdf-note-right', document.documentElement.clientWidth - frame.right + 12 + 'px');
      panel.style.setProperty('--nf-apple-pdf-note-bottom', document.documentElement.clientHeight - frame.bottom + 12 + 'px');
    }
    if (!layerMenu.hidden) positionLayerMenu();
  }
  if (useNativeEditor) listen(body, 'scroll', publishViewport, { passive: true });
  if (!detail) {
    const onScroll = useNativeEditor ? publishViewport : positionWebControls;
    if (!useNativeEditor) listen(body, 'scroll', onScroll, { passive: true });
    listen(window, 'scroll', onScroll, { passive: true });
    listen(window, 'resize', scheduleLayout);
  }
  listen(window, 'nfPortalMacZoomState', event => {
    const scale = event.detail?.percent / 100;
    if (scale >= .8 && scale <= 2) {
      pageZoom = scale;
      if (useNativeEditor) nativePageZoom = scale;
      scheduleLayout();
    }
  });
  function scheduleLayout() {
    if (closed || pendingLayout) return;
    pendingLayout = requestAnimationFrame(() => { pendingLayout = 0; layout(); });
  }

  // Local WKWebView documents can lack randomUUID. Keep UUID strings compatible with native ink.
  function markupID() {
    if (crypto.randomUUID) return crypto.randomUUID();
    const bytes = crypto.getRandomValues(new Uint8Array(16));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    const hex = Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
    return [hex.slice(0,8), hex.slice(8,12), hex.slice(12,16), hex.slice(16,20), hex.slice(20)].join('-');
  }

  // Keep each stroke's SVG self-contained for saved, embedded previews.
  function printedTape(node, color, width, roundness = 40, pattern = 'flower') {
    const id = 'nf-tape-' + markupID();
    const height = Math.min(36, Math.max(15, width * .92));
    const radius = Math.max(0, Math.min(100, roundness)) * width / 200;
    function add(parent, name, attrs) {
      const child = svg(name, attrs);
      parent.append(child);
      return child;
    }
    const defs = svg('defs');
    const [x,y] = (node.getAttribute("points") ?? "0,0").split(" ")[0].split(",").map(Number);
    const tile = add(defs,"pattern",{id, patternUnits:"userSpaceOnUse", width:height*2, height,
      x, y:y-height/2, viewBox:"0 0 60 30",stroke:"none",fill:"#fffaf5"});
    add(tile,"rect",{width:60,height:30,fill:color});
    function dot(fill, cx, cy, rx, ry = rx) {
      add(tile, "ellipse", {fill, cx, cy, rx, ry});
    }
    function polygon(fill, points, opacity = 1) {
      add(tile, "polygon", {fill, points: points.join(" "), opacity});
    }
    switch (pattern) {
      default:
      case "flower":
        dot("#fffaf5", 16.8, 15, 2.65);
        dot("#fffaf5", 14.9, 18.29, 2.65);
        dot("#fffaf5", 11.1, 18.29, 2.65);
        dot("#fffaf5", 9.2, 15, 2.65);
        dot("#fffaf5", 11.1, 11.71, 2.65);
        dot("#fffaf5", 14.9, 11.71, 2.65);
        dot("#ffba4a", 13, 15, 2.45);
        polygon("#fffaf5", [40, 7, 41, 11, 45, 12, 41, 13, 40, 17, 39, 13, 35, 12, 39, 11]);
        polygon("#fffaf5", [29, 21, 30, 23, 32, 24, 30, 25, 29, 27, 28, 25, 26, 24, 28, 23]);
        dot("#fffaf5", 28, 6, 1.5);
        dot("#fffaf5", 52, 21, 1.8);
        dot("#fffaf5", 3, 25, 1.2);
        break;
      case "heart":
        dot("#fff9ef", 11.16, 14, 4.8);
        dot("#fff9ef", 18.84, 14, 4.8);
        polygon("#fff9ef", [6.984, 16.4, 23.016, 16.4, 15, 24.08]);
        dot("#db4168", 40.92, 14, 3.85);
        dot("#db4168", 47.08, 14, 3.85);
        polygon("#db4168", [37.5705, 15.925, 50.4295, 15.925, 44, 22.085]);
        dot("#ff88a4", 10, 13, 1.45);
        dot("#fff9ef", 30, 7, 1.6);
        dot("#fff9ef", 53, 23, 1.45);
        dot("#fff9ef", 3, 21, 1.2);
        break;
      case "star":
        polygon("#ffda58", [14, 5, 16.9, 11, 23.5, 11.9, 18.7, 16.5, 19.9, 23.1, 14, 19.9, 8.1, 23.1, 9.3, 16.5, 4.5, 11.9, 11.1, 11]);
        polygon("#fffaf3", [42, 6, 44.3, 10.8, 49.6, 11.5, 45.7, 15.2, 46.7, 20.5, 42, 17.9, 37.3, 20.5, 38.3, 15.2, 34.4, 11.5, 39.7, 10.8]);
        polygon("#fffaf3", [29, 2, 30, 6, 34, 7, 30, 8, 29, 12, 28, 8, 24, 7, 28, 6]);
        dot("#fffaf3", 29, 22, 1.4);
        dot("#fffaf3", 54, 5, 1.25);
        dot("#fffaf3", 55, 21, 2);
        break;
      case "character":
        dot("#ae653d", 9, 10, 4.2);
        dot("#ae653d", 21, 10, 4.2);
        dot("#eaa467", 15, 16, 10, 8.6);
        dot("#fff1d9", 15, 19, 4, 3);
        dot("#fffbf5", 41, 10, 3, 7.8);
        dot("#fffbf5", 49, 10, 3, 7.8);
        dot("#ff99ae", 41, 9, 1.15, 4.6);
        dot("#ff99ae", 49, 9, 1.15, 4.6);
        dot("#fffbf5", 45, 18, 9.4, 7.6);
        dot("#4b3033", 11.3, 15, 1.15);
        dot("#4b3033", 18.7, 15, 1.15);
        dot("#4b3033", 15, 17.2, 1.5, 1.05);
        dot("#ff8198", 9, 17.6, 1.65, 1);
        dot("#ff8198", 21, 17.6, 1.65, 1);
        dot("#4b3033", 41.3, 17, 1.15);
        dot("#4b3033", 48.7, 17, 1.15);
        dot("#4b3033", 45, 19.2, 1.5, 1.05);
        dot("#ff8198", 39, 19.6, 1.65, 1);
        dot("#ff8198", 51, 19.6, 1.65, 1);
        dot("#fffaf5", 30, 7, 1.5);
        dot("#fffaf5", 57, 23, 1.5);
        break;
      case "fruit":
        dot("#fb475a", 14, 15, 8.8, 7.4);
        polygon("#fb475a", [6, 18, 22, 18, 16, 25, 12, 25]);
        polygon("#258758", [14, 12, 7, 9, 12, 8, 10, 4, 15, 7, 19, 4, 17, 8, 22, 9, 16, 12]);
        dot("#fff2b3", 10, 14, 0.8, 1.2);
        dot("#fff2b3", 17, 14, 0.8, 1.2);
        dot("#fff2b3", 14, 17, 0.8, 1.2);
        dot("#fff2b3", 9, 18, 0.8, 1.2);
        dot("#fff2b3", 18, 19, 0.8, 1.2);
        dot("#fff2b3", 13, 21, 0.8, 1.2);
        polygon("#258758", [37, 18, 45, 5, 47, 5, 52, 19, 50, 19, 46, 8, 39, 19]);
        dot("#258758", 41, 6, 5, 2.2);
        dot("#d32053", 38, 19, 5.7);
        dot("#fd385c", 51, 19, 5.8);
        dot("#fffaf5", 36, 17, 1.4);
        dot("#fffaf5", 49, 17, 1.4);
        dot("#fffaf5", 27, 8, 1.6);
        dot("#fffaf5", 26, 23, 1.2);
        break;
      case "check":
        polygon("#ffffff", [0, 0, 7.5, 0, 7.5, 30, 0, 30], 0.38);
        polygon("#ffffff", [15, 0, 22.5, 0, 22.5, 30, 15, 30], 0.38);
        polygon("#ffffff", [30, 0, 37.5, 0, 37.5, 30, 30, 30], 0.38);
        polygon("#ffffff", [45, 0, 52.5, 0, 52.5, 30, 45, 30], 0.38);
        polygon("#ffffff", [0, 0, 60, 0, 60, 7.5, 0, 7.5], 0.38);
        polygon("#ffffff", [0, 15, 60, 15, 60, 22.5, 0, 22.5], 0.38);
        break;
      case "ribbon":
        for (let i = 0; i < 12; i++) {
          dot("#fff9f2", 2.5 + 5*i, 2, 2.6);
          dot("#fff9f2", 2.5 + 5*i, 28, 2.6);
        }
        polygon("#d9406c", [15, 14, 7, 8, 4, 9, 4, 17, 7, 18, 12, 16, 8, 23, 13, 22, 15, 17, 17, 22, 22, 23, 18, 16, 23, 18, 26, 17, 26, 9, 23, 8]);
        dot("#ff97ae", 15, 14, 2.7);
        polygon("#fff9f2", [45, 14, 37, 8, 34, 9, 34, 17, 37, 18, 42, 16, 38, 23, 43, 22, 45, 17, 47, 22, 52, 23, 48, 16, 53, 18, 56, 17, 56, 9, 53, 8]);
        dot("#ff97ae", 45, 14, 2.7);
        break;
      case "solid": break;
    }
    node.setAttribute("stroke","url(#"+id+")");
    node.setAttribute("stroke-linecap","butt");
    node.setAttribute("stroke-linejoin","round");
    if (radius > 0) {
      const cap = add(defs,"marker",{id:id+"-cap", markerUnits:"userSpaceOnUse", orient:"auto",
        markerWidth:radius*2, markerHeight:width, refX:radius, refY:width/2});
      add(cap,"rect",{width:radius*2,height:width,rx:radius,fill:color,stroke:"none"});
      for (const side of ["start","end"]) node.setAttribute("marker-"+side,"url(#"+id+"-cap)");
    }
    const group = svg('g');
    group.append(defs, node);
    return group;
  }

  function renderObject(object) {
    const styles = { stroke: object.color, 'stroke-width': object.width, 'stroke-linecap': 'round', 'stroke-linejoin': 'round', fill: 'none' };
    if (object.source && object.target) {
      const source = objects.find(item => item.id === object.source);
      const target = objects.find(item => item.id === object.target);
      if (!source || !target) return svg('g');
      const a = box(source), b = box(target);
      const ax = a.x + a.w, ay = a.y + a.h / 2, bx = b.x, by = b.y + b.h / 2, middle = (ax + bx) / 2;
      return svg('path', { ...styles, d: ['M', ax, ay, 'H', middle, 'V', by, 'H', bx].join(' ') });
    }
    if (object.points) {
      const coordinates = object.points.length === 1
        ? [object.points[0], [object.points[0][0] + .01, object.points[0][1]]] : object.points;
      const path = svg('polyline', { ...styles, points: coordinates.map(point => point.join(',')).join(' ') });
      if (object.kind === 'sticker') {
        path.setAttribute('opacity', object.stickerVisible === false ? '0' : '1');
        return printedTape(path, object.color, object.width, object.roundness, object.pattern);
      }
      if (object.kind === 'highlighter') path.setAttribute('opacity', .32);
      if (object.kind === 'neon') path.style.filter = 'drop-shadow(0 0 3px ' + object.color + ')';
      return path;
    }
    const { x, y, w, h } = object;
    if (object.kind === 'image') return svg('image', { x, y, width: w, height: h, href: object.image });
    if (object.kind === 'text') {
      const group = svg('g');
      if (object.background) group.append(svg('rect', { x, y, width: w, height: h, rx: 4, fill: object.background }));
      const node = svg('text', { x, y, fill: object.color, 'font-size': object.fontSize || 17, 'font-family': 'system-ui, sans-serif' });
      object.text.split('\n').forEach((line, i) => {
        const span = svg('tspan', { x, y: y + (i + .95) * (object.fontSize || 17) * 1.18 });
        span.textContent = line || ' ';
        node.append(span);
      });
      group.append(node);
      return group;
    }
    if (object.kind === 'document' || object.kind === 'link') {
      const group = svg('g', { role: 'button', tabindex: 0, 'aria-label': object.title || '연결 열기' });
      group.append(svg('rect', { x, y, width: w, height: h, rx: 5, fill: object.color }));
      group.append(svg('path', { transform: 'translate(' + (x + 4) + ' ' + (y + 4) + ') scale(.75)', d: icons[object.kind],
        fill: 'none', stroke: 'white', 'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'stroke-width': 1.7 }));
      return group;
    }
    const paint = { ...styles, fill: object.fill ? object.color + '32' : 'none' };
    if (object.shape === 'ellipse') return svg('ellipse', { ...paint, cx: x + w / 2, cy: y + h / 2, rx: w / 2, ry: h / 2 });
    if (object.shape === 'triangle') return svg('polygon', { ...paint, points: [x + w / 2, y, x + w, y + h, x, y + h].join(' ') });
    if (object.shape === 'arrow') return svg('path', { ...paint,
      d: ['M', x, y + h / 2, 'H', x + w, 'm', -w / 3, -h / 3, 'l', w / 3, h / 3, 'l', -w / 3, h / 3].join(' ') });
    return svg('rect', { ...paint, x, y, width: w, height: h, rx: object.shape === 'rounded' ? 10 : 0 });
  }
  function render() {
    const nodes = [], outlines = [];
    for (const object of [...objects, ...transient]) {
      const node = renderObject(object);
      node.setAttribute('data-pdf-rendered', object.id);
      const documentMarker = object.kind === 'document';
      if (documentMarker) node.setAttribute('data-pdf-document-marker', '');
      if (documentMarker || ['select', 'connector'].includes(active) || (active === 'view' && object.kind === 'link')) {
        node.setAttribute('data-pdf-object', object.id);
        if (active !== 'view') node.setAttribute('pointer-events', 'bounding-box');
      }
      nodes.push(node);
      if (!documentMarker && (object.id === selected || object.id === connectorSource)) {
        const rect = box(object);
        outlines.push(svg('rect', { x: rect.x - 4, y: rect.y - 4, width: rect.w + 8, height: rect.h + 8,
          fill: 'none', stroke: 'var(--theme-accent, #2563eb)', 'stroke-dasharray': '4 3', 'pointer-events': 'none' }));
        if (active === 'select' && object.id === selected && !['connector', 'document', 'link'].includes(object.kind)) {
          for (const [x, y] of resizeCorners(rect)) {
            outlines.push(svg('rect', { x: x - 3, y: y - 3, width: 6, height: 6, fill: 'white',
              stroke: 'var(--theme-accent, #2563eb)', 'pointer-events': 'none' }));
          }
        }
      }
    }
    drawing.replaceChildren(...nodes, ...outlines);
  }
  function refresh() { layout(); render(); updateTools(); }

  function saveAnnotations() {
    if (saving) return saving;
    if (!needsSave) return Promise.resolve(true);
    saving = (async () => {
      while (needsSave) {
        needsSave = false;
        try {
          await bridge.postMessage({ token, annotations: JSON.stringify({ annotations: useNativeEditor ? legacyObjects : objects, layout: documentLayout }) });
          setStatus('');
        } catch (error) {
          needsSave = true;
          setStatus(typeof error === 'string' ? error : 'PDF 주석 저장 실패');
          return false;
        }
      }
      return true;
    })().finally(() => { saving = null; });
    return saving;
  }
  function change(value) {
    previous.push(objects);
    if (previous.length > 32) previous.shift();
    objects = value;
    next.length = 0;
    needsSave = true;
    refresh();
    void saveAnnotations();
  }
  function restore(source, destination) {
    if (gesture) cancelGesture();
    if (!source.length) return;
    destination.push(objects);
    objects = source.pop();
    selected = null;
    connectorSource = null;
    needsSave = true;
    refresh();
    void saveAnnotations();
  }
  function removeSelected() {
    if (!selected) return;
    const id = selected;
    selected = null;
    change(objects.filter(object => object.id !== id && object.source !== id && object.target !== id));
  }
  function newObject(kind, rect) {
    return { id: markupID(), kind, markupLayer: 'front', color, width: lineWidth, ...rect };
  }
  function point(event) {
    const rect = layer.getBoundingClientRect();
    return [Math.max(0, (event.clientX - rect.left) / zoom), Math.max(0, (event.clientY - rect.top) / zoom)];
  }
  function objectAt(x, y) {
    return [...objects].reverse().find(object => {
      const rect = box(object);
      const padding = active === 'eraser' ? eraserSize : object.kind === 'sticker' ? object.width / 2 + 2 : Math.max(5, object.width || 0);
      if (x < rect.x - padding || x > rect.x + rect.w + padding ||
          y < rect.y - padding || y > rect.y + rect.h + padding) return false;
      if (!object.points || object.points.length < 2) return true;
      return object.points.slice(1).some(([x2, y2], index) => {
        const [x1, y1] = object.points[index];
        const dx = x2 - x1, dy = y2 - y1;
        const t = Math.min(1, Math.max(0, ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy || 1)));
        return Math.hypot(x - x1 - t * dx, y - y1 - t * dy) <= padding;
      });
    });
  }

  function resizeCorners(rect) {
    return [[rect.x, rect.y], [rect.x + rect.w, rect.y], [rect.x, rect.y + rect.h], [rect.x + rect.w, rect.y + rect.h]];
  }
  function snapOffset(r, others, zoom) {
    const radius = 4 / zoom;
    let dx = Infinity, dy = Infinity;
    for (const b of others) {
      for (const f of [0, .5, 1]) {
        for (const k of [0, .5, 1]) {
          const x = b.x + k*b.w - (r.x + f*r.w);
          const y = b.y + k*b.h - (r.y + f*r.h);
          if (Math.abs(x) < Math.abs(dx)) dx = x;
          if (Math.abs(y) < Math.abs(dy)) dy = y;
        }
      }
    }
    if (Math.abs(dx) > radius) dx = 0;
    let above = Infinity, below = Infinity;
    for (const b of others) {
      if (b.x+b.w < r.x+dx || b.x > r.x+dx+r.w) continue;
      if (b.y+b.h <= r.y) above = Math.min(above, r.y-b.y-b.h);
      if (b.y >= r.y+r.h) below = Math.min(below, b.y-r.y-r.h);
    }
    const center = (below - above) / 2;
    if (Math.abs(center) < Math.abs(dy)) dy = center;
    return { dx, dy: Math.abs(dy) <= radius ? dy : 0 };
  }

  function drawGuides(layer, r, others, left, top, width, height, zoom) {
    const group = svg('g', { 'pointer-events': 'none', 'data-markup-guides': '', transform: 'translate(' + left + ' ' + top + ') scale(' + (1/zoom) + ')' });
    const cyan = '#44dfff', pink = '#ff4caa';
    const line = (x1,y1,x2,y2,stroke) => group.append(svg('line', {x1,y1,x2,y2,stroke,'stroke-width':stroke === 'white' ? 1 : .5}));
    const label = (x,y,value,fill='white') => {
      const text = svg('text', {x,y,fill,'font-size':10,'font-family':'system-ui','paint-order':'stroke',stroke:'#15171c','stroke-width':3});
      text.textContent = value;
      group.append(text);
    };
    const X = x => (x-left)*zoom, Y = y => (y-top)*zoom;
    const vertical = new Set(), horizontal = new Set();
    line(X(r.x),0,X(r.x),height,cyan);
    line(0,Y(r.y),width,Y(r.y),cyan);
    let above = Infinity, below = Infinity;
    for (const b of others) {
      for (const f of [0,.5,1]) {
        const y = r.y + f*r.h, x = r.x + f*r.w;
        if ([0,.5,1].some(k=>Math.abs(y-b.y-k*b.h)<.51)) horizontal.add(y);
        if ([0,.5,1].some(k=>Math.abs(x-b.x-k*b.w)<.51)) vertical.add(x);
      }
      if (b.x+b.w < r.x || b.x > r.x+r.w) continue;
      if (b.y+b.h <= r.y) above = Math.min(above,r.y-b.y-b.h);
      if (b.y >= r.y+r.h) below = Math.min(below,b.y-r.y-r.h);
    }
    for (const x of vertical) line(X(x),0,X(x),height,pink);
    for (const y of horizontal) line(0,Y(y),width,Y(y),pink);
    if (Math.abs(above-below)<.51) {
      const x = X(r.x+r.w/2);
      for (const [a,b] of [[Y(r.y-above),Y(r.y)],[Y(r.y+r.h),Y(r.y+r.h+below)]]) {
        line(x,a,x,b,pink); line(x-5,a,x+5,a,pink); line(x-5,b,x+5,b,pink);
        label(x+7,(a+b)/2+4,Math.round(above)+' px',pink);
      }
    }
    group.append(svg('rect',{width,height:20,fill:'#202228ee'}),svg('rect',{width:34,height,fill:'#202228ee'}));
    const unit = zoom>=1 ? 10 : zoom>=.5 ? 20 : 50;
    for (let n=Math.ceil(left/unit); X(n*unit)<width; n++) {
      const x=X(n*unit);
      line(x,n%5?16:12,x,20,'white');
      if (!(n%5)) label(x+2,11,n*unit);
    }
    for (let n=Math.ceil(top/unit); Y(n*unit)<height; n++) {
      const y=Y(n*unit);
      line(n%5?30:26,y,34,y,'white');
      if (!(n%5)) label(1,y+10,n*unit);
    }
    label(Math.max(36, Math.min(width-52,X(r.x))),13,Math.round(r.x)+' px',cyan);
    label(2,Math.max(32, Math.min(height-4,Y(r.y))),Math.round(r.y)+' px',cyan);
    layer.append(group);
  }

  function updateGesture(p) {
    const g = gesture;
    if (!g) return;
    if (g.kind === 'hand') return;
    if (g.kind === 'eraser') {
      const hit = objectAt(...p);
      if (hit) {
        g.erased.add(hit.id);
        const node = [...drawing.children].find(node => node.getAttribute('data-pdf-rendered') === hit.id);
        if (node) node.style.opacity = '.35';
      }
      return;
    }
    const [x, y] = p;
    const [startX, startY] = g.start;
    const targets = guides && (g.kind === 'move' || g.kind === 'shape')
      ? objects.filter(o => o !== g.original && o.kind !== 'connector').map(box) : [];
    let dx = x - startX, dy = y - startY;
    if (g.kind === 'move') {
      dx = Math.round(dx / moveStep) * moveStep;
      dy = Math.round(dy / moveStep) * moveStep;
      if (guides && (dx || dy)) {
        const rect = box(g.original);
        const offset = snapOffset({ ...rect, x: rect.x + dx, y: rect.y + dy }, targets, zoom);
        dx += offset.dx;
        dy += offset.dy;
      }
    }
    if (g.kind === 'resize') {
      const rect = box(g.original);
      const left = g.corner % 2 === 0, top = g.corner < 2;
      const x1 = left ? Math.min(x, rect.x + rect.w - 6) : rect.x;
      const y1 = top ? Math.min(y, rect.y + rect.h - 6) : rect.y;
      const x2 = left ? rect.x + rect.w : Math.max(x, rect.x + 6);
      const y2 = top ? rect.y + rect.h : Math.max(y, rect.y + 6);
      const w = x2 - x1, h = y2 - y1;
      g.draft = g.original.points
        ? { ...g.original, points: g.original.points.map(([px, py]) => [x1 + (px - rect.x) * w / rect.w, y1 + (py - rect.y) * h / rect.h]) }
        : { ...g.original, x: x1, y: y1, w, h };
      if (g.original.kind === 'text') g.draft.fontSize = Math.max(6, (g.original.fontSize || 17) * h / rect.h);
    } else if (g.kind === 'move') {
      const original = g.original;
      if (Math.abs(dx) + Math.abs(dy) < 1 && g.draft === original) return;
      g.draft = original.points
        ? { ...original, points: original.points.map(([px, py]) => [px + dx, py + dy]) }
        : { ...original, x: Math.max(0, original.x + dx), y: Math.max(0, original.y + dy) };
    } else if (g.kind === 'shape') {
      g.draft = { ...g.draft, x: Math.min(startX, x), y: Math.min(startY, y), w: Math.max(1, Math.abs(dx)), h: Math.max(1, Math.abs(dy)) };
    } else {
      const last = g.draft.points.at(-1);
      if (g.kind === 'neon' && neonMode === 'box') {
        g.draft.points = [g.start, [x,startY], p, [startX,y], g.start];
      } else if (g.kind === 'neon' && neonMode === 'arrow') {
        const a = Math.atan2(dy,dx), length = Math.min(18,Math.hypot(dx,dy)*.4);
        const wing = angle => [x-length*Math.cos(angle), y-length*Math.sin(angle)];
        g.draft.points = [g.start, p, wing(a-.65), p, wing(a+.65)];
      } else if (g.straight) g.draft.points = [g.start, p];
      else if (g.draft.points.length < 16000 && Math.hypot(x - last[0], y - last[1]) > .35) g.draft.points.push(p);
    }
    if (g.draft) preview.replaceChildren(renderObject(g.draft));
    if (guides && (g.kind === 'move' || g.kind === 'shape')) {
      const frame = visibleBodyFrame();
      drawGuides(preview, box(g.draft), targets,
        (body.scrollLeft + frame.left - frame.originX) / zoom, (body.scrollTop + frame.top - frame.originY) / zoom,
        frame.right - frame.left, frame.bottom - frame.top, zoom);
    }
  }

  listen(layer, 'pointerdown', event => {
    if (closed || closing || active === 'view' || active === 'image' || !event.isPrimary || event.button !== 0) return;
    if (event.target.closest('[data-pdf-document-marker]')) return;
    if (active === 'hand' && event.pointerType === 'touch') return;
    event.preventDefault();
    event.stopPropagation();
    const p = point(event);
    const [x, y] = p;
    const hit = objectAt(x, y);
    if (active === 'text') { openText(p); return; }
    if (active === 'document') { openDocumentPicker(p); return; }
    if (active === 'link') { openLinkEditor(p); return; }
    if (active === 'connector') { connect(hit); return; }
    if (active === 'select') {
      const original = objects.find(item => item.id === selected);
      const corner = original && !['connector', 'document', 'link'].includes(original.kind)
        ? resizeCorners(box(original)).findIndex(([px, py]) => Math.hypot(px - x, py - y) <= 9 / zoom) : -1;
      if (corner >= 0) {
        gesture = { kind: 'resize', original, corner, draft: original, start: p };
      } else {
        selected = hit?.id || null;
        render(); updateTools();
        if (!hit || hit.kind === 'connector') return;
        gesture = { kind: 'move', original: hit, draft: hit, start: p };
      }
    } else if (active === 'hand') {
      gesture = { kind: 'hand', start: [event.clientX, event.clientY], left: body.scrollLeft, top: body.scrollTop };
    } else if (active === 'eraser') {
      gesture = { kind: 'eraser', erased: new Set(), start: p };
    } else if (active === 'shape') {
      gesture = { kind: 'shape', draft: { ...newObject('shape', { x, y, w: 1, h: 1 }), shape, fill }, start: p };
    } else {
      const object = newObject(active);
      object.width = active === 'highlighter' ? Math.max(lineWidth, 14) : lineWidth;
      if (active === 'sticker') { object.stickerVisible = true; object.roundness = roundness; object.pattern = stickerPattern; }
      object.points = [p];
      gesture = { kind: active, draft: object, start: p };
    }
    if (hit?.kind === 'sticker' && ['sticker','move'].includes(gesture.kind)) gesture.tape = hit;
    gesture.straight = event.shiftKey;
    gesture.pointer = event.pointerId;
    layer.setPointerCapture(event.pointerId);
    updateGesture(p);
  });
  listen(layer, 'pointermove', event => {
    const g = gesture;
    if (!g || g.pointer !== event.pointerId) return;
    event.preventDefault();
    if (g.kind === 'hand') {
      body.scrollLeft = g.left - (event.clientX - g.start[0]);
      body.scrollTop = g.top - (event.clientY - g.start[1]);
      return;
    }
    const end = point(event);
    const distance = Math.hypot(end[0]-g.start[0],end[1]-g.start[1])*zoom;
    if (distance > 4) g.tape = null;
    if (g.draft?.points && !g.original && !g.straight && (g.kind !== 'neon' || neonMode === 'line')) {
      g.straight = event.shiftKey;
      if (event.pointerType !== 'mouse' && (!g.anchor || Math.hypot(event.clientX-g.anchor[0],event.clientY-g.anchor[1]) > 4)) {
        clearTimeout(g.hold);
        g.anchor = [event.clientX,event.clientY];
        if (distance >= 6) g.hold = setTimeout(() => {
          if (gesture !== g) return;
          g.straight = true;
          updateGesture(g.draft.points.at(-1));
        }, 500);
      }
    }
    const samples = event.getCoalescedEvents?.();
    if (samples?.length) for (const sample of samples) updateGesture(point(sample));
    else updateGesture(point(event));
  });
  listen(layer, 'pointerup', event => {
    const g = gesture;
    if (!g || g.pointer !== event.pointerId) return;
    const end = point(event);
    if (g.tape && Math.hypot(end[0]-g.start[0],end[1]-g.start[1])*zoom <= 4) {
      cancelGesture();
      change(objects.map(item => item === g.tape ? { ...item, stickerVisible: item.stickerVisible === false } : item));
      return;
    }
    if (event.shiftKey) g.straight = true;
    updateGesture(end);
    cancelGesture();
    if (g.kind === 'hand') return;
    if (g.kind === 'eraser') {
      if (g.erased.size) change(objects.filter(object =>
        !g.erased.has(object.id) && !g.erased.has(object.source) && !g.erased.has(object.target)));
      return;
    }
    if (g.kind === 'move' || g.kind === 'resize') {
      if (g.draft !== g.original) change(objects.map(object => object.id === g.original.id ? g.draft : object));
    } else if (g.kind === 'neon') {
      transient.push(g.draft);
      const timer = setTimeout(() => {
        const index = transient.indexOf(g.draft);
        if (index >= 0) transient.splice(index, 1);
        timers.delete(timer);
        render();
      }, 4000);
      timers.add(timer);
      render();
    } else change([...objects, g.draft]);
  });
  function cancelGesture() {
    const current = gesture;
    clearTimeout(current?.hold);
    gesture = null;
    if (current && layer.hasPointerCapture(current.pointer)) layer.releasePointerCapture(current.pointer);
    preview.replaceChildren();
  }
  function discardGesture() { if (gesture) { cancelGesture(); render(); } }
  listen(layer, 'pointercancel', discardGesture);
  listen(layer, 'lostpointercapture', discardGesture);

  function connect(hit) {
    if (!hit) { connectorSource = null; render(); return; }
    if (hit.kind === 'connector') return;
    const source = objects.find(object => object.id === connectorSource);
    if (!source || source === hit) {
      connectorSource = hit.id; render(); return;
    }
    const a = box(source), b = box(hit);
    connectorSource = null;
    change([...objects, { ...newObject('connector'), source: source.id, target: hit.id,
      points: [[a.x + a.w, a.y + a.h / 2], [b.x, b.y + b.h / 2]] }]);
  }

  function showDialog(title, attach, submit) {
    dialog?.close();
    const pop = element('dialog', { 'data-apple-pdf-dialog': '', 'aria-label': title });
    const form = element('form');
    const heading = element('strong');
    heading.textContent = title;
    form.append(heading);
    const input = attach(form);
    const footer = element('footer');
    const cancel = element('button', { type: 'button' });
    cancel.textContent = '취소';
    listen(cancel, 'click', () => pop.close());
    footer.append(cancel);
    if (submit) {
      const apply = element('button', { type: 'submit' });
      apply.textContent = '적용';
      footer.append(apply);
      listen(form, 'submit', event => {
        event.preventDefault();
        if (submit(input.value) !== false) pop.close();
      });
    } else listen(form, 'submit', event => event.preventDefault());
    form.append(footer);
    pop.append(form);
    panel.append(pop);
    dialog = pop;
    listen(pop, 'close', () => {
      pop.remove();
      if (dialog === pop) dialog = null;
      });
    pop.showModal();
    input?.focus();
    return pop;
  }
  function openText([x, y], existing) {
    showDialog('텍스트 주석', form => {
      const input = element('textarea', { rows: 3, maxlength: 4000, 'aria-label': '주석 내용', required: '' });
      input.value = existing?.text || '';
      form.append(input);
      return input;
    }, value => {
      if (!value.trim()) return false;
      const size = existing?.fontSize || textSize;
      const lines = value.split('\n');
      const rect = { x, y, w: Math.max(24, Math.max(...lines.map(line => line.length)) * size), h: lines.length * size * 1.18 };
      const object = { ...(existing || newObject('text')), ...rect, text: value, fontSize: size };
      change(existing ? objects.map(item => item.id === existing.id ? object : item) : [...objects, object]);
    });
  }
  function supportedDocument(href) {
    if (typeof href !== 'string' || !href) return null;
    let url;
    try { url = new URL(href, location.origin); } catch { return null; }
    if (url.origin !== location.origin || url.username || url.password ||
        (url.pathname !== '/projects' && !/^\/(custom|linked-document)\/[a-zA-Z0-9_-]{1,120}$/.test(url.pathname))) return null;
    return url.pathname + url.search + url.hash;
  }
  function openLinkEditor([x, y]) {
    showDialog('웹 링크 연결', form => {
      const input = element('input', { type: 'url', placeholder: 'https://', 'aria-label': '웹 주소', required: '' });
      form.append(input);
      return input;
    }, value => {
      const url = new URL(value);
      if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password) return false;
      change([...objects, { ...newObject('link', { x, y, w: 26, h: 26 }), href: url.href, title: url.host }]);
      setTool('view');
    });
  }
  function openDocumentPicker([x, y]) {
    showDialog('페이지 연결', form => {
      const input = element('input', { type: 'search', placeholder: '# 페이지·문서 검색', maxlength: 80, 'aria-label': '페이지·문서 검색' });
      const filters = element('div', { role: 'group', 'aria-label': '검색 범위' });
      const create = element('button', { type: 'button' });
      create.textContent = '새 문서 생성';
      create.disabled = true;
      const list = element('div', { 'data-popup-menu-list': '', 'aria-label': '연결할 페이지' });
      const message = element('span', { role: 'status' });
      const retry = element('button', { type: 'button', hidden: '' });
      retry.textContent = '다시 검색';
      form.append(input, filters, message, retry, list, create);
      let search = null;
      let timer = null;
      let scope = 'all';
      let creating = false;
      const title = () => input.value.replace(/^\s*#/, '').trim();
      const term = () => title().normalize('NFKC').toLocaleLowerCase().replace(/\s+/gu, ' ').slice(0, 80);
      function select(href, title) {
        change([...objects, { ...newObject('document', { x, y, w: 26, h: 26 }), href, title }]);
        dialog?.close();
        setTool('view');
      }
      for (const [key, label] of [['all', '전체'], ['page', '상세페이지'], ['document', '문서'], ['calendar', '달력']]) {
        const control = element('button', { type: 'button', 'aria-pressed': String(key === scope) });
        control.textContent = label;
        listen(control, 'click', () => {
          scope = key;
          for (const sibling of filters.children) sibling.setAttribute('aria-pressed', String(sibling === control));
          clearTimeout(timer);
          void lookup();
        });
        filters.append(control);
      }
      listen(create, 'click', async () => {
        const name = title();
        if (creating || !name || name.length > 40) return;
        creating = true;
        search?.abort();
        input.disabled = true;
        create.disabled = true;
        message.textContent = '문서를 만드는 중…';
        try {
          const href = supportedDocument(await bridge.postMessage({ token, createNote: name }));
          if (!href) throw Error();
          if (form.isConnected && !closed) select(href, name);
        } catch {
          message.textContent = '문서 생성 결과를 확인하지 못했습니다. 제목을 검색해 주세요.';
        } finally {
          creating = false;
          input.disabled = false;
          create.disabled = true;
        }
      });
      async function lookup() {
        if (creating || !form.isConnected) return;
        search?.abort();
        const request = new AbortController();
        search = request;
        message.textContent = '검색 중…';
        retry.hidden = true;
        list.replaceChildren();
        const deadline = setTimeout(() => {
          if (request.signal.aborted || !form.isConnected) return;
          message.textContent = '페이지 검색 응답이 지연되었습니다.';
          retry.hidden = false;
          request.abort();
        }, 10_000);
        try {
          const response = await fetch('/api/project-data', { method: 'POST', signal: request.signal, headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ kind: 'pageMention', scope, query: term() }) });
          if (!response.ok) throw Error();
          const { data } = await response.json();
          if (request.signal.aborted || !form.isConnected) return;
          list.replaceChildren();
          for (const row of data) {
            const href = supportedDocument(row.href);
            if (!href) continue;
            const entry = element('button', { type: 'button', 'data-popup-menu-row': '' });
            const icon = svg('svg', { width: 16, height: 16, viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', 'aria-hidden': 'true' });
            icon.append(svg('path', { d: row.id?.startsWith('calendar:') ? 'M4 5h16v16H4zM8 3v4m8-4v4M4 10h16' : icons.document }));
            const title = element('span');
            title.textContent = row.title;
            entry.append(icon, title);
            listen(entry, 'click', () => select(href, row.title));
            list.append(entry);
          }
          message.textContent = list.children.length ? '' : '검색된 문서가 없습니다.';
        } catch {
          if (!request.signal.aborted && form.isConnected) {
            message.textContent = '페이지를 검색하지 못했습니다.';
            retry.hidden = false;
          }
        } finally {
          clearTimeout(deadline);
        }
      }
      listen(retry, 'click', () => { void lookup(); });
      listen(input, 'input', () => {
        create.disabled = !title() || title().length > 40;
        search?.abort();
        clearTimeout(timer);
        timer = setTimeout(lookup, 160);
      });
      queueMicrotask(() => {
        const popup = form.closest('dialog');
        if (!popup?.open) return;
        listen(popup, 'close', () => { clearTimeout(timer); search?.abort(); });
        void lookup();
      });
      return input;
    });
  }
  function showDocument(object) {
    if (documentPopup) {
      void closeDocument().then(ok => { if (ok && !closed) showDocument(object); });
      return;
    }
    const href = supportedDocument(object.href);
    if (!href) return;
    const panel = element('section', { 'data-apple-pdf-document': '', 'aria-label': object.title || '연결 문서' });
    const header = element('header');
    const title = element('strong'); title.textContent = object.title || '연결 문서';
    const hide = element('button', { type: 'button', 'aria-label': '연결 문서 닫기' });
    hide.textContent = '닫기';
    listen(hide, 'click', () => { void closeDocument(); });
    const note = href.match(/^\/custom\/([a-zA-Z0-9_-]+)$/);
    const embedded = note ? '/pdf-free-note?note=' + encodeURIComponent(note[1]) + '&embed=1' : href;
    const iframe = element('iframe', { title: title.textContent, src: embedded });
    listen(iframe, 'load', () => {
      const document = iframe.contentDocument;
      if (!document || note) return;
      const style = element('style');
      style.textContent = '#portal-common-tabs, [data-resolution-workspace] > aside, .portal-titlebar, .mobile-navigation-overlay { display: none !important; } [data-resolution-workspace] { display: block !important; } #portal-main { max-width: none !important; padding: 16px !important; }';
      document.head.append(style);
    });
    header.append(title, hide);
    panel.append(header, iframe);
    body.parentElement.append(panel);
    documentPopup = panel;
  }
  async function closeDocument() {
    const popup = documentPopup;
    if (!popup) return true;
    try {
      const view = popup.querySelector('iframe')?.contentWindow;
      if (view) {
        const flush = view.nfFlushPdfFreeNote || view.__nfDisplayPrepare;
        if (flush) await flush.call(view);
      }
      popup.remove();
      if (documentPopup === popup) documentPopup = null;
      return true;
    } catch {
      setStatus('연결 문서를 저장하지 못했습니다.');
      return false;
    }
  }
  listen(drawing, 'click', event => {
    const id = event.target.closest('[data-pdf-object]')?.getAttribute('data-pdf-object');
    const object = objects.find(item => item.id === id);
    if (!object || (object.kind !== 'document' && active !== 'view')) return;
    event.preventDefault();
    event.stopPropagation();
    if (object.kind === 'document') showDocument(object);
    if (object.kind === 'link') {
      const url = new URL(object.href);
      if (['http:', 'https:'].includes(url.protocol)) window.open(url.href, '_blank', 'noopener,noreferrer');
    }
  });
  listen(drawing, 'keydown', event => {
    if (event.key === 'Enter' || event.key === ' ') {
      event.preventDefault();
      event.target.dispatchEvent(new MouseEvent('click', { bubbles: true }));
    }
  });
  listen(layer, 'dblclick', event => {
    if (active !== 'select') return;
    const object = objectAt(...point(event));
    if (object?.kind === 'text') openText([object.x, object.y], object);
  });
  listen(fileInput, 'change', async () => {
    const file = fileInput.files?.[0];
    fileInput.value = '';
    if (!file) return;
    const url = URL.createObjectURL(file);
    try {
      const image = new Image();
      image.src = url;
      await image.decode();
      if (closed) return;
      const ratio = Math.min(1, 1400 / Math.max(image.width, image.height));
      const canvas = element('canvas');
      canvas.width = Math.max(1, Math.round(image.width * ratio));
      canvas.height = Math.max(1, Math.round(image.height * ratio));
      canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height);
      const data = canvas.toDataURL('image/webp', .82);
      const viewWidth = body.clientWidth / zoom, viewHeight = body.clientHeight / zoom;
      const fit = Math.min(1, (viewWidth * .62) / canvas.width, (viewHeight * .55) / canvas.height);
      const w = canvas.width * fit, h = canvas.height * fit;
      change([...objects, { ...newObject('image', { x: body.scrollLeft / zoom + (viewWidth - w) / 2,
        y: body.scrollTop / zoom + (viewHeight - h) / 2, w, h }), image: data }]);
    } catch { setStatus('이미지를 열지 못했습니다.'); }
    finally { URL.revokeObjectURL(url); }
  });

  listen(document, 'click', event => {
    if (!event.target.closest?.('[data-apple-pdf-tools], [data-apple-pdf-popover]')) showPopover();
  }, { capture: true });
  listen(document, 'keydown', event => {
    if (event.defaultPrevented || event.isComposing || dialog?.open) return;
    if (useNativeEditor) return;
    if (event.key === 'Escape' && (!toolMenu.hidden || !options.hidden || !layerMenu.hidden)) {
      event.preventDefault();
      const toggle = !layerMenu.hidden ? more : toolMenu.hidden ? settings : menuToggle;
      showPopover();
      toggle.focus({ preventScroll: true });
      return;
    }
    if (event.target.closest?.('input, textarea, [contenteditable="true"]')) return;
    if (event.key === 'Escape') {
      event.preventDefault();
      if (active !== 'view') setTool('view');
      else void close(true);
    } else if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'z' && active !== 'view') {
      event.preventDefault();
      if (event.shiftKey) restore(next, previous); else restore(previous, next);
    } else if (selected && (event.key === 'Backspace' || event.key === 'Delete')) {
      event.preventDefault();
      removeSelected();
    }
  });
  listen(body, 'wheel', event => {
    if (!event.ctrlKey && !event.metaKey) return;
    event.preventDefault();
    changeZoom(zoom * Math.exp(-event.deltaY * .01), [event.clientX, event.clientY]);
  }, { passive: false });

  const touchDistance = (a, b) => Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY);
  listen(body, 'touchstart', event => {
    if (event.touches.length !== 2) return;
    discardGesture();
    const [a, b] = Array.from(event.touches);
    pinch = { distance: Math.max(1, touchDistance(a, b)), zoom };
    if (event.cancelable) event.preventDefault();
  }, { passive: false, capture: true });
  listen(body, 'touchmove', event => {
    if (!pinch || event.touches.length !== 2) return;
    const [a, b] = Array.from(event.touches);
    if (event.cancelable) event.preventDefault();
    changeZoom(pinch.zoom * touchDistance(a, b) / pinch.distance,
      [(a.clientX + b.clientX) / 2, (a.clientY + b.clientY) / 2]);
  }, { passive: false, capture: true });
  listen(body, 'touchend', () => { pinch = null; });
  listen(body, 'touchcancel', () => { pinch = null; });

  const resize = new ResizeObserver(scheduleLayout);
  resize.observe(body);
  resize.observe(toolbar);
  if (main && header) resize.observe(header);
  const changes = new MutationObserver(records => {
    if (!isAttached()) { void close(false); return; }
    if (records.some(record => !layer.contains(record.target) && !toolbar.contains(record.target) &&
      !options.contains(record.target) && !toolMenu.contains(record.target) && !layerMenu.contains(record.target) && !zoomLabel.contains(record.target))) scheduleLayout();
  });
  changes.observe(panel, { childList: true, subtree: true, characterData: true });
  const detach = new MutationObserver(() => { if (!isAttached()) void close(false); });
  detach.observe(document.body, { childList: true, subtree: true });

  async function close(confirmSource) {
    if (closed) return true;
    if (closing) return false;
    closing = true;
    closeButton.disabled = true;
    try {
      if (useNativeEditor && !await bridge.postMessage({ token, prepareNativeClose: true })) return false;
      if (confirmSource) {
        document.activeElement?.blur();
        await window.__nfDisplayPrepare?.();
      }
      if (!await closeDocument() || !await saveAnnotations()) return false;
      const left = body.scrollLeft / zoom, top = body.scrollTop / zoom;
      closed = true;
      cancelGesture();
      life.abort();
      resize.disconnect();
      changes.disconnect();
      detach.disconnect();
      cancelAnimationFrame(pendingLayout);
      for (const timer of timers) clearTimeout(timer);
      dialog?.remove();
      documentPopup?.remove();
      layer.remove();
      toolbar.remove();
      options.remove();
      toolMenu.remove();
      layerMenu.remove();
      zoomLabel.remove();
      for (const attr of ['data-apple-pdf-body', 'data-apple-pdf-fixed-width', 'data-apple-pdf-positioned']) body.removeAttribute(attr);
      for (const name of ['content', 'inset', 'header-gap', 'left', 'right', 'top', 'inverse', 'scale']) {
        body.style.removeProperty('--nf-apple-pdf-' + name);
      }
      panel.removeAttribute('data-apple-live-detail');
      panel.removeAttribute('data-apple-pdf-native-toolbar');
      for (const name of ['toolbar-height', 'popover-top', 'note-left', 'note-width', 'note-right', 'note-bottom']) {
        panel.style.removeProperty('--nf-apple-pdf-' + name);
      }
      style.remove();
      body.scrollLeft = left;
      body.scrollTop = top;
      delete window.__nfAppleLiveDetailPDF;
      window.dispatchEvent(new Event('nf:detail-markup-change'));
      await bridge.postMessage({ token, closed: true });
      if (confirmSource && sourceFocus?.isConnected) sourceFocus.focus({ preventScroll: true });
      return true;
    } catch {
      if (closed) return true;
      setStatus('원본 문서 또는 주석을 저장하지 못했습니다.');
      return false;
    } finally {
      closing = false;
      closeButton.disabled = false;
    }
  }
  window.__nfAppleLiveDetailPDF = { close, nativeCommand };
  refresh();
  body.scrollLeft = scrollAtEntry.left;
  body.scrollTop = scrollAtEntry.top;
  publishViewport();
  window.dispatchEvent(new Event('nf:detail-markup-change'));
  return true;
})
