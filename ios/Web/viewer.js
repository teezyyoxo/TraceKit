/* TraceKit canvas renderer, based on the Thermetery Boardview mobile viewer.
 *
 * See docs/ARCHITECTURE.md for the inherited bridge and the iOS extensions.
 * WKWebView loads the bundled assets offline.
 *
 * Renders board JSON onto a single canvas sized to devicePixelRatio.
 * Static geometry (segments, vias, pins and component outlines) is
 * pre-rendered into an offscreen raster at the settled view; during gestures
 * the raster is blitted with a delta transform and re-rasterized ~150 ms
 * after the gesture settles. Selection and upright labels draw live above.
 */
"use strict";
(function () {

  /* ------------------------------------------------------------------ *
   *  Palette (matches viewer.py)
   * ------------------------------------------------------------------ */
  var BG, BOARD_FILL, BOARD_EDGE, TOP_COLOR, BOTTOM_COLOR, GHOST_OUTLINE;
  var SELECTED_OUTLINE, PIN_COLOR, SELECTED_PIN_COLOR, SELECTED_PIN_RING;
  var HIGHLIGHT, TRACE_HIGHLIGHT, VIA_COLOR, LABEL_TOP, LABEL_BOTTOM, LABEL_SELECTED, CANVAS_HINT;
  var LAYER_COLORS, PIN_LABEL_BG, PIN_LABEL_FG;
  var BOARD_PAD, TEST_POINT_PAD, TEST_POINT_LABEL, REFDES_TEXT, REFDES_HALO;
  var MAP_FRAME_TOP, MAP_FRAME_BOTTOM, MAP_FRAME_HALO;
  var colorComponents = false;
  var componentTypes = {
    capacitor: { label: "Capacitor" }, resistor: { label: "Resistor" },
    inductor: { label: "Inductor" }, diode: { label: "Diode" },
    transistor: { label: "Transistor" }, ic: { label: "Integrated circuit" },
    connector: { label: "Connector" }, fuse: { label: "Fuse" }
  };
  var componentPrefixes = {
    C: "capacitor", PC: "capacitor", R: "resistor", PR: "resistor",
    L: "inductor", PL: "inductor", D: "diode", PD: "diode", LED: "diode",
    Q: "transistor", PQ: "transistor", U: "ic", PU: "ic", IC: "ic",
    J: "connector", CN: "connector", CON: "connector", F: "fuse", PF: "fuse"
  };

  function categoryForRef(ref) {
    var match = /^([A-Z]+)[0-9]/i.exec(ref);
    return match ? componentTypes[componentPrefixes[match[1].toUpperCase()]] || null : null;
  }

  function applyBoardPalette(name) {
    if (["classic", "workbench", "paper"].indexOf(name) < 0) return;
    var root = document.documentElement;
    root.dataset.boardPalette = name;
    var colors = getComputedStyle(root);
    function color(variable) { return colors.getPropertyValue(variable).trim(); }
    BG = color("--bg");
    BOARD_FILL = color("--board-fill");
    BOARD_EDGE = color("--board-edge");
    TOP_COLOR = color("--top");
    BOTTOM_COLOR = color("--bottom");
    GHOST_OUTLINE = color("--ghost");
    SELECTED_OUTLINE = color("--board-accent");
    PIN_COLOR = color("--pin");
    BOARD_PAD = color("--board-pad");
    TEST_POINT_PAD = color("--test-point-pad");
    TEST_POINT_LABEL = color("--test-point-label");
    PIN_LABEL_BG = color("--pin-label-bg");
    PIN_LABEL_FG = color("--pin-label-fg");
    REFDES_TEXT = color("--refdes-text");
    REFDES_HALO = color("--refdes-halo");
    MAP_FRAME_TOP = color("--map-frame-top");
    MAP_FRAME_BOTTOM = color("--map-frame-bottom");
    MAP_FRAME_HALO = color("--map-frame-halo");
    SELECTED_PIN_COLOR = color("--selection-pin");
    SELECTED_PIN_RING = color("--pin-ring");
    HIGHLIGHT = color("--board-highlight");
    TRACE_HIGHLIGHT = color("--trace-highlight");
    VIA_COLOR = color("--via");
    LABEL_TOP = color("--label-top");
    LABEL_BOTTOM = color("--label-bottom");
    LABEL_SELECTED = color("--label-selected");
    CANVAS_HINT = color("--canvas-hint");
    LAYER_COLORS = {
      "TOP": [TOP_COLOR, color("--top-dim")],
      "BOTTOM": [BOTTOM_COLOR, color("--bottom-dim")]
    };
    Object.keys(componentTypes).forEach(function (key) {
      componentTypes[key].color = color("--component-" + key);
    });
    rebuildLayerColors();
    raster.valid = false;
    needRaster = true;
    scheduleRender();
  }

  // Inner layers cycle through the same trace colors in each theme.
  var INNER_PALETTE = [
    ["#5bff8f", "#1c5025"],   // green
    ["#bf5bff", "#350c4d"],   // purple
    ["#5bffe1", "#0c4d44"],   // cyan
    ["#ffaa5b", "#4d2d10"],   // orange
    ["#ff5bbf", "#4d0c35"],   // pink
    ["#bfff5b", "#3a4d0c"]    // lime
  ];

  var DIM_ALPHA   = 0.35;   // everything-else alpha while a net is highlighted
  var GHOST_ALPHA = 0.22;   // other-layer component ghosting
  var LABEL_MIN_PX = 18;    // desktop viewer's 18 px refdes rule
  var TAP_RADIUS_CSS = 24;  // pin hit radius (CSS px)
  var PIN_RESOLVE_PX = 12;  // pin pitch on screen must exceed this to pick pins
  var SETTLE_MS = 150;      // re-rasterize this long after the gesture settles
  var DASH = [6, 5];        // synthetic ratsnest dash pattern

  /* ------------------------------------------------------------------ *
   *  DOM
   * ------------------------------------------------------------------ */
  var canvas   = document.getElementById("bv-canvas");
  var ctx      = canvas.getContext("2d");
  var elStatus = document.getElementById("bv-status");
  var elToast  = document.getElementById("bv-toast");
  var elPanel  = document.getElementById("bv-panel");
  var elPanelRef  = document.getElementById("bv-panel-ref");
  var elPanelMeta = document.getElementById("bv-panel-meta");
  var elPanelPins = document.getElementById("bv-panel-pins");
  var elChip      = document.getElementById("bv-netchip");
  var elChipName  = document.getElementById("bv-netchip-name");
  var elSearch    = document.getElementById("bv-search");
  var elSearchClear = document.getElementById("bv-search-clear");
  var elSearchHighlights = document.getElementById("bv-search-highlights");
  var elSuggest   = document.getElementById("bv-suggest");
  var btnOpen   = document.getElementById("bv-btn-open");
  var btnOpenDir = document.getElementById("bv-btn-opendir");
  var btnLayer  = document.getElementById("bv-btn-layer");
  var btnFlip = document.getElementById("bv-flip");
  var flipSide = document.getElementById("bv-flip-side");
  var btnTraces = document.getElementById("bv-btn-traces");
  var btnFit    = document.getElementById("bv-btn-fit");
  var btnKeys   = document.getElementById("bv-btn-keys");
  var btnRotL   = document.getElementById("bv-btn-rotl");
  var btnRotR   = document.getElementById("bv-btn-rotr");
  var btnMirror = document.getElementById("bv-btn-mirror");
  var btnMeasure = document.getElementById("bv-btn-measure");
  var elToolbar = document.getElementById("bv-toolbar");
  var elPanelNet = document.getElementById("bv-panel-net");
  var elPanelInfo = document.getElementById("bv-panel-info");
  var elPanelDesc = document.getElementById("bv-panel-desc");
  var elPanelHead = document.getElementById("bv-panel-head");
  var btnPanelMin = document.getElementById("bv-panel-min");
  var elReopen    = document.getElementById("bv-reopen");
  var elReopenName = document.getElementById("bv-reopen-name");
  var elTabPins = document.getElementById("bv-tab-pins");
  var elTabNet  = document.getElementById("bv-tab-net");
  var elTabInfo = document.getElementById("bv-tab-info");
  var elErrlog  = document.getElementById("bv-errlog");
  var elDev     = document.getElementById("bv-dev");
  var elDevFile = document.getElementById("bv-dev-file");
  var elDropHint = document.getElementById("bv-drophint");

  var hasAndroid = (typeof window.Android !== "undefined" && window.Android !== null);
  var workspace = window.TraceKit;
  var nativeToolbar = !!(workspace && workspace.nativeToolbar);

  function alog(msg) {
    try {
      if (hasAndroid && window.Android.log) window.Android.log(String(msg));
    } catch (e) { /* ignore */ }
  }

  /* ------------------------------------------------------------------ *
   *  State
   * ------------------------------------------------------------------ */
  var board = null;        // normalized board (see ingestBoard)
  var traces = null;       // {x1,y1,x2,y2,layer,net,width (typed), n, viaX,viaY,viaNet, synthetic}
  var singleBoard = null, singleTraces = null;
  var dualLayout = null, dualBoard = null, dualTraces = null;
  var showBothSides = false, dualSidesRotated = false, lastBoardSide = 0;
  var tracesLoaded = false;
  var tracesPending = false;
  var showTraces = false;

  var layerIdx = -1;       // -1 = ALL, else index into board.layers
  var userMirror = false;  // user "Mirror" toggle; XORed with the BOTTOM auto-mirror
  var hlNet = -1;          // highlighted net index, -1 = none
  var sel = null;          // {ci, pin}  pin = -1 when whole component

  // Measure mode (desktop: M key / Measure button). Taps place points
  // instead of selecting; a third tap starts a new pair. Points are world
  // coords, snapped to a pin centre when one is under the finger:
  // {x, y, label}  label = "U1.3" for a snapped pin, else null.
  var measureMode = false;
  var measPts = [];

  // Text the host pushed through bv.onStatus ("Parsing …", "Building
  // topology…"); while non-empty it replaces the composed status line.
  var hostStatus = "";

  // view.k is always positive; the horizontal mirror is a signed x scale
  // (see kxNow) so every world->screen site stays a plain affine map.
  var view = { k: 1, tx: 0, ty: 0, rot: 0 };   // rot = view rotation (radians)
  var cssW = 0, cssH = 0, dpr = Math.max(1, window.devicePixelRatio || 1);

  var dirty = false, rafPending = false;
  var needRaster = false;
  var gestureActive = false;
  var settleTimer = 0, wheelTimer = 0;

  // offscreen static raster
  var raster = {
    canvas: document.createElement("canvas"),
    ctx: null,
    valid: false,
    board: null,
    k: 1, tx: 0, ty: 0,    // view at capture time
    mirrored: false,       // effective mirror at capture time (sign of kx)
    ox: 0, oy: 0,          // capture-screen CSS coords of the raster's top-left
    dpr: 1,
    cssWdt: 0, cssHgt: 0
  };
  raster.ctx = raster.canvas.getContext("2d");

  /* ------------------------------------------------------------------ *
   *  View transform   (world y-up -> screen y-down)
   *    sx = wx * kx + tx       sy = -wy * k + ty
   *  kx = -k when the effective view is mirrored, else +k. The desktop
   *  viewer (CanvasCommon._apply_view_transform) shows BOTTOM mirrored
   *  about the board's x extent "as if the board were flipped over", XOR a
   *  user Mirror toggle; the mirror happens in world space BEFORE the view
   *  rotation, which here is still applied at composite time.
   * ------------------------------------------------------------------ */
  function isMirrored() { return (layerIdx === 1) !== userMirror; }
  function kxNow() { return isMirrored() ? -view.k : view.k; }
  function worldX(sx) { return (sx - view.tx) / kxNow(); }
  function worldY(sy) { return (view.ty - sy) / view.k; }

  // Change the orientation (mirror / layer) while keeping the world point
  // under the viewport centre fixed: reflect tx about the centre in base
  // space. The centre is the rotation pivot, so no rotation maths needed.
  function reorient(mutate) {
    var center = boardCenter();
    var point = screenToBase(center.x, center.y);
    var wx = board ? worldX(point.x) : 0;
    mutate();
    if (board) view.tx = point.x - wx * kxNow();
    // A finger may be holding/dragging the canvas while another taps the
    // button: re-anchor the live gesture so its next move continues from
    // the reflected tx instead of the pre-mirror one (which would fling the
    // board off-screen). A pinch keeps its centroid world point instead.
    if (gesture && gesture.type === "pan") {
      var p = pointers.get(gesture.id);
      gesture.tx0 = view.tx; gesture.ty0 = view.ty;
      if (p) { gesture.sx = p.x; gesture.sy = p.y; }
    } else if (gesture && gesture.type === "pinch" && pointers.size >= 2) {
      var pts = [];
      pointers.forEach(function (q) { pts.push(q); });
      var bc = screenToBase((pts[0].x + pts[1].x) / 2, (pts[0].y + pts[1].y) / 2);
      gesture.wfx = worldX(bc.x); gesture.wfy = worldY(bc.y);
    }
    needRaster = true;
    updateButtons();
    scheduleRender();
  }

  // --- rotation helpers ---------------------------------------------------
  // The world->base-screen transform above is rotation-free; a final
  // rotation about the viewport centre is layered on at composite time.
  // Anything mapping a screen point into world space must first undo it.
  function rotVec(x, y, ang) {
    var c = Math.cos(ang), s = Math.sin(ang);
    return { x: x * c - y * s, y: x * s + y * c };
  }
  function rotAboutCenter(sx, sy, ang) {
    if (!ang) return { x: sx, y: sy };
    var cx = cssW / 2, cy = cssH / 2;
    var p = rotVec(sx - cx, sy - cy, ang);
    return { x: p.x + cx, y: p.y + cy };
  }
  // Screen coords -> base (un-rotated) screen coords feeding worldX/worldY.
  function screenToBase(sx, sy) { return rotAboutCenter(sx, sy, -view.rot); }

  function clampK(k) {
    if (!board) return k;
    return Math.min(board.maxK, Math.max(board.minK, k));
  }

  function applyZoomAt(fx, fy, factor) {
    if (!board) return;
    var b = screenToBase(fx, fy);
    var wx = worldX(b.x), wy = worldY(b.y);
    var k2 = clampK(view.k * factor);
    view.k = k2;
    view.tx = b.x - wx * kxNow();
    view.ty = b.y + wy * k2;
    scheduleRender();
  }

  function fitInsets() {
    if (boardViewport) {
      return { t: boardViewport.top + 10, r: cssW - boardViewport.right + 12,
               b: cssH - boardViewport.bottom + 34, l: boardViewport.left + 12 };
    }
    var top = (elToolbar ? elToolbar.offsetHeight : 56) + 10;
    return { t: top, r: 12, b: 34, l: 12 };
  }

  function fittedScale(width, height) {
    var bb = board.bbox;
    var bw = Math.max(bb[2] - bb[0], 1e-9);
    var bh = Math.max(bb[3] - bb[1], 1e-9);
    // A rotated board must fit by its on-screen extents.
    var ac = Math.abs(Math.cos(view.rot)), as = Math.abs(Math.sin(view.rot));
    return Math.min(width / (bw * ac + bh * as), height / (bw * as + bh * ac));
  }

  function fitView() {
    if (!board) return;
    var bb = board.bbox;
    var ins = fitInsets();
    var aw = Math.max(40, cssW - ins.l - ins.r);
    var ah = Math.max(40, cssH - ins.t - ins.b);
    view.k = clampK(fittedScale(aw, ah));
    var cx = (bb[0] + bb[2]) / 2, cy = (bb[1] + bb[3]) / 2;
    placeWorldAt(cx, cy, ins.l + aw / 2, ins.t + ah / 2);
    needRaster = true;
    scheduleRender();
  }

  // Put world point (wx, wy) under FINAL screen point (sx, sy). The view
  // rotation is applied about the viewport centre at composite time, so the
  // base-space target is the inverse-rotated screen point.
  function placeWorldAt(wx, wy, sx, sy) {
    var b = screenToBase(sx, sy);
    view.tx = b.x - wx * kxNow();
    view.ty = b.y + wy * view.k;
  }

  function centerOn(wx, wy, k) {
    if (k) view.k = clampK(k);
    var center = boardCenter();
    placeWorldAt(wx, wy, center.x, center.y);
    needRaster = true;
    scheduleRender();
  }

  /* ------------------------------------------------------------------ *
   *  Layer colors
   * ------------------------------------------------------------------ */
  var layerBright = [], layerDim = [];

  function rebuildLayerColors() {
    layerBright.length = 0;
    layerDim.length = 0;
    if (!board) return;
    var inner = 0;
    for (var i = 0; i < board.layers.length; i++) {
      var name = String(board.layers[i]).toUpperCase();
      var pair = LAYER_COLORS[name];
      if (!pair) { pair = INNER_PALETTE[inner % INNER_PALETTE.length]; inner++; }
      layerBright.push(pair[0]);
      layerDim.push(pair[1]);
    }
  }

  /* ------------------------------------------------------------------ *
   *  Board ingestion
   * ------------------------------------------------------------------ */
  function parseMaybe(json) {
    if (typeof json === "string") {
      try { return JSON.parse(json); }
      catch (e) { showToast("Bad JSON: " + e.message); return null; }
    }
    return json;
  }

  function failureText(obj) {
    if (obj.error === "key_required") {
      return "Key required (" + (obj.reason || "missing") + ") for ." +
             (obj.format || "?") + " file";
    }
    if (obj.error === "parse_error") {
      return "Parse error: " + (obj.reason || "unknown");
    }
    return "Error: " + (obj.error || "unknown") + " — " + (obj.reason || "");
  }

  function ingestBoard(obj) {
    var meta = obj.meta || {};
    var comps = obj.components || [];
    var layers = (obj.layers && obj.layers.length) ? obj.layers.slice() : ["TOP", "BOTTOM"];
    var nets = obj.nets || [];

    // bbox: meta.bbox, else from component bboxes/pins
    var bb = meta.bbox;
    if (!bb || bb.length !== 4 || !isFinite(bb[0])) {
      bb = [Infinity, Infinity, -Infinity, -Infinity];
      for (var i = 0; i < comps.length; i++) {
        var c = comps[i];
        if (c.bbox && isFinite(c.bbox[0])) {
          if (c.bbox[0] < bb[0]) bb[0] = c.bbox[0];
          if (c.bbox[1] < bb[1]) bb[1] = c.bbox[1];
          if (c.bbox[2] > bb[2]) bb[2] = c.bbox[2];
          if (c.bbox[3] > bb[3]) bb[3] = c.bbox[3];
        }
        var pins = c.pins || [];
        for (var j = 0; j < pins.length; j++) {
          var p = pins[j];
          if (p.x < bb[0]) bb[0] = p.x;
          if (p.y < bb[1]) bb[1] = p.y;
          if (p.x > bb[2]) bb[2] = p.x;
          if (p.y > bb[3]) bb[3] = p.y;
        }
      }
      if (!isFinite(bb[0])) bb = [0, 0, 1, 1];
    }

    // flat pin arrays for fast raster + hit-test passes
    var nPins = 0;
    for (i = 0; i < comps.length; i++) nPins += (comps[i].pins || []).length;
    var pinX = new Float64Array(nPins), pinY = new Float64Array(nPins);
    var pinNet = new Int32Array(nPins), pinComp = new Int32Array(nPins);
    var pinsByNet = new Array(nets.length);
    var k = 0, nTop = 0, nBottom = 0;
    for (i = 0; i < comps.length; i++) {
      var cc = comps[i];
      cc.category = workspace ? categoryForRef(cc.ref) : null;
      cc.testPoint = workspace && /^TP[A-Z]*[0-9]/i.test(cc.ref);
      if (cc.layer === 0) nTop++;
      else if (cc.layer === 1) nBottom++;
      var pp = cc.pins || [];
      cc.pinStart = k;
      cc.pinCount = pp.length;
      // ensure a bbox exists for every component
      if (!cc.bbox || cc.bbox.length !== 4 || !isFinite(cc.bbox[0])) {
        var cbb = [Infinity, Infinity, -Infinity, -Infinity];
        for (j = 0; j < pp.length; j++) {
          if (pp[j].x < cbb[0]) cbb[0] = pp[j].x;
          if (pp[j].y < cbb[1]) cbb[1] = pp[j].y;
          if (pp[j].x > cbb[2]) cbb[2] = pp[j].x;
          if (pp[j].y > cbb[3]) cbb[3] = pp[j].y;
        }
        if (!isFinite(cbb[0])) cbb = [cc.x || 0, cc.y || 0, (cc.x || 0), (cc.y || 0)];
        cc.bbox = cbb;
      }
      for (j = 0; j < pp.length; j++) {
        pinX[k] = pp[j].x;
        pinY[k] = pp[j].y;
        pinNet[k] = (typeof pp[j].net === "number") ? pp[j].net : -1;
        var netIdx = pinNet[k];
        pinComp[k] = i;
        if (netIdx >= 0 && netIdx < pinsByNet.length) {
          (pinsByNet[netIdx] || (pinsByNet[netIdx] = [])).push(k);
        }
        k++;
      }
    }

    // Exact x-sorted pin index. Tap hit-testing binary-searches the x range,
    // then performs the original Euclidean-distance test on that subset.
    var pinOrderX = sortPinCoordinates(pinX, pinY);

    var b = {
      meta: meta,
      title: meta.title || "board",
      layers: layers,
      nets: nets,
      comps: comps,
      bbox: bb,
      outline: (obj.outline || []).filter(function (path) { return path.length >= 2; }),
      nPins: nPins, nTop: nTop, nBottom: nBottom,
      upm: (meta.units_per_mm > 0) ? meta.units_per_mm : 0,
      pinX: pinX, pinY: pinY, pinNet: pinNet, pinComp: pinComp,
      pinsByNet: pinsByNet, pinOrderX: pinOrderX,
      maxPinLabelPitch: 0,
      diag: Math.hypot(bb[2] - bb[0], bb[3] - bb[1]) || 1,
      synthetic: !!obj.synthetic
    };

    // per-component pin pitch (min pairwise distance over a small sample)
    var pitches = [];
    for (i = 0; i < comps.length; i++) {
      var pc = compPitchCompute(b, comps[i]);
      comps[i].pitch = pc;
      if (pc > 0) pitches.push(pc);
    }
    pitches.sort(function (a, bx) { return a - bx; });
    b.pitch = pitches.length ? pitches[pitches.length >> 1] : b.diag / 200;
    for (i = 0; i < comps.length; i++) {
      var part = comps[i];
      if (!(part.pitch > 0)) part.pitch = b.pitch;
      if (!part.testPoint && part.pinCount) {
        var box = part.bbox;
        var area = (box[2] - box[0]) * (box[3] - box[1]);
        // A pitch sampled from a large array can skip adjacent pads.
        part.pinLabelPitch = part.pinCount >= 16 && area > 0
          ? Math.min(part.pitch, Math.sqrt(area / part.pinCount)) : part.pitch;
        b.maxPinLabelPitch = Math.max(b.maxPinLabelPitch, part.pinLabelPitch);
      }
    }

    // zoom clamps relative to the fitted scale
    var ins = fitInsets();
    var fk = Math.min(
      Math.max(40, cssW - ins.l - ins.r) / Math.max(bb[2] - bb[0], 1e-9),
      Math.max(40, cssH - ins.t - ins.b) / Math.max(bb[3] - bb[1], 1e-9));
    if (!isFinite(fk) || fk <= 0) fk = 1;
    b.minK = fk * 0.05;
    b.maxK = fk * 5000;
    return b;
  }

  function sortPinCoordinates(x, y) {
    var order = [];
    for (var i = 0; i < x.length; i++) {
      if (isFinite(x[i]) && isFinite(y[i])) order.push(i);
    }
    order.sort(function (a, b) { return (x[a] - x[b]) || (a - b); });
    return new Int32Array(order);
  }

  function compPitchCompute(b, c) {
    var n = c.pinCount;
    if (n < 2) return 0;
    var stride = Math.max(1, Math.floor(n / 24));
    var xs = [], ys = [];
    for (var i = 0; i < n && xs.length < 24; i += stride) {
      xs.push(b.pinX[c.pinStart + i]);
      ys.push(b.pinY[c.pinStart + i]);
    }
    var best = Infinity;
    for (i = 0; i < xs.length; i++) {
      for (var j = i + 1; j < xs.length; j++) {
        var dx = xs[i] - xs[j], dy = ys[i] - ys[j];
        var d2 = dx * dx + dy * dy;
        if (d2 > 1e-18 && d2 < best) best = d2;
      }
    }
    return isFinite(best) ? Math.sqrt(best) : 0;
  }

  /* ------------------------------------------------------------------ *
   *  Traces ingestion
   * ------------------------------------------------------------------ */
  function ingestTraces(obj) {
    var s = obj.segments || {};
    var n = (s.x1 || []).length;
    var t = {
      n: n,
      x1: new Float64Array(s.x1 || []),
      y1: new Float64Array(s.y1 || []),
      x2: new Float64Array(s.x2 || []),
      y2: new Float64Array(s.y2 || []),
      layer: new Int32Array(s.layer || []),
      net: new Int32Array(s.net || []),
      width: new Float64Array(s.width || []),
      dashed: new Uint8Array(s.dashed || []),
      synthetic: !!obj.synthetic
    };
    var v = obj.vias || {};
    t.viaX = new Float64Array(v.x || []);
    t.viaY = new Float64Array(v.y || []);
    t.viaNet = new Int32Array(v.net || []);
    t.nVias = t.viaX.length;
    var netCount = board ? board.nets.length : 0;
    t.segmentsByNet = new Array(netCount);
    t.viasByNet = new Array(netCount);
    for (var i = 0; i < t.n; i++) {
      var sn = t.net[i];
      if (sn >= 0 && sn < netCount) {
        (t.segmentsByNet[sn] || (t.segmentsByNet[sn] = [])).push(i);
      }
    }
    for (i = 0; i < t.nVias; i++) {
      var vn = t.viaNet[i];
      if (vn >= 0 && vn < netCount) {
        (t.viasByNet[vn] || (t.viasByNet[vn] = [])).push(i);
      }
    }
    return t;
  }

  // Build a second presentation of the same board with the Bottom side
  // reflected and offset. Pin, component and net indices stay identical.
  function buildDualBoard(source) {
    var bb = source.bbox;
    var gap = source.diag * 0.075;
    var sideways = source.meta.format === "brd" && bb[3] - bb[1] > bb[2] - bb[0];
    var dx = sideways ? bb[2] - bb[0] + gap : 0;
    var dy = sideways ? 0 : bb[1] - bb[3] - gap;
    var bottom = [bb[0] + dx, bb[1] + dy, bb[2] + dx, bb[3] + dy];
    function sideTransform(bounds, reflected) {
      var sx = reflected !== dualSidesRotated ? -1 : 1;
      var sy = dualSidesRotated ? -1 : 1;
      var tx = bounds[0] - (sx > 0 ? bb[0] : -bb[2]);
      var ty = bounds[1] - (sy > 0 ? bb[1] : -bb[3]);
      return {
        bounds: bounds,
        x: function (x) { return sx * x + tx; },
        y: function (y) { return sy * y + ty; },
        boardPoint: function (point) {
          return { x: sx * (point.x - tx), y: sy * (point.y - ty) };
        }
      };
    }
    dualLayout = [sideTransform(bb, false), sideTransform(bottom, true)];
    function projectPath(path, side) {
      return path.map(function (p) { return [side.x(p[0]), side.y(p[1])]; });
    }
    var paths = source.outline;
    if (!paths.length) {
      paths = [[[bb[0], bb[1]], [bb[2], bb[1]], [bb[2], bb[3]], [bb[0], bb[3]], [bb[0], bb[1]]]];
    }
    var pinX = source.pinX.slice(), pinY = source.pinY.slice();
    var comps = source.comps.map(function (c) {
      if (c.layer !== 1 && !dualSidesRotated) return c;
      var side = dualLayout[c.layer === 1 ? 1 : 0];
      var box = c.bbox;
      var x1 = side.x(box[0]), x2 = side.x(box[2]);
      var y1 = side.y(box[1]), y2 = side.y(box[3]);
      return Object.assign({}, c, {
        x: side.x(c.x), y: side.y(c.y),
        bbox: [Math.min(x1, x2), Math.min(y1, y2), Math.max(x1, x2), Math.max(y1, y2)],
        outline: c.outline && projectPath(c.outline, side),
        pins: c.pins.map(function (p, index) {
          var x = side.x(p.x), y = side.y(p.y);
          pinX[c.pinStart + index] = x;
          pinY[c.pinStart + index] = y;
          return Object.assign({}, p, { x: x, y: y });
        })
      });
    });
    return Object.assign({}, source, {
      bbox: [bb[0], bb[1] + dy, bb[2] + dx, bb[3]],
      outline: dualLayout.flatMap(function (side) {
        return paths.map(function (path) { return projectPath(path, side); });
      }),
      comps: comps, pinX: pinX, pinY: pinY, pinOrderX: sortPinCoordinates(pinX, pinY),
      minK: source.minK / 2
    });
  }

  function buildDualTraces(source) {
    var payload = { synthetic: source.synthetic,
      segments: { x1: [], y1: [], x2: [], y2: [], layer: [], net: [], width: [] },
      vias: { x: [], y: [], net: [] }
    };
    var dest = payload.segments;
    for (var i = 0; i < source.n; i++) {
      var layer = source.layer[i];
      if (layer > 1) continue;
      var crosses = source.dashed[i] && source.dashed[i + 1] &&
        source.layer[i + 1] === 1 - layer && source.net[i] === source.net[i + 1] &&
        source.x1[i] === source.x1[i + 1] && source.y1[i] === source.y1[i + 1] &&
        source.x2[i] === source.x2[i + 1] && source.y2[i] === source.y2[i + 1];
      var start = dualLayout[layer === 1 ? 1 : 0];
      var end = crosses ? dualLayout[1 - layer] : start;
      dest.x1.push(start.x(source.x1[i]));
      dest.y1.push(start.y(source.y1[i]));
      dest.x2.push(end.x(source.x2[i]));
      dest.y2.push(end.y(source.y2[i]));
      dest.layer.push(layer);
      dest.net.push(source.net[i]);
      dest.width.push(source.width[i]);
      if (crosses) i++;
    }
    for (i = 0; i < source.nVias; i++) {
      payload.vias.x.push(dualLayout[0].x(source.viaX[i]), dualLayout[1].x(source.viaX[i]));
      payload.vias.y.push(dualLayout[0].y(source.viaY[i]), dualLayout[1].y(source.viaY[i]));
      payload.vias.net.push(source.viaNet[i], source.viaNet[i]);
    }
    return ingestTraces(payload);
  }

  function onVisibleSide(layer) {
    return showBothSides ? layer === 0 || layer === 1 : layer === layerIdx;
  }

  function setBothSides(enabled) {
    if (!board || enabled === showBothSides) return;
    if (enabled) {
      lastBoardSide = layerIdx;
      dualBoard = dualBoard || buildDualBoard(singleBoard);
      board = dualBoard;
      layerIdx = -1;
      if (!dualTraces && singleTraces) dualTraces = buildDualTraces(singleTraces);
      traces = dualTraces;
    } else {
      board = singleBoard;
      traces = singleTraces;
      layerIdx = sel ? board.comps[sel.ci].layer : lastBoardSide;
    }
    showBothSides = enabled;
    measPts = [];
    updateButtons();
    updateFlyout();
    fitView();
  }

  function rotateBothSides() {
    var points = measPts.map(measureBoardPoint);
    dualSidesRotated = !dualSidesRotated;
    board = dualBoard = buildDualBoard(singleBoard);
    traces = dualTraces = singleTraces ? buildDualTraces(singleTraces) : null;
    measPts.forEach(function (point, i) {
      var side = dualLayout[point.bottom ? 1 : 0];
      point.x = side.x(points[i].x);
      point.y = side.y(points[i].y);
    });
    needRaster = true;
    updateButtons();
    scheduleRender();
  }

  /* ------------------------------------------------------------------ *
   *  window.bv — the contract API (§3)
   * ------------------------------------------------------------------ */
  window.bv = {
    setAppearance: setAppearance,
    setWorkspaceBoard: setWorkspaceBoard,
    performToolbarAction: performToolbarAction,
    restoreBoardViewport: restoreBoardViewport,
    showBoardNote: showBoardNote,
    showDiagnosticPoint: showDiagnosticPoint,
    searchDiagnosticNet: searchDiagnosticNet,
    showAbout: openAbout,
    setBoardMarkupEditing: setBoardMarkupEditing,
    navigateMarkup: navigateMarkup,
    startTour: startTour,
    onBoard: function (json) {
      var obj = parseMaybe(json);
      if (!obj) return;
      if (obj.ok === false) { showToast(failureText(obj)); return; }
      try {
        board = ingestBoard(obj);
      } catch (e) {
        showToast("Board load failed: " + e.message);
        alog("ingestBoard: " + (e.stack || e));
        return;
      }
      singleBoard = board;
      pinLabelWidths.clear();
      overviewBoard = overviewProjection = null;
      dualBoard = dualLayout = dualTraces = null;
      traces = singleTraces = null;
      showBothSides = false;
      dualSidesRotated = false;
      tracesLoaded = false;
      tracesPending = false;
      showTraces = false;
      hlNet = -1;
      netOutlineParts = [];
      netSideFilter = -1;
      netRowLimit = MAX_NET_ROWS;
      sel = null;
      layerIdx = workspace ? 0 : -1;
      userMirror = false;
      measPts = [];            // world coords of the old board; mode stays
      hostStatus = "";
      endTour();
      var bounds = board.bbox;
      view.rot = workspace && board.meta.format === "brd" &&
        bounds[3] - bounds[1] > bounds[2] - bounds[0] ? Math.PI / 2 : 0;
      lastPanel = null;
      closePanel();
      updateChip();
      // dev-harness JSON may carry segments inline (board+traces in one file)
      if (obj.segments && obj.segments.x1 && obj.segments.x1.length) {
        try {
          traces = singleTraces = ingestTraces(obj);
          tracesLoaded = true;
        } catch (e2) { alog("inline traces ignored: " + e2.message); }
      }
      rebuildLayerColors();
      rebuildSearchIndex();
      resetSearchHighlights();
      hideSuggest();
      updateButtons();
      fitView();
      updateStatus();
      updateHome();
      if (board.meta.warnings && board.meta.warnings.length) {
        alog("board warnings: " + board.meta.warnings.join(" | "));
      }
      maybeRunDevTest();
    },

    onTraces: function (json) {
      var obj = parseMaybe(json);
      if (!obj) { tracesPending = false; return; }
      if (obj.ok === false) {
        tracesPending = false;
        showToast(failureText(obj));
        updateButtons();
        return;
      }
      if (!board) return;
      try {
        singleTraces = ingestTraces(obj);
      } catch (e) {
        tracesPending = false;
        showToast("Traces load failed: " + e.message);
        return;
      }
      // layer list is REPLACED by a superset; existing indices stay stable
      if (obj.layers && obj.layers.length >= board.layers.length) {
        singleBoard.layers = obj.layers.slice();
        if (dualBoard) dualBoard.layers = singleBoard.layers;
        rebuildLayerColors();
      }
      dualTraces = dualBoard ? buildDualTraces(singleTraces) : null;
      traces = showBothSides ? dualTraces : singleTraces;
      tracesLoaded = true;
      tracesPending = false;
      showTraces = true;
      updateButtons();
      needRaster = true;
      scheduleRender();
    },

    // Host progress text. An empty string hands the line back to the
    // composed board status (the shells clear it after every job).
    onStatus: function (text) {
      hostStatus = (text == null) ? "" : String(text);
      updateStatus();
    },

    onError: function (text) {
      showToast(text == null ? "error" : String(text));
    }
  };

  /* ------------------------------------------------------------------ *
   *  Status line + toast
   * ------------------------------------------------------------------ */
  function setStatus(text) {
    elStatus.textContent = text || "";
  }

  // Desktop status bar (viewer.py _update_status), narrowed for a phone:
  // the parts that change with what you are doing come first so a long
  // title is what gets ellipsised, not the measurement.
  function layerLabel() {
    var name = showBothSides ? "TOP + BOTTOM" : (layerIdx < 0 ? "ALL" : String(board.layers[layerIdx]));
    // Synthetic MST connectivity must never pass for routed copper.
    if (showTraces && traces && traces.synthetic) name += " (ratsnest)";
    return name;
  }

  function measureStatus() {
    if (measPts.length >= 2) return "measure: " + formatDistance(measDistance());
    return measPts.length ? "measure: tap second point" : "measure: tap first point";
  }

  function updateStatus() {
    if (hostStatus) { setStatus(hostStatus); return; }
    if (!board) { setStatus(""); return; }
    var bits = [];
    if (measureMode) bits.push(measureStatus());
    bits.push(layerLabel());
    bits.push(board.title);
    bits.push(board.comps.length + " parts (" + board.nTop + " top / " +
              board.nBottom + " bottom)");
    bits.push(board.nets.length + " nets");
    var nw = board.meta.warnings ? board.meta.warnings.length : 0;
    if (nw) bits.push(nw + " warning" + (nw === 1 ? "" : "s"));
    setStatus(bits.join("  ·  "));
  }

  var toastTimer = 0;
  function showToast(text) {
    elToast.textContent = text;
    elToast.classList.remove("hidden");
    elToast.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () {
      elToast.classList.remove("show");
    }, 4000);
    alog("toast: " + text);
  }

  /* ------------------------------------------------------------------ *
   *  Canvas sizing
   * ------------------------------------------------------------------ */
  var boardViewport;

  function boardCenter() {
    if (boardViewport) {
      return { x: (boardViewport.left + boardViewport.right) / 2,
               y: (boardViewport.top + boardViewport.bottom) / 2 };
    }
    return { x: cssW / 2, y: elPanel.classList.contains("open") ? cssH * 0.38 : cssH * 0.5 };
  }

  function boardCenterInWorld() {
    var center = boardCenter();
    var point = screenToBase(center.x, center.y);
    return { x: worldX(point.x), y: worldY(point.y) };
  }

  function syncBoardViewport(anchor) {
    if (!workspace) return;
    var root = document.documentElement;
    var next = { left: 0, right: cssW, top: toolbarBottom(), bottom: cssH };
    if (elPanel.classList.contains("open")) {
      var dock = elPanel.dataset.dock;
      if (elPanel.offsetWidth < cssW && dock === "left") next.left = elPanel.offsetWidth;
      else if (elPanel.offsetWidth < cssW && dock === "right") next.right -= elPanel.offsetWidth;
      else next.bottom = Math.max(next.top, cssH - elPanel.offsetHeight);
    }
    var last = boardViewport;
    if (last && next.left === last.left && next.right === last.right &&
        next.top === last.top && next.bottom === last.bottom) return;
    if (!anchor && board && last) anchor = boardCenterInWorld();
    boardViewport = next;
    root.style.setProperty("--board-left", next.left + "px");
    root.style.setProperty("--board-right", (cssW - next.right) + "px");
    root.style.setProperty("--board-bottom", (cssH - next.bottom) + "px");
    if (anchor) {
      var center = boardCenter();
      placeWorldAt(anchor.x, anchor.y, center.x, center.y);
    }
    if (board && sel) keepSelectionVisible();
    needRaster = true;
    scheduleRender();
  }

  function resizeCanvas() {
    var nextDpr = Math.max(1, window.devicePixelRatio || 1);
    var nextCssW = window.innerWidth, nextCssH = window.innerHeight;
    var w = Math.max(1, Math.round(nextCssW * nextDpr));
    var h = Math.max(1, Math.round(nextCssH * nextDpr));
    if (nextDpr === dpr && nextCssW === cssW && nextCssH === cssH &&
        canvas.width === w && canvas.height === h) return;
    var anchor = workspace && board ? boardCenterInWorld() : null;
    dpr = nextDpr;
    cssW = nextCssW;
    cssH = nextCssH;
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
    }
    syncToolbarBounds();
    syncBoardViewport(anchor);
    needRaster = true;
    scheduleRender();
  }

  function syncToolbarBounds() {
    document.documentElement.style.setProperty("--bar-h", toolbarBottom() + "px");
  }

  function toolbarBottom() { return Math.ceil(elToolbar.getBoundingClientRect().bottom); }

  // Opening the schematic changes the board viewport. Keep the inspected
  // pad (or the middle of the part) in view without resetting the zoom.
  function keepSelectionVisible() {
    var component = board.comps[sel.ci];
    var pin = component.pins[sel.pin];
    var bb = component.bbox;
    var wx = pin ? pin.x : (bb[0] + bb[2]) / 2;
    var wy = pin ? pin.y : (bb[1] + bb[3]) / 2;
    var point = rotAboutCenter(wx * kxNow() + view.tx, -wy * view.k + view.ty, view.rot);
    var margin = Math.min(48, (boardViewport.right - boardViewport.left) / 4);
    var floor = Math.max(boardViewport.top, boardViewport.bottom - 24);
    var top = Math.min(floor, boardViewport.top + 32);
    var x = Math.max(boardViewport.left + margin, Math.min(point.x, boardViewport.right - margin));
    var y = Math.max(top, Math.min(point.y, floor));
    if (x !== point.x || y !== point.y) placeWorldAt(wx, wy, x, y);
  }

  function drawBoardSubstrate(g, k, kx, tx, ty) {
    g.fillStyle = BOARD_FILL;
    g.strokeStyle = BOARD_EDGE;
    g.lineWidth = 1.5;
    if (!board.outline.length) {
      var bb = board.bbox;
      var bx = bb[0] * kx + tx, by = -bb[3] * k + ty;
      var bw = (bb[2] - bb[0]) * kx, bh = (bb[3] - bb[1]) * k;
      g.fillRect(bx, by, bw, bh);
      g.strokeRect(bx, by, bw, bh);
      return;
    }
    function tracePaths(closed) {
      g.beginPath();
      board.outline.forEach(function (points) {
        var first = points[0], last = points[points.length - 1];
        var isClosed = points.length >= 4 && first[0] === last[0] && first[1] === last[1];
        if (isClosed !== closed) return;
        g.moveTo(first[0] * kx + tx, -first[1] * k + ty);
        for (var i = 1; i < points.length; i++) {
          g.lineTo(points[i][0] * kx + tx, -points[i][1] * k + ty);
        }
        if (closed) g.closePath();
      });
    }
    g.lineJoin = "round";
    tracePaths(true);
    g.fill("evenodd");
    g.stroke();
    tracePaths(false);
    g.stroke();
    g.lineJoin = "miter";
  }

  /* ------------------------------------------------------------------ *
   *  Offscreen raster of static geometry (traces, pins, components, labels)
   * ------------------------------------------------------------------ */
  function rasterize() {
    if (!board || cssW < 2 || cssH < 2) { raster.valid = false; return; }
    var marginX = cssW * 0.5, marginY = cssH * 0.5;
    // When rotated, the captured (un-rotated) raster must extend far enough
    // that rotating it about the centre still covers the whole viewport.
    if (view.rot) {
      var ac = Math.abs(Math.cos(view.rot)), as = Math.abs(Math.sin(view.rot));
      var halfW = 0.5 * (cssW * ac + cssH * as);
      var halfH = 0.5 * (cssW * as + cssH * ac);
      marginX = Math.max(marginX, halfW - cssW * 0.5 + cssW * 0.25);
      marginY = Math.max(marginY, halfH - cssH * 0.5 + cssH * 0.25);
    }
    var rw = cssW + 2 * marginX, rh = cssH + 2 * marginY;
    var rDpr = Math.min(dpr, 2);
    var maxPix = 14e6;
    if (rw * rDpr * rh * rDpr > maxPix) {
      rDpr = Math.sqrt(maxPix / (rw * rh));
    }
    var pw = Math.max(1, Math.round(rw * rDpr));
    var ph = Math.max(1, Math.round(rh * rDpr));
    if (raster.canvas.width !== pw || raster.canvas.height !== ph) {
      raster.canvas.width = pw;
      raster.canvas.height = ph;
    }
    raster.k = view.k; raster.tx = view.tx; raster.ty = view.ty;
    raster.mirrored = isMirrored();
    raster.ox = -marginX; raster.oy = -marginY;
    raster.dpr = rDpr;
    raster.cssWdt = rw; raster.cssHgt = rh;

    var g = raster.ctx;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.clearRect(0, 0, pw, ph);
    // map capture-screen CSS coords -> raster pixels
    g.setTransform(rDpr, 0, 0, rDpr, marginX * rDpr, marginY * rDpr);

    // k scales sizes (always > 0); kx is the signed x scale (mirror).
    var k = view.k, kx = kxNow(), tx = view.tx, ty = view.ty;
    var L = -marginX, T = -marginY, R = cssW + marginX, B = cssH + marginY;

    drawBoardSubstrate(g, k, kx, tx, ty);

    var dimming = (hlNet >= 0);

    // --- segments (traces / ratsnest), batched by (layer, width bucket) ---
    if (traces && showTraces && traces.n) {
      var t = traces;
      var batches = {};            // key -> [i, i, ...]
      for (var i = 0; i < t.n; i++) {
        var li = t.layer[i];
        if (dimming && t.net[i] === hlNet) continue; // bright pass below
        if (layerIdx >= 0 && li !== layerIdx) continue;
        // cull
        var ax = t.x1[i] * kx + tx, ay = -t.y1[i] * k + ty;
        var bx2 = t.x2[i] * kx + tx, by2 = -t.y2[i] * k + ty;
        if ((ax < L && bx2 < L) || (ax > R && bx2 > R) ||
            (ay < T && by2 < T) || (ay > B && by2 > B)) continue;
        var wpx = t.width[i] * k;
        if (wpx < 0.8) wpx = 0.8;
        if (wpx > 20) wpx = 20;
        var bucket = Math.round(wpx * 2);          // 0.5 px quantization
        var key = li * 64 + bucket;
        (batches[key] || (batches[key] = [])).push(i);
      }
      g.lineCap = "round";
      if (t.synthetic) g.setLineDash(DASH);
      g.globalAlpha = dimming ? DIM_ALPHA : 0.8;
      for (var key2 in batches) {
        var idxs = batches[key2];
        var kn = key2 | 0;
        var lay = (kn / 64) | 0;
        g.strokeStyle = layerBright[lay] || "#888899";
        g.lineWidth = (kn % 64) / 2;
        g.beginPath();
        for (var q = 0; q < idxs.length; q++) {
          var s = idxs[q];
          g.moveTo(t.x1[s] * kx + tx, -t.y1[s] * k + ty);
          g.lineTo(t.x2[s] * kx + tx, -t.y2[s] * k + ty);
        }
        g.stroke();
      }
      g.globalAlpha = 1;
      // The net's other-side members stay available in the inspector.
      var hlIdx = dimming && t.segmentsByNet ? t.segmentsByNet[hlNet] : null;
      if (hlIdx && hlIdx.length) {
        g.strokeStyle = TRACE_HIGHLIGHT;
        g.beginPath();
        var hw = 0, anyHl = false;
        for (q = 0; q < hlIdx.length; q++) {
          s = hlIdx[q];
          if (workspace && !onVisibleSide(t.layer[s])) continue;
          ax = t.x1[s] * kx + tx; ay = -t.y1[s] * k + ty;
          bx2 = t.x2[s] * kx + tx; by2 = -t.y2[s] * k + ty;
          if ((ax < L && bx2 < L) || (ax > R && bx2 > R) ||
              (ay < T && by2 < T) || (ay > B && by2 > B)) continue;
          var w2 = t.width[s] * k * 1.2;
          if (w2 > hw) hw = w2;
          g.moveTo(ax, ay);
          g.lineTo(bx2, by2);
          anyHl = true;
        }
        if (anyHl) {
          g.lineWidth = Math.max(2, Math.min(hw, 20));
          g.stroke();
        }
      }
      g.setLineDash([]);

      // --- vias ---
      if (t.nVias) {
        var vr = Math.max(1.2, Math.min(board.pitch * 0.25 * k, 5));
        g.fillStyle = VIA_COLOR;
        g.globalAlpha = dimming ? DIM_ALPHA : 0.9;
        for (i = 0; i < t.nVias; i++) {
          if (dimming && t.viaNet[i] === hlNet) continue;
          var vx = t.viaX[i] * kx + tx, vy = -t.viaY[i] * k + ty;
          if (vx < L || vx > R || vy < T || vy > B) continue;
          g.beginPath();
          g.arc(vx, vy, vr, 0, 6.2832);
          g.fill();
        }
        g.globalAlpha = 1;
        if (dimming) {
          g.fillStyle = HIGHLIGHT;
          var hlVias = t.viasByNet ? t.viasByNet[hlNet] : null;
          for (q = 0; hlVias && q < hlVias.length; q++) {
            i = hlVias[q];
            vx = t.viaX[i] * kx + tx; vy = -t.viaY[i] * k + ty;
            if (vx < L || vx > R || vy < T || vy > B) continue;
            g.beginPath();
            g.arc(vx, vy, vr + 1, 0, 6.2832);
            g.fill();
          }
        }
      }
    }

    // --- pins ---
    var comps = board.comps;
    var px = board.pinX, py = board.pinY, pn = board.pinNet, pcArr = board.pinComp;
    g.fillStyle = workspace ? BOARD_PAD : PIN_COLOR;
    var lastComp = -1, r = 1, ghost = false, alpha = -1;
    var testPoint = false;
    for (i = 0; i < board.nPins; i++) {
      var ci = pcArr[i];
      if (ci !== lastComp) {
        lastComp = ci;
        var c = comps[ci];
        r = workspace ? Math.max(0.48, Math.min(c.pitch * 0.19 * k, 4.8))
                      : Math.max(0.6, Math.min(c.pitch * 0.27 * k, 8));
        if (workspace) {
          if (testPoint !== c.testPoint) g.fillStyle = c.testPoint ? TEST_POINT_PAD : BOARD_PAD;
          testPoint = c.testPoint;
          if (testPoint) r = testPointRadius(c, k);
        }
        ghost = (layerIdx >= 0 && c.layer !== layerIdx);
      }
      if (workspace && ghost) continue;
      if (dimming && pn[i] === hlNet) continue;    // bright pass below
      var sx = px[i] * kx + tx, sy = -py[i] * k + ty;
      if (sx < L || sx > R || sy < T || sy > B) continue;
      var a = ghost ? 0.15 : (testPoint ? 1 : (workspace ? 0.72 : 0.85));
      if (dimming) a *= DIM_ALPHA;
      if (a !== alpha) { g.globalAlpha = a; alpha = a; }
      if (r < 1.4) {
        g.fillRect(sx - r, sy - r, r + r, r + r);
      } else {
        g.beginPath();
        g.arc(sx, sy, r, 0, 6.2832);
        g.fill();
      }
    }
    g.globalAlpha = 1;
    // highlighted net pins: bright on all layers
    if (dimming) {
      g.fillStyle = HIGHLIGHT;
      lastComp = -1; r = 1;
      var hlPins = board.pinsByNet[hlNet];
      for (var hi = 0; hlPins && hi < hlPins.length; hi++) {
        i = hlPins[hi];
        ci = pcArr[i];
        if (workspace && !onVisibleSide(comps[ci].layer)) continue;
        if (ci !== lastComp) {
          lastComp = ci;
          if (workspace) g.fillStyle = comps[ci].testPoint ? TEST_POINT_PAD : HIGHLIGHT;
          var pitch = comps[ci].pitch * k;
          r = workspace ? Math.max(0.9, Math.min(pitch * 0.24, 6))
                        : Math.max(1.4, Math.min(pitch * 0.3, 9));
          if (comps[ci].testPoint) r = testPointRadius(comps[ci], k);
        }
        sx = px[i] * kx + tx; sy = -py[i] * k + ty;
        if (sx < L || sx > R || sy < T || sy > B) continue;
        g.beginPath();
        g.arc(sx, sy, r, 0, 6.2832);
        g.fill();
      }
    }

    // Draw component outlines over the pads. The Android viewer also
    // keeps its original reference labels in this raster.
    drawComponents(g, k, kx, tx, ty, L, T, R, B);

    raster.valid = true;
    raster.board = board;
    needRaster = false;
  }

  /* ------------------------------------------------------------------ *
   *  Render loop — runs only when dirty
   * ------------------------------------------------------------------ */
  function scheduleRender() {
    dirty = true;
    if (!rafPending) {
      rafPending = true;
      requestAnimationFrame(frame);
    }
  }

  function frame() {
    rafPending = false;
    if (!dirty) return;
    dirty = false;

    // A raster captured with the other mirror sign can never be blitted
    // into place (the delta transform assumes K > 0), so re-capture it even
    // mid-gesture (e.g. a Mirror tap inside the wheel-zoom settle window).
    if ((needRaster && (!gestureActive || raster.board !== board)) ||
        (raster.valid && raster.mirrored !== isMirrored())) rasterize();

    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.fillStyle = BG;
    ctx.fillRect(0, 0, cssW, cssH);

    if (!board) {
      if (homeShown) return;          // the recent list carries the hint
      ctx.fillStyle = CANVAS_HINT;
      ctx.font = "16px sans-serif";
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(hasAndroid ? "Open a board file" : "Open or drop a board JSON",
                   cssW / 2, cssH / 2);
      ctx.textAlign = "left";
      return;
    }

    // All board content rotates about the viewport centre; the background
    // above stays upright so the corners letterbox cleanly.
    ctx.save();
    if (boardViewport) {
      ctx.beginPath();
      ctx.rect(boardViewport.left, boardViewport.top, boardViewport.right - boardViewport.left,
               boardViewport.bottom - boardViewport.top);
      ctx.clip();
    }
    ctx.save();
    if (view.rot) {
      var rcx = cssW / 2, rcy = cssH / 2;
      ctx.translate(rcx, rcy);
      ctx.rotate(view.rot);
      ctx.translate(-rcx, -rcy);
    }

    // blit static raster with the delta transform (same mirror sign as the
    // capture, so K is a positive scalar and only k/tx/ty differ)
    if (raster.valid) {
      var K = view.k / raster.k;
      var ox = (raster.ox - raster.tx) * K + view.tx;
      var oy = (raster.oy - raster.ty) * K + view.ty;
      ctx.imageSmoothingEnabled = true;
      ctx.drawImage(raster.canvas, ox, oy,
                    raster.canvas.width * K / raster.dpr,
                    raster.canvas.height * K / raster.dpr);
    }

    if (workspace) {
      drawConnectionGuides();
      drawSearchHighlights();
    }
    drawSelection();
    ctx.restore();
    // Upright overlay: computed in final screen space so the distance
    // label never turns with the board.
    drawMeasure();
    if (workspace) {
      drawBoardLabels();
      if (showPinLabels) drawPinNumbers(boardViewport);
    }
    if (showBothSides) drawSideLabels();
    ctx.restore();
    if (workspace) {
      drawOverview();
      positionFlyout();
    }
    reportMarkupViewport();
    reportBoardViewport();
  }

  /* ------------------------------------------------------------------ *
   *  Measurement (desktop CanvasCommon measure mode)
   * ------------------------------------------------------------------ */
  var MEAS_COLOR = "#ffd24d";       // desktop MEAS_COLOR
  var MEAS_SNAP_PX = 16;            // finger -> pin snap radius (CSS px)

  // World -> final screen (CSS px) under the live view, rotation included.
  function worldToScreen(wx, wy) {
    return rotAboutCenter(wx * kxNow() + view.tx, -wy * view.k + view.ty, view.rot);
  }

  function drawSideLabels() {
    ctx.font = "600 12px monospace";
    ctx.textAlign = "center";
    ctx.textBaseline = "bottom";
    dualLayout.forEach(function (side, i) {
      var bb = side.bounds;
      var corners = [[bb[0], bb[1]], [bb[0], bb[3]], [bb[2], bb[1]], [bb[2], bb[3]]];
      var top = Math.min.apply(null, corners.map(function (point) {
        return worldToScreen(point[0], point[1]).y;
      }));
      var center = worldToScreen((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2);
      if (top < boardViewport.top || top > boardViewport.bottom) return;
      ctx.fillStyle = PIN_LABEL_BG;
      ctx.fillRect(center.x - 27, top, 54, 18);
      ctx.fillStyle = PIN_LABEL_FG;
      ctx.fillText(i === 0 ? "Top" : "Bottom", center.x, top + 16);
    });
  }

  // Pin guides share net membership with the inspector. Keep a bounded
  // line pass for large rails and ground while still highlighting every pad.
  var connectionGuides;
  var netOutlineParts = [];

  function drawGuides(g, project) {
    if (!connectionGuides) return;
    var origin = project(board.pinX[connectionGuides.origin], board.pinY[connectionGuides.origin]);
    g.beginPath();
    connectionGuides.targets.forEach(function (pi) {
      var target = project(board.pinX[pi], board.pinY[pi]);
      g.moveTo(origin.x, origin.y);
      g.lineTo(target.x, target.y);
    });
    g.stroke();
  }

  function drawConnectionGuides() {
    if (!connectionGuides && !netOutlineParts.length) return;
    ctx.save();
    ctx.strokeStyle = HIGHLIGHT;
    ctx.lineWidth = 1.25;
    var kx = kxNow();
    if (connectionGuides) {
      ctx.globalAlpha = connectionGuides.targets.length > 60 ? 0.24 : 0.62;
      ctx.setLineDash([4, 4]);
      drawGuides(ctx, function (x, y) {
        return { x: x * kx + view.tx, y: -y * view.k + view.ty };
      });
    }
    ctx.globalAlpha = 0.65;
    ctx.setLineDash([]);
    ctx.beginPath();
    netOutlineParts.forEach(function (ci) {
      if (sel && sel.ci === ci) return;
      var comp = board.comps[ci];
      if (!onVisibleSide(comp.layer)) return;
      var box = compRect(comp.bbox, view.k, kx, view.tx, view.ty, _rect);
      if (Math.max(box.w, box.h) >= 6) ctx.rect(box.x - 1, box.y - 1, box.w + 2, box.h + 2);
    });
    ctx.stroke();
    ctx.restore();
  }

  function drawSearchHighlights() {
    ctx.save();
    ctx.lineWidth = 2;
    var kx = kxNow();
    searchHighlights.forEach(function (highlight, entry) {
      ctx.strokeStyle = highlight.color;
      if (entry.type === "comp") {
        var comp = board.comps[entry.idx];
        if (!onVisibleSide(comp.layer)) return;
        if (comp.testPoint && comp.pinCount) {
          var radius = testPointRadius(comp, view.k) + 4;
          ctx.beginPath();
          for (var i = 0; i < comp.pinCount; i++) {
            var pin = comp.pins[i];
            var x = pin.x * kx + view.tx, y = -pin.y * view.k + view.ty;
            ctx.moveTo(x + radius, y);
            ctx.arc(x, y, radius, 0, Math.PI * 2);
          }
          ctx.stroke();
          return;
        }
        var rect = compRect(comp.bbox, view.k, kx, view.tx, view.ty, _rect);
        ctx.strokeRect(rect.x - 4, rect.y - 4, rect.w + 8, rect.h + 8);
        return;
      }
      ctx.beginPath();
      (board.pinsByNet[entry.idx] || []).forEach(function (pi) {
        var owner = board.comps[board.pinComp[pi]];
        if (!onVisibleSide(owner.layer)) return;
        var x = board.pinX[pi] * kx + view.tx, y = -board.pinY[pi] * view.k + view.ty;
        var radius = owner.testPoint ? testPointRadius(owner, view.k) + 3
          : Math.max(3, Math.min(10, owner.pitch * view.k * 0.3 + 2));
        ctx.moveTo(x + radius, y);
        ctx.arc(x, y, radius, 0, 2 * Math.PI);
      });
      ctx.stroke();
    });
    ctx.restore();
  }

  var overview = document.getElementById("bv-map");
  var overviewSide = document.getElementById("bv-map-side");
  var overviewCanvas = overview.querySelector("canvas");
  var overviewContext = overviewCanvas.getContext("2d");
  var overviewRaster = document.createElement("canvas");
  var overviewRasterContext = overviewRaster.getContext("2d");
  var overviewVisible = false, overviewSize = "medium", overviewCorner = "topRight";
  var overviewKey, overviewBoard, overviewProjection;

  function setOverviewVisible(visible) {
    overviewVisible = visible;
    var button = document.getElementById("bv-map-toggle");
    button.classList.toggle("on", visible);
    button.setAttribute("aria-pressed", String(visible));
    reportToolbarState();
    scheduleRender();
  }

  function drawOverview() {
    var area = boardViewport;
    var sizes = { small: 124, medium: 174, large: 232 };
    var w = area ? Math.min(sizes[overviewSize] || sizes.medium, (area.right - area.left) * 0.46) : 0;
    var h = Math.min(w * 0.72, area ? (area.bottom - area.top - 46) * 0.44 : 0);
    var hidden = !overviewVisible || boardMarkupEditing || w < 76 || h < 52;
    overview.classList.toggle("hidden", hidden);
    if (hidden) return;
    var left = overviewCorner.endsWith("Left");
    var top = overviewCorner.startsWith("top");
    w = Math.floor(w);
    h = Math.floor(h);
    overview.style.width = (w + 2) + "px";
    overview.style.height = (h + 2) + "px";
    overview.style.left = (left ? area.left + 8 : area.right - w - 10) + "px";
    overview.style.top = (top ? area.top + 8 : area.bottom - h - 38) + "px";
    var key = [w, h, dpr, view.rot, isMirrored(), layerIdx, BG, BOARD_FILL, BOARD_EDGE, TOP_COLOR, BOTTOM_COLOR].join(":");
    var g = overviewContext;
    if (key !== overviewKey || overviewBoard !== board) {
      overviewKey = key;
      overviewBoard = board;
      overviewCanvas.width = overviewRaster.width = Math.round(w * dpr);
      overviewCanvas.height = overviewRaster.height = Math.round(h * dpr);
      overviewProjection = captureOverview(w, h);
    }
    var project = overviewProjection.project;
    overviewSide.textContent = showBothSides ? "Top + Bottom" : (layerIdx === 1 ? "Bottom" : "Top");
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.drawImage(overviewRaster, 0, 0, w, h);
    g.globalAlpha = 0.65;
    g.lineWidth = 1;
    g.strokeStyle = HIGHLIGHT;
    drawGuides(g, project);
    g.globalAlpha = 1;
    searchHighlights.forEach(function (highlight, entry) {
      g.fillStyle = highlight.color;
      if (entry.type === "comp") {
        var comp = board.comps[entry.idx];
        if (!onVisibleSide(comp.layer)) return;
        var bb = comp.bbox;
        var p = project((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2);
        g.fillRect(p.x - 2, p.y - 2, 4, 4);
      } else {
        (board.pinsByNet[entry.idx] || []).forEach(function (pi) {
          if (!onVisibleSide(board.comps[board.pinComp[pi]].layer)) return;
          var p = project(board.pinX[pi], board.pinY[pi]);
          g.fillRect(p.x - 1, p.y - 1, 2, 2);
        });
      }
    });
    var viewportCorners = [[area.left, area.top], [area.right, area.top],
      [area.right, area.bottom], [area.left, area.bottom]];
    g.beginPath();
    viewportCorners.forEach(function (corner, i) {
      var previous = screenToBase(corner[0], corner[1]);
      var point = project(worldX(previous.x), worldY(previous.y));
      if (i === 0) g.moveTo(point.x, point.y);
      else g.lineTo(point.x, point.y);
    });
    g.closePath();
    var focus = boardCenterInWorld();
    var overBottom = layerIdx === 1 || (showBothSides && pointInBounds(focus, dualLayout[1].bounds));
    var frameColor = overBottom ? MAP_FRAME_BOTTOM : MAP_FRAME_TOP;
    g.fillStyle = frameColor;
    g.globalAlpha = 0.10;
    g.fill();
    g.globalAlpha = 1;
    g.lineJoin = "round";
    g.strokeStyle = MAP_FRAME_HALO;
    g.lineWidth = 4;
    g.stroke();
    g.strokeStyle = frameColor;
    g.lineWidth = 2;
    g.stroke();
    if (sel) {
      var anchor = selectionPoint();
      var mark = project(anchor.x, anchor.y);
      g.fillStyle = SELECTED_PIN_COLOR;
      g.beginPath();
      g.arc(mark.x, mark.y, 3.5, 0, Math.PI * 2);
      g.fill();
    }
  }

  function captureOverview(w, h) {
    var g = overviewRasterContext;
    var bb = board.bbox, bw = bb[2] - bb[0], bh = bb[3] - bb[1];
    var ac = Math.abs(Math.cos(view.rot)), as = Math.abs(Math.sin(view.rot));
    var k = Math.min((w - 14) / Math.max(1e-9, bw * ac + bh * as),
                     (h - 14) / Math.max(1e-9, bw * as + bh * ac));
    var kx = isMirrored() ? -k : k;
    var cx = (bb[0] + bb[2]) / 2, cy = (bb[1] + bb[3]) / 2, angle = view.rot;
    var tx = w / 2 - cx * kx, ty = h / 2 + cy * k;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.fillStyle = BG;
    g.fillRect(0, 0, w, h);
    g.save();
    g.translate(w / 2, h / 2);
    g.rotate(angle);
    g.translate(-w / 2, -h / 2);
    drawBoardSubstrate(g, k, kx, tx, ty);
    g.globalAlpha = 0.6;
    board.comps.forEach(function (comp) {
      if (!onVisibleSide(comp.layer)) return;
      var rect = compRect(comp.bbox, k, kx, tx, ty, _rect);
      g.fillStyle = comp.layer === 1 ? BOTTOM_COLOR : TOP_COLOR;
      g.fillRect(rect.x, rect.y, Math.max(1, rect.w), Math.max(1, rect.h));
    });
    g.restore();
    return {
      project: function (x, y) {
        var p = rotVec((x - cx) * kx, (cy - y) * k, angle);
        return { x: p.x + w / 2, y: p.y + h / 2 };
      },
      unproject: function (x, y) {
        var p = rotVec(x - w / 2, y - h / 2, -angle);
        return { x: Math.min(bb[2], Math.max(bb[0], cx + p.x / kx)),
                 y: Math.min(bb[3], Math.max(bb[1], cy - p.y / k)) };
      }
    };
  }

  overview.addEventListener("click", function (e) {
    if (!overviewProjection || !board) return;
    var rect = overviewCanvas.getBoundingClientRect();
    var point = e.detail ? overviewProjection.unproject(e.clientX - rect.left, e.clientY - rect.top)
      : overviewProjection.unproject(rect.width / 2, rect.height / 2);
    centerOn(point.x, point.y);
  });

  var flyout = document.getElementById("bv-selection-flyout");
  var flyoutTitle = document.getElementById("bv-flyout-title");
  var flyoutDetails = document.getElementById("bv-flyout-details");
  var flyoutActions = document.getElementById("bv-flyout-actions");
  var showSelectionFlyout = true, flyoutDismissed = false;

  document.getElementById("bv-flyout-close").addEventListener("click", function () {
    flyoutDismissed = true;
    scheduleRender();
  });

  function selectionPoint() {
    var comp = board.comps[sel.ci], bb = comp.bbox;
    return comp.pins[sel.pin] || { x: (bb[0] + bb[2]) / 2, y: (bb[1] + bb[3]) / 2 };
  }

  function updateFlyout() {
    connectionGuides = null;
    flyoutDismissed = false;
    if (!sel || !board) { scheduleRender(); return; }
    var component = board.comps[sel.ci];
    var pin = component.pins[sel.pin];
    var pi = pin ? component.pinStart + sel.pin : -1;
    var net = pin ? board.pinNet[pi] : -1;
    var side = component.layer === 1 ? "Bottom" : "Top";
    var original = singleBoard.comps[sel.ci];
    var box = original.bbox;
    var point = original.pins[sel.pin] || { x: (box[0] + box[2]) / 2, y: (box[1] + box[3]) / 2 };
    var scale = board.upm || 1;
    flyoutTitle.textContent = component.ref +
      (pin && !component.testPoint ? " · Pin " + (pin.name == null ? sel.pin + 1 : pin.name) : "");
    flyoutDetails.textContent = "";
    flyoutActions.textContent = "";
    function show(label, value) {
      if (!value) return;
      var name = document.createElement("dt"), detail = document.createElement("dd");
      name.textContent = label;
      detail.textContent = value;
      flyoutDetails.append(name, detail);
    }
    function action(label, callback) {
      var button = document.createElement("button");
      button.type = "button";
      button.textContent = label;
      button.addEventListener("click", callback);
      flyoutActions.appendChild(button);
    }
    if (pin) show("Net", netName(net) || "Unconnected");
    show("Board side", side);
    show("Position", (point.x / scale).toFixed(2) + ", " + (point.y / scale).toFixed(2) + (board.upm ? " mm" : " units"));
    show("Part", (component.category ? component.category.label + " · " : "") + component.pinCount +
      (component.pinCount === 1 ? " pin" : " pins"));
    show("Device", component.device);
    if (component.shape && !String(component.shape).startsWith("_")) show("Footprint", component.shape);
    if (component.props) show("Part number", component.props.part_number || component.props.description);
    var members = board.pinsByNet[net];
    if (members && members.length > 1) {
      var top = [], bottom = [];
      members.forEach(function (member) {
        if (member === pi) return;
        (board.comps[board.pinComp[member]].layer === 1 ? bottom : top).push(member);
      });
      show("Other pins", top.length + " top · " + bottom.length + " bottom");
      function nearestGuides(targets, limit) {
        if (targets.length <= limit) return targets;
        var dx = board.pinX[pi], dy = board.pinY[pi];
        return targets.map(function (target) {
          return { pin: target, distance: Math.hypot(board.pinX[target] - dx, board.pinY[target] - dy) };
        }).sort(function (a, b) { return a.distance - b.distance; }).slice(0, limit)
          .map(function (target) { return target.pin; });
      }
      var targets = showBothSides
        ? nearestGuides(top, 240 - Math.min(120, bottom.length))
          .concat(nearestGuides(bottom, 240 - Math.min(120, top.length)))
        : nearestGuides(layerIdx === 1 ? bottom : top, 240);
      connectionGuides = { origin: pi, targets: targets };
      [top, bottom].forEach(function (sideMembers, layer) {
        if (!sideMembers.length) return;
        var next = sideMembers.find(function (member) { return member > pi; });
        var target = next === undefined ? sideMembers[0] : next;
        var owner = board.pinComp[target];
        var part = board.comps[owner];
        var index = target - part.pinStart;
        var name = part.testPoint ? part.ref : part.ref + "." + (part.pins[index].name || index + 1);
        action(name + (layer === 1 ? " ↓" : " ↑"),
          function () { selectComp(owner, index, true, "net"); });
      });
      action("Fit net", function () { centerNet(net); });
    }
    scheduleRender();
  }

  function positionFlyout() {
    var area = boardViewport;
    var show = area && showSelectionFlyout && !boardMarkupEditing && !flyoutDismissed && !!sel &&
      area.right - area.left >= 210 && area.bottom - area.top >= 124;
    var point;
    if (show) {
      var anchor = selectionPoint();
      point = worldToScreen(anchor.x, anchor.y);
      show = point.x >= area.left && point.x <= area.right && point.y >= area.top && point.y <= area.bottom;
    }
    flyout.classList.toggle("hidden", !show);
    if (!show) return;
    flyout.style.maxWidth = Math.min(246, area.right - area.left - 16) + "px";
    flyout.style.maxHeight = (area.bottom - area.top - 38) + "px";
    var w = flyout.offsetWidth, h = flyout.offsetHeight;
    var right = point.x + 18, left = point.x - w - 18;
    var x = right + w <= area.right - 8 ? right : left;
    x = Math.max(area.left + 8, Math.min(x, area.right - w - 8));
    var minY = area.top + 8, maxY = Math.max(minY, area.bottom - h - 29);
    var y = Math.min(maxY, Math.max(minY, point.y + 12));
    if (!overview.classList.contains("hidden")) {
      var map = overview.getBoundingClientRect();
      if (x < map.right && x + w > map.left && y < map.bottom && y + h > map.top) {
        y = map.bottom + 6 <= maxY ? map.bottom + 6 : Math.max(minY, map.top - h - 6);
      }
    }
    flyout.style.left = x + "px";
    flyout.style.top = y + "px";
  }

  var boardLabelLayout;
  var pinLabelWidths = new Map();

  function drawBoardLabels() {
    var rect = boardViewport;
    if (!rect) return;
    var layout = boardLabelLayout;
    var mirrored = isMirrored();
    if (!layout || layout.board !== board || layout.viewport !== rect || layout.selection !== sel ||
        layout.layer !== layerIdx || layout.mirrored !== mirrored ||
        (!gestureActive && (layout.zoom !== view.k || layout.tx !== view.tx ||
                            layout.ty !== view.ty || layout.rotation !== view.rot))) {
      layout = boardLabelLayout = {
        board: board, viewport: rect, selection: sel, layer: layerIdx, mirrored: mirrored,
        zoom: view.k, tx: view.tx, ty: view.ty, rotation: view.rot,
        labels: buildBoardLabels(rect)
      };
    }

    // Keep each settled placement attached to the board until the gesture
    // ends. Resizing on zoom-out preserves the spacing between those labels.
    var scale = Math.min(1, view.k / layout.zoom);
    var font = "";
    ctx.save();
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    ctx.lineJoin = "round";
    ctx.lineWidth = 3.5 * scale;
    layout.labels.forEach(function (label) {
      var point = worldToScreen(label.x, label.y);
      var width = label.width * scale, height = label.height * scale;
      if (point.x + width / 2 < rect.left || point.x - width / 2 > rect.right ||
          point.y + height / 2 < rect.top || point.y - height / 2 > rect.bottom) return;
      var nextFont = boardLabelFont(label.selected, label.size * scale);
      if (font !== nextFont) {
        ctx.font = nextFont;
        font = nextFont;
      }
      ctx.strokeStyle = REFDES_HALO;
      ctx.strokeText(label.text, point.x, point.y);
      ctx.fillStyle = label.testPoint ? TEST_POINT_LABEL : (label.selected ? LABEL_SELECTED : REFDES_TEXT);
      ctx.fillText(label.text, point.x, point.y);
    });
    ctx.restore();
  }

  function boardLabelFont(selected, size) {
    size = Math.round(size * 100) / 100;
    return (selected ? "700 " : "600 ") + size + "px system-ui, sans-serif";
  }

  function drawPinNumbers(rect) {
    if (!rect) return;
    var zoom = view.k, minSpacing = 26, maxFont = 12;
    var comp = sel && board.comps[sel.ci];
    var selectedPin = comp && !comp.testPoint && sel.pin >= 0 ? comp.pinStart + sel.pin : -1;
    var showNumbers = board.maxPinLabelPitch * zoom >= minSpacing;
    if (!showNumbers && selectedPin < 0) return;

    ctx.save();
    ctx.textAlign = "center";
    ctx.textBaseline = "middle";
    var fontSize;
    function useFont(size) {
      if (fontSize === size) return;
      ctx.font = "600 " + size + "px monospace";
      fontSize = size;
    }

    function drawNumber(pi) {
      var owner = board.comps[board.pinComp[pi]];
      if (owner.testPoint || !onVisibleSide(owner.layer)) return;
      var selected = pi === selectedPin;
      var spacing = owner.pinLabelPitch * zoom;
      if (!selected && spacing < minSpacing) return;
      var point = worldToScreen(board.pinX[pi], board.pinY[pi]);
      if (point.x < rect.left || point.x > rect.right ||
          point.y < rect.top - 28 || point.y > rect.bottom) return;
      var index = pi - owner.pinStart;
      var pin = owner.pins[index];
      var name = String(pin.name == null || pin.name === "" ? index + 1 : pin.name);
      var measuredWidth = pinLabelWidths.get(name);
      if (measuredWidth === undefined) {
        useFont(maxFont);
        measuredWidth = ctx.measureText(name).width;
        pinLabelWidths.set(name, measuredWidth);
      }
      var size = selected ? maxFont
        : Math.min(maxFont, Math.floor(maxFont * (spacing - 2) / Math.hypot(measuredWidth + 6, maxFont + 4)));
      if (size < 9) return;
      useFont(size);
      // A uniform below-pad offset keeps numbers attached during panning
      // and preserves their spacing on rotated pin grids.
      var width = Math.ceil(measuredWidth * size / maxFont) + 6, height = size + 4;
      var padRadius = Math.max(3, Math.min(owner.pitch * zoom * 0.24, 7));
      var y = point.y + padRadius + height / 2 + 2;
      if (y - height / 2 >= rect.bottom) return;
      ctx.globalAlpha = selected ? 1 : Math.min(1, (spacing - minSpacing + 1) / 6);
      ctx.fillStyle = PIN_LABEL_BG;
      ctx.fillRect(point.x - width / 2, y - height / 2, width, height);
      ctx.fillStyle = PIN_LABEL_FG;
      ctx.fillText(name, point.x, y);
    }

    if (showNumbers) {
      // The hit-test index lets numbers enter the viewport continuously during gestures.
      var top = rect.top - 28;
      var corners = [[rect.left, top], [rect.right, top],
                     [rect.left, rect.bottom], [rect.right, rect.bottom]];
      var xMin = Infinity, yMin = Infinity, xMax = -Infinity, yMax = -Infinity;
      corners.forEach(function (corner) {
        var base = screenToBase(corner[0], corner[1]);
        var x = worldX(base.x), y = worldY(base.y);
        xMin = Math.min(xMin, x); xMax = Math.max(xMax, x);
        yMin = Math.min(yMin, y); yMax = Math.max(yMax, y);
      });
      var order = board.pinOrderX;
      for (var i = pinIndexAtX(xMin); i < order.length; i++) {
        var pi = order[i];
        if (board.pinX[pi] > xMax) break;
        if (pi !== selectedPin && board.pinY[pi] >= yMin && board.pinY[pi] <= yMax) drawNumber(pi);
      }
    }
    if (selectedPin >= 0) drawNumber(selectedPin);
    ctx.restore();
  }

  function buildBoardLabels(rect) {
    var labels = [];
    var occupied = new Set();
    var margin = Math.min(240, (rect.right - rect.left) * 0.3);
    var outer = { left: rect.left - margin, right: rect.right + margin,
                  top: rect.top - margin, bottom: rect.bottom + margin };
    var columns = Math.ceil((outer.right - outer.left) / 6) + 2;
    // Anchor the collision grid to the board so a short pan does not
    // change which labels collide when their positions are recomputed.
    var origin = worldToScreen(0, 0);
    var gridX = origin.x % 6, gridY = origin.y % 6;
    var zoom = view.k;
    var close = zoom >= 2.2 * fittedScale(Math.max(40, rect.right - rect.left - 24),
                                          Math.max(40, rect.bottom - rect.top - 44));
    var ac = Math.abs(Math.cos(view.rot)), as = Math.abs(Math.sin(view.rot));
    var testPoints = [], smallerParts = [], outerParts = [];
    var componentBudget = 220;
    ctx.save();

    function placeLabel(centerX, centerY, width, height, bounds) {
      var x = centerX - width / 2, y = centerY - height / 2;
      if (x < bounds.left || x + width > bounds.right || y < bounds.top || y + height > bounds.bottom) return false;
      var firstColumn = Math.floor((x - gridX) / 6), lastColumn = Math.floor((x + width - gridX) / 6);
      var firstRow = Math.floor((y - gridY) / 6), lastRow = Math.floor((y + height - gridY) / 6);
      for (var row = firstRow; row <= lastRow; row++) {
        for (var col = firstColumn; col <= lastColumn; col++) {
          if (occupied.has(row * columns + col)) return false;
        }
      }
      for (var row = firstRow; row <= lastRow; row++) {
        for (var col = firstColumn; col <= lastColumn; col++) occupied.add(row * columns + col);
      }
      return true;
    }

    function labelPart(comp, point, width, height, selected, bounds) {
      if (!comp.ref || !componentBudget) return;
      var size = selected ? 17 : Math.min(17, 14 + Math.floor(Math.max(width, height) / 48));
      ctx.font = boardLabelFont(selected, size);
      var labelWidth = Math.ceil(ctx.measureText(comp.ref).width) + 6;
      var labelHeight = size + 5;
      var offset = Math.max(height / 2, 4) + labelHeight / 2 + 3;
      var positions = [point.y - offset, point.y + offset];
      if (!comp.testPoint && !selected) positions.push(point.y);
      if (selected) positions.push(Math.max(rect.top + labelHeight / 2 + 2,
                                            Math.min(point.y, rect.bottom - labelHeight / 2 - 2)));
      var x = selected ? Math.max(rect.left + labelWidth / 2 + 2,
                                  Math.min(point.x, rect.right - labelWidth / 2 - 2)) : point.x;
      for (var i = 0; i < positions.length; i++) {
        var y = positions[i];
        if (!placeLabel(x, y, labelWidth, labelHeight, bounds)) continue;
        var base = screenToBase(x, y);
        labels.push({ text: comp.ref, testPoint: comp.testPoint, selected: selected, size: size,
                      x: worldX(base.x), y: worldY(base.y), width: labelWidth, height: labelHeight });
        componentBudget--;
        break;
      }
    }

    var selected = sel && board.comps[sel.ci];
    for (var ci = 0; ci < board.comps.length; ci++) {
      var comp = board.comps[ci];
      if (!onVisibleSide(comp.layer)) continue;
      var bb = comp.bbox;
      var w = (bb[2] - bb[0]) * zoom, h = (bb[3] - bb[1]) * zoom;
      var size = Math.max(w, h);
      if (comp !== selected && size < 15 && !(comp.testPoint && close)) continue;
      var point = worldToScreen((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2);
      var projectedWidth = w * ac + h * as, projectedHeight = w * as + h * ac;
      var left = point.x - projectedWidth / 2, right = point.x + projectedWidth / 2;
      var top = point.y - projectedHeight / 2, bottom = point.y + projectedHeight / 2;
      if (right < outer.left || left > outer.right || bottom < outer.top || top > outer.bottom) continue;
      if (right < rect.left || left > rect.right || bottom < rect.top || top > rect.bottom) {
        outerParts.push([comp, point, projectedWidth, projectedHeight]);
        continue;
      }
      if (comp === selected) {
        labelPart(comp, point, projectedWidth, projectedHeight, true, rect);
      } else if (comp.testPoint) {
        testPoints.push([comp, point, projectedWidth, projectedHeight]);
      } else {
        smallerParts.push([comp, point, projectedWidth, projectedHeight]);
      }
    }
    // Reserve space for clearly visible packages, then test points and
    // smaller reference designators.
    smallerParts.sort(function (a, b) { return Math.max(b[2], b[3]) - Math.max(a[2], a[3]); });
    var major = smallerParts.findIndex(function (part) { return Math.max(part[2], part[3]) < 48; });
    if (major < 0) major = smallerParts.length;
    smallerParts.slice(0, major).concat(testPoints, smallerParts.slice(major)).forEach(function (part) {
      labelPart(part[0], part[1], part[2], part[3], false, rect);
    });
    // Keep a margin of component labels to scroll in during a drag.
    componentBudget = 100;
    outerParts.forEach(function (part) {
      labelPart(part[0], part[1], part[2], part[3], part[0] === selected, outer);
    });
    ctx.restore();
    return labels;
  }

  function pointInBounds(point, bounds) {
    return point.x >= bounds[0] && point.x <= bounds[2] && point.y >= bounds[1] && point.y <= bounds[3];
  }

  function measureBoardPoint(point) {
    return showBothSides ? dualLayout[point.bottom ? 1 : 0].boardPoint(point) : point;
  }

  function measDistance() {
    var a = measureBoardPoint(measPts[0]), b = measureBoardPoint(measPts[1]);
    return Math.hypot(b.x - a.x, b.y - a.y);
  }

  // viewer.py _format_distance: mm (3 dp) + mil above 1 mm, um below.
  // Boards with no known scale report raw file units.
  function formatDistance(d) {
    if (!(board && board.upm > 0)) return d.toFixed(1) + " units";
    var mm = d / board.upm, mil = mm * 39.3701;
    if (mm >= 1) return mm.toFixed(3) + " mm (" + mil.toFixed(1) + " mil)";
    return (mm * 1000).toFixed(1) + " µm (" + mil.toFixed(2) + " mil)";
  }

  function measureTap(sx, sy) {
    var b = screenToBase(sx, sy);
    var wx = worldX(b.x), wy = worldY(b.y);
    // Snap to the nearest pin under the finger, visible layer first, so
    // pin-to-pin pitch is exact rather than finger-accurate.
    var radW = MEAS_SNAP_PX / view.k;
    var onlyLayer = (layerIdx === 0 || layerIdx === 1) ? layerIdx : -1;
    var pi = nearestPin(wx, wy, radW, onlyLayer);
    if (pi < 0 && onlyLayer >= 0 && !workspace) pi = nearestPin(wx, wy, radW, -1);
    var pt = { x: wx, y: wy, label: null };
    if (pi >= 0) {
      var c = board.comps[board.pinComp[pi]];
      var local = pi - c.pinStart;
      var pname = (c.pins[local] && c.pins[local].name != null)
        ? String(c.pins[local].name) : String(local + 1);
      pt = { x: board.pinX[pi], y: board.pinY[pi],
             label: c.testPoint ? c.ref : c.ref + "." + pname, bottom: c.layer === 1 };
    } else if (showBothSides) {
      pt.bottom = pointInBounds(pt, dualLayout[1].bounds);
      if (!pt.bottom && !pointInBounds(pt, dualLayout[0].bounds)) return;
    }
    if (measPts.length >= 2) measPts = [];
    measPts.push(pt);
    updateStatus();
    scheduleRender();
  }

  function setMeasureMode(on) {
    measureMode = !!on;
    measPts = [];
    if (btnMeasure) btnMeasure.classList.toggle("on", measureMode);
    reportToolbarState();
    updateStatus();
    scheduleRender();
  }

  // Does segment a-b touch the axis-aligned rect [x0,x1]x[y0,y1]?
  // Liang-Barsky clip of the segment's parameter range against the rect.
  function segHitsRect(a, b, x0, y0, x1, y1) {
    var t0 = 0, t1 = 1, dx = b.x - a.x, dy = b.y - a.y;
    var p = [-dx, dx, -dy, dy];
    var q = [a.x - x0, x1 - a.x, a.y - y0, y1 - a.y];
    for (var i = 0; i < 4; i++) {
      if (p[i] === 0) { if (q[i] < 0) return false; continue; }
      var r = q[i] / p[i];
      if (p[i] < 0) { if (r > t1) return false; if (r > t0) t0 = r; }
      else { if (r < t0) return false; if (r < t1) t1 = r; }
    }
    return true;
  }

  function drawMeasure() {
    if (!measureMode || !measPts.length || !board) return;
    var pts = [];
    for (var i = 0; i < measPts.length; i++) {
      pts.push(worldToScreen(measPts[i].x, measPts[i].y));
    }
    ctx.lineCap = "round";
    if (pts.length === 2) {
      // dark halo keeps the line legible over pins and traces alike
      ctx.strokeStyle = "#000000";
      ctx.lineWidth = 4;
      ctx.beginPath();
      ctx.moveTo(pts[0].x, pts[0].y);
      ctx.lineTo(pts[1].x, pts[1].y);
      ctx.stroke();
      ctx.strokeStyle = MEAS_COLOR;
      ctx.lineWidth = 2;
      ctx.stroke();
    }
    for (i = 0; i < pts.length; i++) {
      ctx.fillStyle = MEAS_COLOR;
      ctx.strokeStyle = "#000000";
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.arc(pts[i].x, pts[i].y, 4, 0, 6.2832);
      ctx.fill();
      ctx.stroke();
    }
    if (pts.length === 2) {
      var text = formatDistance(measDistance());
      var a = measPts[0].label, bl = measPts[1].label;
      if (a && bl) text = a + " → " + bl + "   " + text;
      ctx.font = "bold 12px Consolas, monospace";
      var tw = ctx.measureText(text).width;
      // Place the pill (half-extent tw/2+5 by 10 px) so it clears the line:
      // beside the midpoint along the normal, else past either end along
      // the line (a ~300 px label beside a short vertical pin-to-pin line
      // fits on neither side of a phone screen). Each candidate is clamped
      // on screen first and kept only if the clamped pill misses the line.
      var hw = tw / 2 + 5, hh = 10;
      var dx = pts[1].x - pts[0].x, dy = pts[1].y - pts[0].y;
      var len = Math.max(Math.hypot(dx, dy), 1);
      var ux = dx / len, uy = dy / len;
      var offN = Math.abs(uy) * hw + Math.abs(ux) * hh + 8;   // along normal
      var offU = Math.abs(ux) * hw + Math.abs(uy) * hh + 8;   // along line
      var mx = (pts[0].x + pts[1].x) / 2, my = (pts[0].y + pts[1].y) / 2;
      var spots = [
        [mx - uy * offN, my + ux * offN], [mx + uy * offN, my - ux * offN],
        [pts[1].x + ux * offU, pts[1].y + uy * offU],
        [pts[0].x - ux * offU, pts[0].y - uy * offU]
      ];
      var lx = 0, ly = 0;
      for (var si = 0; si < spots.length; si++) {
        lx = Math.min(Math.max(spots[si][0], hw + 4), cssW - hw - 4);
        ly = Math.min(Math.max(spots[si][1], hh + 4), cssH - hh - 4);
        if (!segHitsRect(pts[0], pts[1], lx - hw - 2, ly - hh - 2,
                         lx + hw + 2, ly + hh + 2)) break;
        if (si === spots.length - 1) {   // nothing clears: first spot
          lx = Math.min(Math.max(spots[0][0], hw + 4), cssW - hw - 4);
          ly = Math.min(Math.max(spots[0][1], hh + 4), cssH - hh - 4);
        }
      }
      ctx.fillStyle = "rgba(20,20,20,0.92)";
      ctx.strokeStyle = MEAS_COLOR;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.rect(lx - tw / 2 - 5, ly - 10, tw + 10, 20);
      ctx.fill();
      ctx.stroke();
      ctx.fillStyle = MEAS_COLOR;
      ctx.textAlign = "center";
      ctx.textBaseline = "middle";
      ctx.fillText(text, lx, ly);
      ctx.textAlign = "left";
    }
    ctx.lineCap = "butt";
  }

  // Screen rect of a component bbox, normalised so w >= 0 even when the x
  // scale is negative (mirrored view). Writes into `out` to avoid garbage.
  function compRect(bb, k, kx, tx, ty, out) {
    var x = bb[0] * kx + tx, w = (bb[2] - bb[0]) * kx;
    if (w < 0) { x += w; w = -w; }
    out.x = x; out.w = w;
    out.y = -bb[3] * k + ty; out.h = (bb[3] - bb[1]) * k;
    return out;
  }
  var _rect = { x: 0, y: 0, w: 0, h: 0 };

  function drawComponents(g, k, kx, tx, ty, L, T, R, B) {
    var comps = board.comps;
    var n = comps.length;
    var dimming = (hlNet >= 0);
    var labelBudget = 400;
    var labelFlags = workspace ? null : new Uint8Array(n);
    var lastFont = 0;
    var rc = _rect;
    g.textAlign = "center";
    g.textBaseline = "middle";
    g.lineWidth = 1;

    var i, c, x, y, w, h, ghost;
    // The Android viewer assigns its raster label budget to the visible
    // viewport first and uses any remaining budget in the capture margin.
    if (labelFlags) {
      for (i = 0; i < n; i++) {
        c = comps[i];
        compRect(c.bbox, k, kx, tx, ty, rc);
        x = rc.x; y = rc.y; w = rc.w; h = rc.h;
        if (x > cssW || y > cssH || x + w < 0 || y + h < 0) continue;
        ghost = (layerIdx >= 0 && c.layer !== layerIdx);
        if (!ghost && (w > h ? w : h) >= LABEL_MIN_PX) {
          labelFlags[i] = 1;
          if (--labelBudget === 0) break;
        }
      }
    }
    if (labelFlags && labelBudget > 0) {
      for (i = 0; i < n; i++) {
        c = comps[i];
        compRect(c.bbox, k, kx, tx, ty, rc);
        x = rc.x; y = rc.y; w = rc.w; h = rc.h;
        if (x <= cssW && y <= cssH && x + w >= 0 && y + h >= 0) continue;
        if (x > R || y > B || x + w < L || y + h < T) continue;
        ghost = (layerIdx >= 0 && c.layer !== layerIdx);
        if (!ghost && (w > h ? w : h) >= LABEL_MIN_PX) {
          labelFlags[i] = 1;
          if (--labelBudget === 0) break;
        }
      }
    }

    for (i = 0; i < n; i++) {
      c = comps[i];
      if (workspace && !onVisibleSide(c.layer)) continue;
      compRect(c.bbox, k, kx, tx, ty, rc);
      x = rc.x; y = rc.y; w = rc.w; h = rc.h;
      if (x > R || y > B || x + w < L || y + h < T) continue;
      var sizePx = w > h ? w : h;
      if (sizePx < 2.5) continue;
      ghost = (layerIdx >= 0 && c.layer !== layerIdx);
      var alpha = ghost ? GHOST_ALPHA : 1;
      if (dimming) alpha *= DIM_ALPHA;
      g.globalAlpha = alpha;
      var category = !ghost && colorComponents ? c.category : null;
      g.strokeStyle = ghost ? GHOST_OUTLINE
                     : category ? category.color : (c.layer === 1 ? BOTTOM_COLOR : TOP_COLOR);
      var ol = c.outline;
      if (ol && ol.length > 2 && sizePx > 6) {
        g.beginPath();
        g.moveTo(ol[0][0] * kx + tx, -ol[0][1] * k + ty);
        for (var j = 1; j < ol.length; j++) {
          g.lineTo(ol[j][0] * kx + tx, -ol[j][1] * k + ty);
        }
        g.closePath();
        g.stroke();
      } else {
        g.strokeRect(x, y, w, h);
      }
      // refdes label: only when the component exceeds the 18 px rule
      if (labelFlags && labelFlags[i]) {
        var fs = sizePx * 0.18;
        if (fs < 9) fs = 9;
        if (fs > 12) fs = 12;
        fs = fs | 0;
        if (fs !== lastFont) {
          g.font = "bold " + fs + "px Consolas, monospace";
          lastFont = fs;
        }
        g.fillStyle = category ? category.color : (c.layer === 1 ? LABEL_BOTTOM : LABEL_TOP);
        g.fillText(c.ref, x + w / 2, y + h / 2);
      }
    }
    g.globalAlpha = 1;
    g.textAlign = "left";
  }

  function testPointRadius(component, zoom) {
    return Math.max(1.05, Math.min(component.pitch * 0.23 * zoom, 5.7));
  }

  function drawSelection() {
    if (!sel || !board) return;
    var c = board.comps[sel.ci];
    if (!c) return;
    var k = view.k, kx = kxNow(), tx = view.tx, ty = view.ty;
    if (c.testPoint && c.pinCount) {
      var start = sel.pin >= 0 ? sel.pin : 0;
      var end = sel.pin >= 0 ? sel.pin + 1 : c.pinCount;
      var radius = Math.max(2.5, testPointRadius(c, k));
      ctx.save();
      ctx.fillStyle = TEST_POINT_PAD;
      ctx.strokeStyle = sel.pin >= 0 ? SELECTED_PIN_COLOR : SELECTED_OUTLINE;
      ctx.lineWidth = 1.5;
      for (var index = start; index < end; index++) {
        var pin = c.pins[index];
        var px = pin.x * kx + tx, py = -pin.y * k + ty;
        ctx.beginPath();
        ctx.arc(px, py, radius, 0, Math.PI * 2);
        ctx.fill();
        ctx.beginPath();
        ctx.arc(px, py, radius + 1.8, 0, Math.PI * 2);
        ctx.stroke();
      }
      ctx.restore();
      return;
    }
    var rc = compRect(c.bbox, k, kx, tx, ty, _rect);
    var x = rc.x, y = rc.y, w = rc.w, h = rc.h;
    ctx.strokeStyle = SELECTED_OUTLINE;
    ctx.lineWidth = 2;
    var ol = c.outline;
    if (ol && ol.length > 2) {
      ctx.beginPath();
      ctx.moveTo(ol[0][0] * kx + tx, -ol[0][1] * k + ty);
      for (var j = 1; j < ol.length; j++) {
        ctx.lineTo(ol[j][0] * kx + tx, -ol[j][1] * k + ty);
      }
      ctx.closePath();
      ctx.stroke();
    } else {
      ctx.strokeRect(x - 1, y - 1, w + 2, h + 2);
    }
    if (!workspace) {
      ctx.font = "bold 12px Consolas, monospace";
      ctx.fillStyle = LABEL_SELECTED;
      ctx.textAlign = "center";
      ctx.textBaseline = "bottom";
      ctx.fillText(c.ref, x + w / 2, y - 4);
      ctx.textAlign = "left";
      ctx.textBaseline = "middle";
    }
    // selected pin marker
    if (sel.pin >= 0 && sel.pin < c.pinCount) {
      var pi = c.pinStart + sel.pin;
      var sx = board.pinX[pi] * kx + tx, sy = -board.pinY[pi] * k + ty;
      var r = Math.max(3, Math.min(c.pitch * 0.32 * k, workspace ? 7 : 10));
      ctx.fillStyle = SELECTED_PIN_COLOR;
      ctx.beginPath();
      ctx.arc(sx, sy, r, 0, 6.2832);
      ctx.fill();
      ctx.strokeStyle = SELECTED_PIN_RING;
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.arc(sx, sy, r + 1.5, 0, 6.2832);
      ctx.stroke();
    }
    ctx.lineWidth = 1;
  }

  /* ------------------------------------------------------------------ *
   *  Hit-testing
   * ------------------------------------------------------------------ */
  function pointInPoly(wx, wy, poly) {
    var inside = false;
    for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      var xi = poly[i][0], yi = poly[i][1];
      var xj = poly[j][0], yj = poly[j][1];
      if ((yi > wy) !== (yj > wy) &&
          wx < (xj - xi) * (wy - yi) / (yj - yi) + xi) {
        inside = !inside;
      }
    }
    return inside;
  }

  // At a TOP/BOTTOM view, parts on the other layer are only ghosted, so a
  // tap prefers the visible layer (as the desktop's _find_component_at /
  // _find_any_pin_at do) and falls back to ghosts only when nothing on the
  // visible layer is hit. ALL and inner-layer views (every part is a ghost
  // there) take any layer.
  function hitTest(sx, sy) {
    var b = screenToBase(sx, sy);
    var wx = worldX(b.x), wy = worldY(b.y);
    if (layerIdx === 0 || layerIdx === 1) {
      return hitTestWorld(wx, wy, layerIdx) || (!workspace && hitTestWorld(wx, wy, -1));
    }
    return hitTestWorld(wx, wy, -1);
  }

  function pinIndexAtX(minX) {
    var px = board.pinX;
    var order = board.pinOrderX;
    var lo = 0, hi = order.length;
    while (lo < hi) {
      var mid = (lo + hi) >> 1;
      if (px[order[mid]] < minX) lo = mid + 1;
      else hi = mid;
    }
    return lo;
  }

  // Nearest pin within radW (world units) of (wx, wy), or -1.
  function nearestPin(wx, wy, radW, onlyLayer) {
    var bestPin = -1, bestD2 = radW * radW;
    var px = board.pinX, py = board.pinY;
    var order = board.pinOrderX;
    var maxX = wx + radW;
    var i;
    for (var oi = pinIndexAtX(wx - radW); oi < order.length; oi++) {
      i = order[oi];
      if (px[i] > maxX) break;
      if (onlyLayer >= 0 && board.comps[board.pinComp[i]].layer !== onlyLayer) continue;
      var dx = px[i] - wx, dy = py[i] - wy;
      var d2 = dx * dx + dy * dy;
      if (d2 < bestD2 || (bestPin >= 0 && d2 === bestD2 && i < bestPin)) {
        bestD2 = d2;
        bestPin = i;
      }
    }
    return bestPin;
  }

  function hitTestWorld(wx, wy, onlyLayer) {
    var radW = TAP_RADIUS_CSS / view.k;
    var bestPin = nearestPin(wx, wy, radW, onlyLayer);
    var i;
    if (bestPin >= 0) {
      var pci = board.pinComp[bestPin];
      var pc = board.comps[pci];
      // pins win only when their spacing is resolvable on screen
      var distance = Math.hypot(board.pinX[bestPin] - wx, board.pinY[bestPin] - wy) * view.k;
      var padHit = workspace && distance <= Math.min(TAP_RADIUS_CSS, Math.max(1, pc.pitch * view.k * 0.43));
      if (pc.pitch * view.k >= PIN_RESOLVE_PX || padHit) {
        return { ci: pci, pin: bestPin - pc.pinStart };
      }
    }

    // component bbox / outline containment, smallest area wins
    var bestCi = -1, bestArea = Infinity;
    var comps = board.comps;
    for (i = 0; i < comps.length; i++) {
      if (onlyLayer >= 0 && comps[i].layer !== onlyLayer) continue;
      var bb = comps[i].bbox;
      if (wx < bb[0] - radW || wx > bb[2] + radW ||
          wy < bb[1] - radW || wy > bb[3] + radW) continue;
      var inside;
      if (wx >= bb[0] && wx <= bb[2] && wy >= bb[1] && wy <= bb[3]) {
        inside = comps[i].outline && comps[i].outline.length > 2
          ? pointInPoly(wx, wy, comps[i].outline) ||
            // outline may be thin; accept bbox hit when poly misses narrowly
            ((bb[2] - bb[0]) * view.k < 30 && (bb[3] - bb[1]) * view.k < 30)
          : true;
      } else {
        // near-miss: only for small components (finger-friendly)
        inside = ((bb[2] - bb[0]) * view.k < 30 && (bb[3] - bb[1]) * view.k < 30);
      }
      if (inside) {
        var area = (bb[2] - bb[0]) * (bb[3] - bb[1]);
        if (area < bestArea) { bestArea = area; bestCi = i; }
      }
    }
    if (bestCi >= 0) {
      var pin = -1;
      if (!workspace && bestPin >= 0 && board.pinComp[bestPin] === bestCi) {
        pin = bestPin - comps[bestCi].pinStart;
      }
      return { ci: bestCi, pin: pin };
    }
    if (bestPin >= 0) {
      // not pin-resolvable, but the pin still identifies a component
      return { ci: board.pinComp[bestPin], pin: -1 };
    }
    return null;
  }

  /* ------------------------------------------------------------------ *
   *  Selection panel + net highlight
   * ------------------------------------------------------------------ */
  var MAX_PIN_ROWS = 1500;

  function netName(idx) {
    if (idx < 0 || !board || idx >= board.nets.length) return null;
    return board.nets[idx];
  }

  // tab: "net"  -> highlight the pin's net (no-op when it is already the
  //                highlighted net) and show the Net tab; falls back to
  //                "pins" when the pin has no net.
  //      "pins" -> show the Pins tab, leave the highlight alone.
  // Canvas taps pass "net" for a pin hit and "pins" for a body hit; Net-tab
  // row taps pass "net" so the Net list stays visible while jumping between
  // members; search and the dev hook pass "pins".
  function describeComponent(c) {
    var layer = board.layers[c.layer] || ("L" + c.layer);
    if (c.testPoint) return "Test point · " + layer;
    var category = colorComponents && c.category ? c.category.label + "  ·  " : "";
    return category + c.pinCount + " pin" + (c.pinCount === 1 ? "" : "s") +
      "  ·  " + layer + (c.rotation ? "  ·  " + c.rotation + "°" : "");
  }

  function selectComp(ci, pin, center, tab) {
    if (workspace) clearSearchFocus();
    sel = { ci: ci, pin: (pin == null ? -1 : pin) };
    var c = board.comps[ci];
    if (workspace && !showBothSides && c.layer !== layerIdx) reorient(function () { layerIdx = c.layer; });
    elPanelRef.textContent = c.ref;
    elPanelMeta.textContent = describeComponent(c);
    setPartInfo(c.props);
    lastPanel = { kind: "comp", ci: ci, pin: sel.pin };
    var pinNet = (sel.pin >= 0) ? board.pinNet[c.pinStart + sel.pin] : -1;
    var selectedPin = c.pins[sel.pin];
    var pinName = selectedPin ? String(selectedPin.name == null ? sel.pin + 1 : selectedPin.name) : null;
    var wantNet = (tab === "net" && pinNet >= 0);
    if (workspace || wantNet) {
      // The panel is rebuilt once below with the new highlight state.
      setHighlight(wantNet ? pinNet : -1, false);
    }
    if (workspace && pinName) {
      elPanelMeta.textContent = (c.testPoint ? "Test point" : "Pin " + pinName) +
        " · " + (netName(pinNet) || "Unconnected") + " · " + board.layers[c.layer];
    }
    if (workspace && wantNet && netSideFilter >= 0) netSideFilter = c.layer;
    buildPinRows(c);
    buildNetTab(hlNet);
    showTab(wantNet ? "net" : "pins");
    openPanel(!center);
    if (wantNet) revealSelectedNetRow();
    if (center) {
      var bb = c.bbox;
      var maxDim = Math.max(bb[2] - bb[0], bb[3] - bb[1], board.pitch * 2);
      var kTarget = Math.max(view.k, 120 / maxDim);
      if (sel.pin >= 0 && sel.pin < c.pinCount) {
        var pi = c.pinStart + sel.pin;
        centerOn(board.pinX[pi], board.pinY[pi], clampK(kTarget));
      } else {
        centerOn((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2, clampK(kTarget));
      }
    }
    if (workspace) updateFlyout();
    scheduleRender();
    if (wantNet) notifySelection("net", netName(pinNet), c.ref, pinName);
    else notifySelection("component", c.ref);
  }

  function buildPinRows(c) {
    elPanelPins.textContent = "";
    var frag = document.createDocumentFragment();
    var heading = document.createElement("div");
    heading.className = "bv-pinrow bv-pincolumns";
    [c.testPoint ? "Point" : "Pin", "Net"].forEach(function (label, index) {
      var column = document.createElement("span");
      column.className = index ? "bv-pinnet" : "bv-pinname";
      column.textContent = label;
      heading.appendChild(column);
    });
    frag.appendChild(heading);
    var nRows = Math.min(c.pinCount, MAX_PIN_ROWS);
    for (var i = 0; i < nRows; i++) {
      var pi = c.pinStart + i;
      var net = board.pinNet[pi];
      var row = document.createElement("div");
      row.className = "bv-pinrow";
      if (sel && sel.pin === i) row.className += " sel";
      if (net >= 0 && net === hlNet) row.className += " hl";
      row.dataset.pin = i;
      var name = document.createElement("span");
      name.className = "bv-pinname";
      name.textContent = c.testPoint ? "Test point" :
        (c.pins[i].name != null ? String(c.pins[i].name) : String(i + 1));
      var netEl = document.createElement("span");
      netEl.className = "bv-pinnet" + (net < 0 ? " none" : "");
      netEl.textContent = net >= 0 ? (netName(net) || ("net " + net)) : "—";
      row.appendChild(name);
      row.appendChild(netEl);
      frag.appendChild(row);
    }
    if (c.pinCount > nRows) {
      var more = document.createElement("div");
      more.className = "bv-pinrow";
      more.textContent = "… " + (c.pinCount - nRows) + " more pins";
      frag.appendChild(more);
    }
    elPanelPins.appendChild(frag);
  }

  /* ---- Net tab: every pin on the highlighted net, across all parts ---- */
  var MAX_NET_ROWS = 1500;
  var netSideFilter = -1;
  var netRowLimit = MAX_NET_ROWS;
  var activeTab = "pins";

  function showTab(name) {
    activeTab = name;
    if (elTabPins) elTabPins.classList.toggle("on", name === "pins");
    if (elTabNet)  elTabNet.classList.toggle("on", name === "net");
    if (elTabInfo) elTabInfo.classList.toggle("on", name === "info");
    elPanelPins.classList.toggle("hidden", name !== "pins");
    if (elPanelNet) elPanelNet.classList.toggle("hidden", name !== "net");
    if (elPanelInfo) elPanelInfo.classList.toggle("hidden", name !== "info");
  }

  /* ---- Info tab + header description: optional BOM metadata ---- */
  var INFO_LABELS = { description: "Description", part_number: "Part number" };

  function setPartInfo(props) {
    var keys = props ? Object.keys(props) : [];
    if (elPanelDesc) {
      var d = props && (props.description || props.part_number);
      elPanelDesc.textContent = d ? String(d) : "";
      elPanelDesc.classList.toggle("hidden", !d);
    }
    if (!elPanelInfo || !elTabInfo) return;
    elPanelInfo.textContent = "";
    elTabInfo.classList.toggle("hidden", keys.length === 0);
    if (!keys.length) {
      if (activeTab === "info") showTab("pins");
      return;
    }
    var frag = document.createDocumentFragment();
    for (var i = 0; i < keys.length; i++) {
      var row = document.createElement("div");
      row.className = "bv-inforow";
      var kk = document.createElement("span");
      kk.className = "bv-infokey";
      kk.textContent = INFO_LABELS[keys[i]] || keys[i].replace(/_/g, " ");
      var vv = document.createElement("span");
      vv.className = "bv-infoval";
      vv.textContent = String(props[keys[i]]);
      row.appendChild(kk); row.appendChild(vv);
      frag.appendChild(row);
    }
    elPanelInfo.appendChild(frag);
  }

  // Natural pin order, like app_common.pin_sort_key: numeric first, then
  // BGA-style alpha+digits(+suffix), then anything else lexicographically.
  function pinSortKey(name) {
    var n = String(name);
    if (/^[+-]?\d+$/.test(n)) return [0, "", parseInt(n, 10), ""];
    var m = /^([A-Z]+)(\d+)([A-Z]*)$/.exec(n.toUpperCase());
    if (m) return [1, m[1], parseInt(m[2], 10), m[3]];
    return [2, n, 0, ""];
  }
  function cmpKey(a, b) {
    for (var i = 0; i < 4; i++) {
      if (a[i] < b[i]) return -1;
      if (a[i] > b[i]) return 1;
    }
    return 0;
  }
  function netMembersSorted(net) {
    var src = board.pinsByNet[net] || [];
    var keyed = new Array(src.length);
    for (var i = 0; i < src.length; i++) {
      var pi = src[i], c = board.comps[board.pinComp[pi]];
      var p = c.pins[pi - c.pinStart];
      keyed[i] = { pi: pi, ref: String(c.ref),
        k: pinSortKey(p && p.name != null ? p.name : (pi - c.pinStart + 1)) };
    }
    keyed.sort(function (a, b) {
      if (a.ref !== b.ref) return a.ref < b.ref ? -1 : 1;
      return cmpKey(a.k, b.k) || (a.pi - b.pi);
    });
    var out = new Array(keyed.length);
    for (i = 0; i < keyed.length; i++) out[i] = keyed[i].pi;
    return out;
  }

  function buildNetTab(net) {
    if (!elPanelNet) return;
    elPanelNet.textContent = "";
    if (!board || net < 0) {
      var empty = document.createElement("div");
      empty.className = "bv-netempty";
      empty.textContent = "Tap a pin to show its net here.";
      elPanelNet.appendChild(empty);
      return;
    }
    // Desktop order: refdes, then natural pin order. Sorted copy so
    // board.pinsByNet stays in ingestion order.
    var members = netMembersSorted(net);
    // Distinct component runs give the part count (members are grouped by
    // ref after sorting) and the top/bottom pin split.
    var nParts = 0, lastCi = -1, nTopPins = 0, nBotPins = 0;
    for (var i = 0; i < members.length; i++) {
      var memberCi = board.pinComp[members[i]];
      if (memberCi !== lastCi) { nParts++; lastCi = memberCi; }
      var ml = board.comps[memberCi].layer;
      if (ml === 0) nTopPins++; else if (ml === 1) nBotPins++;
    }
    var frag = document.createDocumentFragment();
    var head = document.createElement("div");
    head.className = "bv-nethead";
    var summary = document.createElement("div");
    summary.className = "bv-netsummary";
    var hn = document.createElement("span");
    hn.className = "bv-netheadname";
    hn.textContent = "Net " + (netName(net) || String(net));
    var hm = document.createElement("span");
    hm.className = "bv-netheadmeta";
    hm.textContent = members.length + " connected " + (members.length === 1 ? "pin" : "pins") +
      " on " + nParts + (nParts === 1 ? " component" : " components") +
      " · " + nTopPins + " top / " + nBotPins + " bottom";
    summary.appendChild(hn); summary.appendChild(hm);
    head.appendChild(summary);
    if (workspace) {
      var filters = document.createElement("div");
      filters.className = "bv-netfilters";
      filters.setAttribute("role", "group");
      filters.setAttribute("aria-label", "Filter connected pins by side");
      ["All Pins", "Top (" + nTopPins + ")", "Bottom (" + nBotPins + ")"].forEach(function (title, index) {
        var filter = document.createElement("button");
        filter.type = "button";
        filter.textContent = title;
        filter.setAttribute("aria-pressed", String(netSideFilter === index - 1));
        filter.disabled = (index === 1 && !nTopPins) || (index === 2 && !nBotPins);
        filter.addEventListener("click", function () {
          netSideFilter = index - 1;
          netRowLimit = MAX_NET_ROWS;
          buildNetTab(net);
          document.getElementById("bv-panel-body").scrollTop = 0;
          elPanelNet.querySelectorAll(".bv-netfilters button")[index].focus({ preventScroll: true });
        });
        filters.appendChild(filter);
      });
      head.appendChild(filters);
      if (netSideFilter >= 0) {
        members = members.filter(function (pi) { return board.comps[board.pinComp[pi]].layer === netSideFilter; });
      }
    } else {
      var hint = document.createElement("p");
      hint.className = "bv-nethelp";
      hint.textContent = "Pins on this net are electrically connected. Tap a row to find that pin.";
      head.appendChild(hint);
    }
    var columns = document.createElement("div");
    columns.className = "bv-netcolumns";
    ["Component", "Pin", "Board side"].forEach(function (label) {
      var column = document.createElement("span");
      column.textContent = label;
      columns.appendChild(column);
    });
    head.appendChild(columns);
    frag.appendChild(head);
    var nRows = Math.min(members.length, workspace ? netRowLimit : MAX_NET_ROWS);
    function netRow(pi) {
      var ci = board.pinComp[pi];
      var c = board.comps[ci];
      var local = pi - c.pinStart;
      var pname = (c.pins[local] && c.pins[local].name != null)
        ? String(c.pins[local].name) : String(local + 1);
      var row = document.createElement("button");
      row.type = "button";
      row.className = "bv-netrow";
      if (sel && sel.ci === ci && sel.pin === local) {
        row.className += " sel";
        row.setAttribute("aria-current", "true");
      }
      row.dataset.ci = ci;
      row.dataset.pin = local;
      var rr = document.createElement("span");
      rr.className = "bv-netref";
      rr.textContent = c.ref;
      var rp = document.createElement("span");
      rp.className = "bv-netpin";
      rp.textContent = c.testPoint ? "" : pname;
      var rl = document.createElement("span");
      rl.className = "bv-netlayer " + (c.layer === 1 ? "bot" : "top");
      rl.textContent = c.layer === 1 ? "Bottom" : (c.layer === 0 ? "Top" : "Unknown");
      row.setAttribute("aria-label", c.ref + (c.testPoint ? ", test point" : ", pin " + pname) +
        ", " + rl.textContent + " side");
      row.appendChild(rr); row.appendChild(rp); row.appendChild(rl);
      var dev = c.device ? String(c.device) : "";
      var shp = c.shape && !String(c.shape).startsWith("_") ? String(c.shape) : "";
      if (dev || shp) {
        var sub = document.createElement("span");
        sub.className = "bv-netsub";
        if (dev) {
          var sd = document.createElement("span");
          sd.className = "bv-netdev";
          sd.textContent = "Device " + dev;
          sub.appendChild(sd);
        }
        if (shp) {
          var ss = document.createElement("span");
          ss.className = "bv-netshape";
          ss.textContent = "Footprint " + shp;
          sub.appendChild(ss);
        }
        row.appendChild(sub);
      }
      return row;
    }
    function moreRow(count) {
      var more = document.createElement(workspace ? "button" : "div");
      more.className = "bv-netrow more";
      more.textContent = workspace ? "Show more pins (" + count + ")" : count + " additional pins in this net";
      if (workspace) {
        more.type = "button";
        more.addEventListener("click", function () {
          var scroller = document.getElementById("bv-panel-body");
          var position = scroller.scrollTop;
          netRowLimit += MAX_NET_ROWS;
          buildNetTab(net);
          scroller.scrollTop = position;
        });
      }
      return more;
    }
    for (i = 0; i < nRows; i++) frag.appendChild(netRow(members[i]));
    if (members.length > nRows) {
      // On a huge net (GND) the selected member may sit past the row cap:
      // still render it, in sequence, so the .sel row exists and can be
      // scrolled into view.
      var selIdx = -1;
      if (sel && sel.pin >= 0) {
        selIdx = members.indexOf(board.comps[sel.ci].pinStart + sel.pin);
      }
      if (selIdx >= nRows) {
        if (selIdx > nRows) frag.appendChild(moreRow(selIdx - nRows));
        frag.appendChild(netRow(members[selIdx]));
        if (selIdx + 1 < members.length) frag.appendChild(moreRow(members.length - selIdx - 1));
      } else {
        frag.appendChild(moreRow(members.length - nRows));
      }
    }
    elPanelNet.appendChild(frag);
  }

  function revealSelectedNetRow() {
    var row = elPanelNet.querySelector(".bv-netrow.sel");
    if (!row) return;
    var scroller = document.getElementById("bv-panel-body");
    var area = scroller.getBoundingClientRect();
    var firstVisible = area.top + elPanelNet.querySelector(".bv-nethead").offsetHeight;
    var bounds = row.getBoundingClientRect();
    if (bounds.top < firstVisible) scroller.scrollTop += bounds.top - firstVisible;
    else if (bounds.bottom > area.bottom) scroller.scrollTop += bounds.bottom - area.bottom;
  }

  if (elTabPins) elTabPins.addEventListener("click", function () { showTab("pins"); });
  if (elTabNet)  elTabNet.addEventListener("click", function () { showTab("net"); });
  if (elTabInfo) elTabInfo.addEventListener("click", function () { showTab("info"); });

  if (elPanelNet) elPanelNet.addEventListener("click", function (e) {
    var row = e.target.closest ? e.target.closest(".bv-netrow") : null;
    if (!row || row.dataset.ci == null) return;
    // Jump to the member but stay on the Net tab (hlNet is unchanged).
    selectComp(row.dataset.ci | 0, row.dataset.pin | 0, true, "net");
  });

  elPanelPins.addEventListener("click", function (e) {
    var row = e.target.closest ? e.target.closest(".bv-pinrow") : null;
    if (!row || row.dataset.pin == null || !sel) return;
    var i = row.dataset.pin | 0;
    var c = board.comps[sel.ci];
    if (workspace) {
      selectComp(sel.ci, i, false, "net");
      return;
    }
    sel.pin = i;
    var net = board.pinNet[c.pinStart + i];
    if (net >= 0) {
      var willHl = (net !== hlNet);
      setHighlight(willHl ? net : -1);   // tap again to clear
      showTab(willHl ? "net" : "pins");
    } else {
      buildPinRows(c);
    }
    scheduleRender();
  });

  document.getElementById("bv-panel-close").addEventListener("click", function (e) {
    e.stopPropagation();
    sel = null;
    closePanel();
    scheduleRender();
  });

  // Last thing the panel showed, so a closed panel can be brought back
  // from the reopen pill: {kind:"comp", ci, pin} | {kind:"net", net}.
  var lastPanel = null;

  // keepMin: a minimized panel stays minimized when the selection changes
  // underneath it (tapping parts while looking around); only the header
  // strip updates. Opening from closed always shows the full panel.
  function openPanel(keepMin) {
    if (!(keepMin && elPanel.classList.contains("open"))) setPanelMin(false);
    elPanel.classList.add("open");
    syncBoardViewport();
    if (elReopen) elReopen.classList.add("hidden");
  }

  function closePanel() {
    if (workspace) {
      clearSearchFocus();
      setHighlight(-1, false);
      updateFlyout();
    }
    elPanel.classList.remove("open");
    elPanel.classList.remove("min");
    syncBoardViewport();
    updateReopen();
  }

  function setPanelMin(on) {
    elPanel.classList.toggle("min", on);
    if (btnPanelMin) {
      btnPanelMin.title = on ? "Expand" : "Minimize";
      btnPanelMin.setAttribute("aria-label", on ? "Expand panel" : "Minimize panel");
    }
    syncBoardViewport();
  }

  function updateReopen() {
    if (!elReopen) return;
    var name = null;
    if (board && lastPanel) {
      if (lastPanel.kind === "comp" && board.comps[lastPanel.ci]) {
        name = board.comps[lastPanel.ci].ref;
      } else if (lastPanel.kind === "net") {
        name = netName(lastPanel.net);
      }
    }
    if (name == null || elPanel.classList.contains("open")) {
      elReopen.classList.add("hidden");
      return;
    }
    elReopenName.textContent = String(name);
    elReopen.classList.remove("hidden");
  }

  function reopenPanel() {
    if (!board || !lastPanel) return;
    if (lastPanel.kind === "comp" && board.comps[lastPanel.ci]) {
      selectComp(lastPanel.ci, lastPanel.pin, false, lastPanel.pin >= 0 ? "net" : "pins");
    } else if (lastPanel.kind === "net" && netName(lastPanel.net) != null) {
      setHighlight(lastPanel.net, false);
      openNetPanel(lastPanel.net);
    }
  }

  // Minimize: the chevron, or a tap anywhere on the header strip, folds
  // the panel down to that strip (board stays visible) and back.
  if (btnPanelMin) btnPanelMin.addEventListener("click", function (e) {
    e.stopPropagation();
    setPanelMin(!elPanel.classList.contains("min"));
  });
  if (elPanelHead) elPanelHead.addEventListener("click", function () {
    if (elPanel.classList.contains("open")) {
      setPanelMin(!elPanel.classList.contains("min"));
    }
  });
  if (elReopen) elReopen.addEventListener("click", reopenPanel);

  // Open the panel as a pure net view (no component selected) — used by net
  // search so the Net tab shows the net's members straight away.
  function openNetPanel(net) {
    if (workspace) clearSearchFocus();
    sel = null;
    lastPanel = { kind: "net", net: net };
    setPartInfo(null);
    elPanelRef.textContent = netName(net) || ("net " + net);
    elPanelMeta.textContent = "net";
    elPanelPins.textContent = "";
    var hint = document.createElement("div");
    hint.className = "bv-netempty";
    hint.textContent = "Tap a component to list its pins.";
    elPanelPins.appendChild(hint);
    buildNetTab(net);
    showTab("net");
    openPanel();
    if (workspace) updateFlyout();
    scheduleRender();
    notifySelection("net", netName(net));
  }

  function setHighlight(net, refreshPanel) {
    if (net === hlNet) return;
    hlNet = net;
    if (workspace) {
      netSideFilter = -1;
      netRowLimit = MAX_NET_ROWS;
      netOutlineParts = net < 0 ? [] : Array.from(new Set(
        (board.pinsByNet[net] || []).map(function (pi) { return board.pinComp[pi]; })));
    }
    updateChip();
    if (refreshPanel !== false) {
      if (sel) buildPinRows(board.comps[sel.ci]);
      buildNetTab(hlNet);
    }
    needRaster = true;
    scheduleRender();
  }

  function updateChip() {
    if (!workspace && hlNet >= 0 && board) {
      elChipName.textContent = netName(hlNet) || ("net " + hlNet);
      elChip.classList.remove("hidden");
    } else {
      elChip.classList.add("hidden");
    }
  }

  document.getElementById("bv-netchip-clear").addEventListener("click", function () {
    setHighlight(-1);
  });

  function centerNet(net) {
    var minx = Infinity, miny = Infinity, maxx = -Infinity, maxy = -Infinity;
    var pinMembers = board.pinsByNet[net];
    if (workspace && !showBothSides && pinMembers && pinMembers.length &&
        !pinMembers.some(function (pin) { return board.comps[board.pinComp[pin]].layer === layerIdx; })) {
      reorient(function () { layerIdx = board.comps[board.pinComp[pinMembers[0]]].layer; });
    }
    for (var mi = 0; pinMembers && mi < pinMembers.length; mi++) {
      var i = pinMembers[mi];
      if (workspace && !onVisibleSide(board.comps[board.pinComp[i]].layer)) continue;
      var x = board.pinX[i], y = board.pinY[i];
      if (x < minx) minx = x;
      if (y < miny) miny = y;
      if (x > maxx) maxx = x;
      if (y > maxy) maxy = y;
    }
    if (traces) {
      var segMembers = traces.segmentsByNet[net];
      for (mi = 0; segMembers && mi < segMembers.length; mi++) {
        i = segMembers[mi];
        if (workspace && !onVisibleSide(traces.layer[i])) continue;
        if (traces.x1[i] < minx) minx = traces.x1[i];
        if (traces.y1[i] < miny) miny = traces.y1[i];
        if (traces.x1[i] > maxx) maxx = traces.x1[i];
        if (traces.y1[i] > maxy) maxy = traces.y1[i];
        if (traces.x2[i] < minx) minx = traces.x2[i];
        if (traces.y2[i] < miny) miny = traces.y2[i];
        if (traces.x2[i] > maxx) maxx = traces.x2[i];
        if (traces.y2[i] > maxy) maxy = traces.y2[i];
      }
    }
    if (!isFinite(minx)) return;
    var bw = maxx - minx, bh = maxy - miny;
    var k = view.k;
    if (bw > 1e-9 || bh > 1e-9) {
      var width = boardViewport ? boardViewport.right - boardViewport.left : cssW;
      var height = boardViewport ? boardViewport.bottom - boardViewport.top : cssH;
      var ac = Math.abs(Math.cos(view.rot)), as = Math.abs(Math.sin(view.rot));
      k = clampK(Math.min(width / Math.max(bw * ac + bh * as, 1e-9),
                          height / Math.max(bw * as + bh * ac, 1e-9)) * 0.6);
      if (k > view.k && view.k * Math.max(bw, bh) > 80) k = view.k; // already visible
    }
    centerOn((minx + maxx) / 2, (miny + maxy) / 2, k);
  }

  /* ------------------------------------------------------------------ *
   *  Pointer input: pan / pinch / tap / double-tap
   * ------------------------------------------------------------------ */
  var pointers = new Map();
  var gesture = null;            // {type:'pan'|'pinch', ...}
  var lastTapT = 0, lastTapX = 0, lastTapY = 0;

  function endGestureSoon() {
    gestureActive = false;
    clearTimeout(settleTimer);
    settleTimer = setTimeout(function () {
      needRaster = true;
      scheduleRender();
    }, SETTLE_MS);
  }

  canvas.addEventListener("pointerdown", function (e) {
    e.preventDefault();
    try { canvas.setPointerCapture(e.pointerId); } catch (err) { /* ok */ }
    pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
    clearTimeout(settleTimer);
    if (pointers.size === 1) {
      gesture = {
        type: "pan", id: e.pointerId,
        sx: e.clientX, sy: e.clientY,
        tx0: view.tx, ty0: view.ty,
        moved: false, t0: performance.now()
      };
    } else if (pointers.size === 2) {
      var pts = [];
      pointers.forEach(function (p) { pts.push(p); });
      var cx = (pts[0].x + pts[1].x) / 2, cy = (pts[0].y + pts[1].y) / 2;
      var d0 = Math.hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y) || 1;
      var a0 = Math.atan2(pts[1].y - pts[0].y, pts[1].x - pts[0].x);
      var bc = screenToBase(cx, cy);
      gesture = {
        type: "pinch",
        wfx: worldX(bc.x), wfy: worldY(bc.y),   // world point under the centroid
        k0: view.k, d0: d0, a0: a0, rot0: view.rot, rotOn: false
      };
      gestureActive = true;
    }
  });

  canvas.addEventListener("pointermove", function (e) {
    var p = pointers.get(e.pointerId);
    if (!p) return;
    p.x = e.clientX;
    p.y = e.clientY;
    if (!gesture || !board) return;
    if (gesture.type === "pinch" && pointers.size >= 2) {
      var pts = [];
      pointers.forEach(function (q) { pts.push(q); });
      var cx = (pts[0].x + pts[1].x) / 2, cy = (pts[0].y + pts[1].y) / 2;
      var d = Math.hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y) || 1;
      var a = Math.atan2(pts[1].y - pts[0].y, pts[1].x - pts[0].x);
      var k2 = clampK(gesture.k0 * d / gesture.d0);
      // twist -> rotation, with a small dead-zone so a plain pinch-zoom
      // doesn't accidentally spin the board.
      var dAng = a - gesture.a0;
      while (dAng > Math.PI) dAng -= 2 * Math.PI;
      while (dAng < -Math.PI) dAng += 2 * Math.PI;
      if (!gesture.rotOn && Math.abs(dAng) > 0.14) gesture.rotOn = true;
      var rot2 = gesture.rotOn ? gesture.rot0 + dAng : gesture.rot0;
      if (workspace && snapRotation && gesture.rotOn) {
        var quarterTurn = Math.PI / 2;
        rot2 = Math.round(rot2 / quarterTurn) * quarterTurn;
        if (rot2 !== view.rot) needRaster = true;
      }
      view.k = k2;
      view.rot = rot2;
      // keep the world point under the centroid fixed under the new transform
      var ub = rotAboutCenter(cx, cy, -rot2);
      view.tx = ub.x - gesture.wfx * kxNow();
      view.ty = ub.y + gesture.wfy * k2;
      scheduleRender();
    } else if (gesture.type === "pan" && e.pointerId === gesture.id) {
      var dx = e.clientX - gesture.sx, dy = e.clientY - gesture.sy;
      if (!gesture.moved && dx * dx + dy * dy > 64) {
        gesture.moved = true;
        gestureActive = true;
      }
      if (gesture.moved) {
        // a screen drag maps to a base-space pan once rotation is undone
        var pd = rotVec(dx, dy, -view.rot);
        view.tx = gesture.tx0 + pd.x;
        view.ty = gesture.ty0 + pd.y;
        scheduleRender();
      }
    }
  });

  function pointerEnd(e) {
    if (!pointers.has(e.pointerId)) return;
    pointers.delete(e.pointerId);
    if (gesture && gesture.type === "pinch") {
      if (pointers.size === 1) {
        // continue as a pan with the remaining finger
        var rem = null, remId = -1;
        pointers.forEach(function (p, id) { rem = p; remId = id; });
        gesture = {
          type: "pan", id: remId,
          sx: rem.x, sy: rem.y,
          tx0: view.tx, ty0: view.ty,
          moved: true, t0: performance.now()
        };
        return;
      }
    } else if (gesture && gesture.type === "pan" && e.pointerId === gesture.id) {
      var wasTap = !gesture.moved &&
                   (performance.now() - gesture.t0) < 400 &&
                   e.type !== "pointercancel";
      if (wasTap) handleTap(e.clientX, e.clientY);
    }
    if (pointers.size === 0) {
      gesture = null;
      if (gestureActive) endGestureSoon();
    }
  }
  canvas.addEventListener("pointerup", pointerEnd);
  canvas.addEventListener("pointercancel", pointerEnd);

  function handleTap(x, y) {
    if (!board) return;
    // Measure mode owns single taps. No double-tap zoom here: two quick
    // taps on neighbouring pins are a pitch measurement, not a zoom.
    if (measureMode) { measureTap(x, y); return; }
    var now = performance.now();
    var dx = x - lastTapX, dy = y - lastTapY;
    if (now - lastTapT < 320 && dx * dx + dy * dy < 1600) {
      // double-tap: zoom 2x toward the tap point
      lastTapT = 0;
      applyZoomAt(x, y, 2);
      needRaster = true;
      clearTimeout(settleTimer);
      settleTimer = setTimeout(function () { scheduleRender(); }, SETTLE_MS);
      return;
    }
    lastTapT = now;
    lastTapX = x;
    lastTapY = y;
    var hit = hitTest(x, y);
    if (hit) {
      // pin tap -> Net tab (highlighting its net); body tap -> Pins tab
      selectComp(hit.ci, hit.pin, false, hit.pin >= 0 ? "net" : "pins");
    } else if (!elPanel.classList.contains("min")) {
      // A minimized panel survives taps on empty board (the user folded
      // it to look around); an expanded one closes as before.
      sel = null;
      closePanel();
      scheduleRender();
    }
  }

  // wheel zoom for desktop testing
  canvas.addEventListener("wheel", function (e) {
    e.preventDefault();
    if (!board) return;
    var dy = e.deltaY;
    if (e.deltaMode === 1) dy *= 16;
    applyZoomAt(e.clientX, e.clientY, Math.exp(-dy * 0.0015));
    gestureActive = true;
    clearTimeout(wheelTimer);
    wheelTimer = setTimeout(function () {
      gestureActive = false;
      needRaster = true;
      scheduleRender();
    }, SETTLE_MS);
  }, { passive: false });

  /* ------------------------------------------------------------------ *
   *  Toolbar
   * ------------------------------------------------------------------ */
  btnOpen.addEventListener("click", function () {
    if (hasAndroid && window.Android.openFilePicker) {
      window.Android.openFilePicker();
    } else {
      elDevFile.click();
    }
  });

  if (btnOpenDir) {
    if (hasAndroid && window.Android.openFolderPicker) {
      btnOpenDir.addEventListener("click", function () {
        window.Android.openFolderPicker();
      });
    } else {
      // Folder-shaped boards (eM-Test .asc sets) are opened via the SAF
      // tree picker on Android; the desktop dev harness loads exported
      // JSON instead, so the button has no meaning there.
      btnOpenDir.style.display = "none";
    }
  }

  btnFit.addEventListener("click", function () {
    fitView();
  });

  if (btnMeasure) btnMeasure.addEventListener("click", function () {
    if (!board) return;
    setMeasureMode(!measureMode);
  });
  // Hardware keyboards (Chromebooks, tablets with keyboards, the dev
  // harness): Escape leaves measure mode, as on the desktop.
  document.addEventListener("keydown", function (e) {
    if (e.key === "Escape" && measureMode && document.activeElement !== elSearch) {
      setMeasureMode(false);
    }
  });

  function rotateBy(delta) {
    if (!board) return;
    view.rot += delta;
    if (view.rot > Math.PI) view.rot -= 2 * Math.PI;
    else if (view.rot < -Math.PI) view.rot += 2 * Math.PI;
    needRaster = true;
    scheduleRender();
  }
  if (btnRotL) btnRotL.addEventListener("click", function () { rotateBy(-Math.PI / 2); });
  if (btnRotR) btnRotR.addEventListener("click", function () { rotateBy(Math.PI / 2); });

  if (btnKeys) {
    if (hasAndroid && window.Android.openKeyManager) {
      btnKeys.addEventListener("click", function () {
        window.Android.openKeyManager();
      });
    } else {
      // Key storage is an Android-shell feature; no equivalent in the
      // desktop dev harness.
      btnKeys.style.display = "none";
    }
  }

  /* ------------------------------------------------------------------ *
   *  About: version, copyright, LGPL, repo + issue links
   * ------------------------------------------------------------------ */
  // Keep in sync with src/app_info.py (tests/test_app_info.py checks).
  var APP_NAME = "Thermetery Boardview";
  var APP_COPYRIGHT = "Copyright \u00A9 2026 Thermetery Technology LLC";
  var REPO_URL = "https://github.com/Thermetery-Technology-LLC/thermetery-boardview";
  var elAbout = document.getElementById("bv-about");
  var btnAbout = document.getElementById("bv-btn-about");

  // The shell supplies the build it is running as a JSON string:
  // {version, build, platform, os}, with optional product name and repoURL.
  // The dev harness and older shells without appInfo() show "dev build".
  function appInfo() {
    var info = null;
    try {
      if (hasAndroid && typeof window.Android.appInfo === "function") {
        info = JSON.parse(window.Android.appInfo());
      }
    } catch (e) { alog("appInfo: " + e); }
    return info || {};
  }

  var aboutInfo = appInfo();
  var aboutName = aboutInfo.name || APP_NAME;
  var aboutRepo = aboutInfo.repoURL || REPO_URL;
  var ISSUES_NEW_URL = aboutRepo + "/issues/new";
  var LICENSE_URL = aboutRepo + "/blob/main/LICENSE";
  document.title = aboutName;
  if (elAbout) document.getElementById("bv-about-title").textContent = aboutName;

  function versionLine(info) {
    if (!info.version) return "dev build";
    var s = "Version " + info.version;
    if (info.build) s += " (build " + info.build + ")";
    if (info.platform) s += "  \u00B7  " + info.platform;
    return s;
  }

  // Links leave the app: through the shell (system browser) when there is
  // one, else a new tab. Each shell permits links under its project repo.
  function openExternal(url) {
    if (hasAndroid && typeof window.Android.openUrl === "function") {
      window.Android.openUrl(url);
    } else {
      window.open(url, "_blank", "noopener");
    }
  }

  // GitHub's new-issue page, pre-filled with what a bug report needs and
  // the reporter cannot easily look up themselves.
  function issueUrl() {
    var lines = [
      "**App:** " + aboutName + " " + versionLine(aboutInfo).replace(/^Version /, ""),
      "**Device / OS:** " + (aboutInfo.os || navigator.userAgent),
    ];
    if (board && board.meta && board.meta.format) {
      lines.push("**Board format:** " + board.meta.format);
    }
    lines.push("", "**What happened:**", "", "",
               "**What you expected:**", "", "",
               "**Steps / screenshots:**", "");
    return ISSUES_NEW_URL + "?body=" + encodeURIComponent(lines.join("\n"));
  }

  function openAbout() {
    if (!elAbout) return;
    document.getElementById("bv-about-version").textContent = versionLine(aboutInfo);
    document.getElementById("bv-about-copyright").textContent =
      APP_COPYRIGHT + ". Licensed under the GNU LGPL v3.0 or later.";
    elAbout.classList.remove("hidden");
  }

  function closeAbout() {
    if (elAbout) elAbout.classList.add("hidden");
  }

  if (btnAbout && elAbout) {
    btnAbout.addEventListener("click", openAbout);
    document.getElementById("bv-about-close").addEventListener("click", closeAbout);
    // Tap on the dimmed backdrop (outside the card) closes.
    elAbout.addEventListener("click", function (e) {
      if (e.target === elAbout) closeAbout();
    });
    document.getElementById("bv-about-report").addEventListener("click", function () {
      openExternal(issueUrl());
    });
    document.getElementById("bv-about-repo").addEventListener("click", function () {
      openExternal(aboutRepo);
    });
    document.getElementById("bv-about-license").addEventListener("click", function () {
      openExternal(LICENSE_URL);
    });
    var btnThird = document.getElementById("bv-about-thirdparty");
    if (hasAndroid && typeof window.Android.openLicenses === "function") {
      btnThird.classList.remove("hidden");
      btnThird.addEventListener("click", function () { window.Android.openLicenses(); });
    }
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape") closeAbout();
    });
  }

  btnLayer.addEventListener("click", function () {
    if (!board) return;
    // Cycling into/out of BOTTOM (index 1) flips the effective mirror, so
    // go through reorient() to keep the centre world point in place.
    reorient(function () {
      layerIdx = (layerIdx + 2) % (board.layers.length + 1) - 1;  // -1,0,1,...,n-1,-1
    });
  });

  btnFlip.addEventListener("click", function () {
    if (!board) return;
    if (showBothSides) {
      rotateBothSides();
      return;
    }
    sel = null;
    lastPanel = null;
    closePanel();
    reorient(function () { layerIdx = layerIdx === 0 ? 1 : 0; });
  });

  if (btnMirror) btnMirror.addEventListener("click", function () {
    if (!board) return;
    reorient(function () { userMirror = !userMirror; });
  });

  btnTraces.addEventListener("click", function () {
    if (!board) return;
    if (!tracesLoaded) {
      if (board.meta && board.meta.traces_available === false) {
        showToast("No trace data available in this file");
        return;
      }
      if (tracesPending) return;
      if (hasAndroid && window.Android.loadTraces) {
        tracesPending = true;
        setStatus("Loading traces…");
        window.Android.loadTraces();
      } else {
        showToast("No trace data loaded (drop a traces JSON)");
      }
      return;
    }
    showTraces = !showTraces;
    updateButtons();
    needRaster = true;
    scheduleRender();
  });

  function updateButtons() {
    if (workspace) {
      btnFlip.disabled = !board;
      document.getElementById("bv-map-toggle").disabled = !board;
      var bothButton = document.getElementById("bv-both-sides");
      bothButton.disabled = !board;
      bothButton.classList.toggle("on", showBothSides);
      bothButton.setAttribute("aria-pressed", String(showBothSides));
      var side = showBothSides ? "Both" : (layerIdx === 1 ? "Bottom" : "Top");
      flipSide.textContent = side;
      btnFlip.title = showBothSides ? "Rotate both sides 180° in place" : "Flip the board";
      btnFlip.classList.toggle("on", showBothSides && dualSidesRotated);
      btnFlip.setAttribute("aria-label", showBothSides ? btnFlip.title :
        "Flip board. " + side.toUpperCase() + " side shown");
    }
    if (layerIdx < 0) {
      btnLayer.textContent = "ALL";
      btnLayer.classList.remove("on");
    } else {
      var name = board ? String(board.layers[layerIdx]) : "?";
      btnLayer.textContent = name.length > 7 ? name.slice(0, 7) : name;
      btnLayer.classList.add("on");
    }
    btnTraces.classList.toggle("on", showTraces);
    if (btnMeasure) btnMeasure.classList.toggle("on", measureMode);
    // Layer and traces state both feed the status line ("TOP (ratsnest)").
    updateStatus();
    if (btnMirror) {
      // .on reflects the EFFECTIVE mirror (BOTTOM auto-mirror XOR user toggle)
      var mir = isMirrored();
      btnMirror.classList.toggle("on", mir);
      btnMirror.title = (layerIdx === 1)
        ? (userMirror ? "BOTTOM un-mirrored by you — tap to show it flipped again"
                      : "BOTTOM is shown mirrored (as if the board were flipped over) — tap to un-mirror")
        : (userMirror ? "View mirrored — tap to restore"
                      : "Mirror the view horizontally (BOTTOM auto-mirrors)");
    }
    reportToolbarState();
  }

  /* ------------------------------------------------------------------ *
   *  Search (prefix autocomplete over refdes + nets, in-page list)
   * ------------------------------------------------------------------ */
  var searchIndex = [];   // {key, label, type:'comp'|'net', idx}
  var searchHighlights = new Map();
  var focusedSearch = null;
  var nextHighlightColor = 0;
  var highlightColors = ["#29ccea", "#fb75bc", "#ffae44", "#80dd5b", "#ab9aff", "#f47969"];

  function resetSearchHighlights() {
    searchHighlights.clear();
    elSearchHighlights.textContent = "";
    focusedSearch = null;
    nextHighlightColor = 0;
    if (workspace) clearSearch();
    renderSearchHighlights();
  }

  function clearSearchFocus() {
    if (!focusedSearch) return;
    focusedSearch.row.removeAttribute("data-current");
    focusedSearch.target.removeAttribute("aria-current");
    focusedSearch = null;
  }

  function renderSearchHighlights() {
    elSearchHighlights.classList.toggle("hidden", !searchHighlights.size);
    syncToolbarBounds();
    syncBoardViewport();
    scheduleRender();
  }

  function pinSearchEntry(entry) {
    var highlight = searchHighlights.get(entry);
    if (!highlight) {
      var color = highlightColors[nextHighlightColor++ % highlightColors.length];
      var row = document.createElement("div");
      row.className = "bv-search-highlight";
      row.style.setProperty("--highlight-color", color);
      var target = document.createElement("button");
      target.type = "button";
      target.className = "bv-highlight-target";
      target.textContent = entry.label;
      target.setAttribute("aria-label", "Find " + entry.label + (entry.type === "net" ? " net" : " component"));
      target.addEventListener("click", function () { activateEntry(entry, false); });
      var remove = document.createElement("button");
      remove.type = "button";
      remove.className = "bv-highlight-remove";
      remove.textContent = "×";
      remove.setAttribute("aria-label", "Remove highlight for " + entry.label);
      remove.addEventListener("click", function () {
        if (focusedSearch === highlight) {
          sel = null;
          lastPanel = null;
          closePanel();
        }
        searchHighlights.delete(entry);
        row.remove();
        renderSearchHighlights();
      });
      row.append(target, remove);
      elSearchHighlights.append(row);
      highlight = { color: color, row: row, target: target };
      searchHighlights.set(entry, highlight);
      renderSearchHighlights();
    }
    return highlight;
  }

  function clearSearch() {
    elSearch.value = "";
    elSearchClear.classList.add("hidden");
    hideSuggest();
  }

  function rebuildSearchIndex() {
    searchIndex.length = 0;
    if (!board) return;
    for (var i = 0; i < board.comps.length; i++) {
      var ref = board.comps[i].ref;
      if (ref) searchIndex.push({ key: String(ref).toLowerCase(),
                                  label: String(ref), type: "comp", idx: i });
    }
    for (i = 0; i < board.nets.length; i++) {
      var nm = board.nets[i];
      if (nm) searchIndex.push({ key: String(nm).toLowerCase(),
                                 label: String(nm), type: "net", idx: i });
    }
  }

  // The suggestions are plain DOM rows rather than a <datalist>: the
  // WebView's native datalist popup lost its background intermittently
  // (rows rendered over a see-through popup while the canvas repainted).
  var SUGGEST_MAX = 50;

  function hideSuggest() {
    elSuggest.classList.add("hidden");
    elSuggest.textContent = "";
    elSearch.setAttribute("aria-expanded", "false");
  }

  function renderSuggest() {
    var raw = elSearch.value.trim();
    elSearchClear.classList.toggle("hidden", !elSearch.value);
    var v = raw.toLowerCase();
    elSuggest.textContent = "";
    if (!v || !board) { hideSuggest(); return; }
    var frag = document.createDocumentFragment();
    var count = 0, more = 0;
    for (var i = 0; i < searchIndex.length; i++) {
      var ent = searchIndex[i];
      if (ent.key.lastIndexOf(v, 0) !== 0) continue;     // startsWith
      if (count >= SUGGEST_MAX) { more++; continue; }
      var row = document.createElement("div");
      row.className = "bv-sugrow";
      row.setAttribute("role", "option");
      row.dataset.i = i;
      var nm = document.createElement("span");
      nm.className = "bv-sugname";
      var b = document.createElement("b");
      b.textContent = ent.label.slice(0, v.length);
      nm.appendChild(b);
      nm.appendChild(document.createTextNode(ent.label.slice(v.length)));
      var ty = document.createElement("span");
      ty.className = "bv-sugtype";
      ty.textContent = ent.type === "comp" ? "part" : "net";
      row.appendChild(nm); row.appendChild(ty);
      frag.appendChild(row);
      count++;
    }
    if (!count) { hideSuggest(); return; }
    if (more) {
      var m = document.createElement("div");
      m.className = "bv-sugmore";
      m.textContent = "+ " + more + " more — keep typing";
      frag.appendChild(m);
    }
    elSuggest.appendChild(frag);
    elSuggest.scrollTop = 0;
    elSuggest.classList.remove("hidden");
    elSearch.setAttribute("aria-expanded", "true");
  }

  elSearch.addEventListener("input", renderSuggest);
  elSearchClear.addEventListener("mousedown", function (e) { e.preventDefault(); });
  elSearchClear.addEventListener("click", function () {
    clearSearch();
    elSearch.focus();
  });
  elSearch.addEventListener("focus", function () {
    if (elSearch.value.trim()) renderSuggest();
  });
  elSearch.addEventListener("blur", function () {
    // Row taps keep focus (pointerdown is cancelled below), so a blur is
    // the user leaving the box — close the list.
    hideSuggest();
  });

  // Keep the input focused while a row is pressed, so the list does not
  // close (blur) before the tap lands; the scroll gesture still works
  // because only the default focus change is suppressed.
  elSuggest.addEventListener("mousedown", function (e) { e.preventDefault(); });
  elSuggest.addEventListener("click", function (e) {
    var row = e.target.closest ? e.target.closest(".bv-sugrow") : null;
    if (!row || row.dataset.i == null) return;
    var ent = searchIndex[row.dataset.i | 0];
    if (!ent) return;
    elSearch.value = ent.label;
    elSearchClear.classList.remove("hidden");
    hideSuggest();
    activateEntry(ent);
  });

  function searchActivate(value) {
    var v = String(value || "").trim().toLowerCase();
    if (!v || !board) return;
    var exact = null, prefix = null;
    for (var i = 0; i < searchIndex.length; i++) {
      var ent = searchIndex[i];
      if (ent.key === v) {
        if (!exact || (exact.type === "net" && ent.type === "comp")) exact = ent;
      } else if (!prefix && ent.key.lastIndexOf(v, 0) === 0) {
        prefix = ent;
      }
    }
    var hitEnt = exact || prefix;
    if (!hitEnt) { showToast("No match: " + value); return; }
    activateEntry(hitEnt);
  }

  function activateEntry(hitEnt, newSearch) {
    hideSuggest();
    var highlight = workspace ? pinSearchEntry(hitEnt) : null;
    if (hitEnt.type === "comp") {
      selectComp(hitEnt.idx, -1, true, "pins");
    } else {
      setHighlight(hitEnt.idx, false);
      centerNet(hitEnt.idx);
      openNetPanel(hitEnt.idx);
    }
    if (highlight) {
      focusedSearch = highlight;
      highlight.row.dataset.current = "";
      highlight.target.setAttribute("aria-current", "true");
      if (newSearch !== false) {
        clearSearch();
        highlight.row.scrollIntoView({ block: "nearest", inline: "nearest" });
      }
    }
    elSearch.blur();
  }

  elSearch.addEventListener("keydown", function (e) {
    if (e.key === "Enter") {
      e.preventDefault();
      searchActivate(elSearch.value);
    } else if (e.key === "Escape") {
      hideSuggest();
    }
  });

  /* ------------------------------------------------------------------ *
   *  Dev harness — desktop browser only (window.Android undefined)
   * ------------------------------------------------------------------ */
  function devLoadText(text) {
    var obj = parseMaybe(text);
    if (!obj) return;
    if (!obj.components && obj.segments) {
      window.bv.onTraces(obj);     // a bare load_traces result
    } else {
      window.bv.onBoard(obj);
    }
  }

  function initDevHarness() {
    elDev.classList.remove("hidden");

    elDevFile.addEventListener("change", function () {
      var f = elDevFile.files && elDevFile.files[0];
      if (!f) return;
      var rd = new FileReader();
      rd.onload = function () { devLoadText(rd.result); };
      rd.readAsText(f);
      elDevFile.value = "";
    });

    window.addEventListener("dragover", function (e) {
      e.preventDefault();
      elDropHint.classList.remove("hidden");
    });
    window.addEventListener("dragleave", function (e) {
      if (e.relatedTarget == null) elDropHint.classList.add("hidden");
    });
    window.addEventListener("drop", function (e) {
      e.preventDefault();
      elDropHint.classList.add("hidden");
      var f = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0];
      if (!f) return;
      var rd = new FileReader();
      rd.onload = function () { devLoadText(rd.result); };
      rd.readAsText(f);
    });

    // on-page error overlay (dev only)
    window.addEventListener("error", function (e) {
      elErrlog.classList.remove("hidden");
      elErrlog.textContent += "[error] " + e.message +
        (e.filename ? "  (" + e.filename + ":" + e.lineno + ")" : "") + "\n";
    });
    window.addEventListener("unhandledrejection", function (e) {
      elErrlog.classList.remove("hidden");
      elErrlog.textContent += "[promise] " + (e.reason && e.reason.message || e.reason) + "\n";
    });

    // Read-only view probe for scripted desktop tests (dev harness only —
    // never installed when window.Android exists). No setters.
    window.bv.devView = function () {
      return {
        k: view.k, kx: kxNow(), tx: view.tx, ty: view.ty, rot: view.rot,
        layerIdx: layerIdx, userMirror: userMirror, mirrored: isMirrored(),
        sel: sel ? { ci: sel.ci, pin: sel.pin } : null, hlNet: hlNet,
        activeTab: activeTab,
        measureMode: measureMode,
        measPts: measPts.map(function (p) { return { x: p.x, y: p.y, label: p.label }; }),
        status: elStatus.textContent,
        w2s: function (wx, wy) {           // world -> final screen (CSS px), live view
          return rotAboutCenter(wx * kxNow() + view.tx, -wy * view.k + view.ty, view.rot);
        }
      };
    };

    // silently try a sibling sample.json (dev convenience; never shipped)
    try {
      fetch("./sample.json").then(function (r) {
        return r.ok ? r.text() : null;
      }).then(function (txt) {
        if (txt && !board) devLoadText(txt);
      }).catch(function () { /* no sample — fine */ });
    } catch (e) { /* file:// fetch may throw — fine */ }
  }

  // scripted states for headless screenshot testing:
  //   viewer.html?test=select  — select biggest comp + highlight one of its nets
  //   viewer.html?test=layer   — cycle to BOTTOM layer (auto-mirrored) with traces shown
  //   viewer.html?test=mirror  — ALL layers + user Mirror on, traces shown
  function maybeRunDevTest() {
    if (hasAndroid) return;
    var m = /[?&]test=(\w+)/.exec(location.search);
    if (!m) return;
    if (m[1] === "layer" || m[1] === "mirror") {
      setTimeout(function () {
        if (!board) return;
        reorient(function () {
          if (m[1] === "layer") layerIdx = Math.min(1, board.layers.length - 1);
          else userMirror = true;
          if (tracesLoaded) showTraces = true;
        });
      }, 120);
      return;
    }
    if (m[1] !== "select") return;
    setTimeout(function () {
      if (!board || !board.comps.length) return;
      var best = 0;
      for (var i = 1; i < board.comps.length; i++) {
        if (board.comps[i].pinCount > board.comps[best].pinCount) best = i;
      }
      selectComp(best, 0, true, "pins");
      var c = board.comps[best];
      for (i = 0; i < c.pinCount; i++) {
        var net = board.pinNet[c.pinStart + i];
        if (net >= 0) { setHighlight(net); break; }
      }
      if (tracesLoaded) { showTraces = true; updateButtons(); needRaster = true; }
      scheduleRender();
    }, 120);
  }

  /* ------------------------------------------------------------------ *
   *  Open recent (desktop File > Open recent + StartupLauncher)
   *
   *  The shells own the list (contract §4): Android.listRecent() is
   *  answered asynchronously with bv.onRecent({items:[{id, name, kind,
   *  format, openedAt, available}]}), and the shell pushes it again after
   *  every change (a board opened, an entry removed, Clear recent). The
   *  list shows on the empty screen (#bv-home) and from the toolbar's
   *  Recent button (#bv-recent). The dev harness has no shell, so the
   *  whole feature stays hidden there.
   * ------------------------------------------------------------------ */
  var hasRecent = hasAndroid && typeof window.Android.listRecent === "function" &&
                  typeof window.Android.openRecent === "function";
  var recentItems = [];
  var homeShown = false;
  var elHome = document.getElementById("bv-home");
  var elRecent = document.getElementById("bv-recent");
  var btnRecent = document.getElementById("bv-btn-recent");

  var FORMAT_LABELS = {
    "tvw": "TVW", "tvw-compal": "TVW (Compal)", "fz": "ASUS FZ",
    "xzzpcb": "XZZ PCB", "xzz": "XZZ PCB", "gencad": "GenCAD", "brd": "BRD", "bvr": "BVR",
    "asc": "eM-Test ASC", "bv": "BV"
  };

  function formatLabel(fmt) {
    fmt = String(fmt || "");
    if (!fmt) return "";
    return FORMAT_LABELS[fmt.toLowerCase()] || fmt.toUpperCase();
  }

  // "just now", "5 min ago", "3 h ago", "yesterday", "4 days ago", else a date.
  function openedAgo(ms, now) {
    if (!ms) return "";
    var s = Math.max(0, (now - ms) / 1000);
    if (s < 60) return "just now";
    if (s < 3600) return Math.floor(s / 60) + " min ago";
    if (s < 86400) return Math.floor(s / 3600) + " h ago";
    if (s < 2 * 86400) return "yesterday";
    if (s < 7 * 86400) return Math.floor(s / 86400) + " days ago";
    try {
      return new Date(ms).toLocaleDateString(undefined,
        { year: "numeric", month: "short", day: "numeric" });
    } catch (e) { return new Date(ms).toDateString(); }
  }

  function recentRow(it, now) {
    var row = document.createElement("div");
    row.className = "bv-recent-row" + (it.available === false ? " missing" : "");
    row.setAttribute("role", "listitem");

    var open = document.createElement("button");
    open.type = "button";
    open.className = "bv-recent-open";
    open.setAttribute("data-id", String(it.id));
    var name = document.createElement("span");
    name.className = "bv-recent-name";
    name.textContent = String(it.name || "board");
    var sub = document.createElement("span");
    sub.className = "bv-recent-sub";
    var bits = [];
    if (it.kind === "folder") bits.push("Folder");
    var fl = formatLabel(it.format);
    if (fl) bits.push(fl);
    if (it.available === false) bits.push("unavailable");
    var ago = openedAgo(Number(it.openedAt) || 0, now);
    if (ago) bits.push(ago);
    sub.textContent = bits.join("  ·  ");
    if (it.openedAt) {
      try { open.title = "Last opened " + new Date(Number(it.openedAt)).toLocaleString(); }
      catch (e) { /* no title */ }
    }
    open.appendChild(name);
    open.appendChild(sub);

    var rm = document.createElement("button");
    rm.type = "button";
    rm.className = "bv-recent-remove";
    rm.setAttribute("data-id", String(it.id));
    rm.title = "Remove from recent";
    rm.setAttribute("aria-label", "Remove " + name.textContent + " from recent");
    rm.textContent = "✕";

    row.appendChild(open);
    row.appendChild(rm);
    return row;
  }

  function fillRecentList(listEl) {
    if (!listEl) return;
    listEl.textContent = "";
    var now = Date.now();
    for (var i = 0; i < recentItems.length; i++) {
      listEl.appendChild(recentRow(recentItems[i], now));
    }
  }

  function updateHome() {
    if (!elHome) return;
    var haveRecent = hasRecent && recentItems.length > 0;
    var show = !board && (haveRecent || !!workspace);
    elHome.querySelector(".bv-recent-head").classList.toggle("hidden", !haveRecent);
    document.getElementById("bv-home-hint").textContent = haveRecent
      ? "Open a board file, or pick a recent one" : "Open a board file to get started";
    if (show !== homeShown) {
      homeShown = show;
      elHome.classList.toggle("hidden", !show);
      scheduleRender();            // toggles the canvas "Open a board file" hint
    }
  }

  function renderRecent() {
    if (elHome) fillRecentList(elHome.querySelector(".bv-recent-list"));
    if (elRecent) {
      fillRecentList(elRecent.querySelector(".bv-recent-list"));
      var empty = elRecent.querySelector(".bv-recent-empty");
      if (empty) empty.classList.toggle("hidden", recentItems.length > 0);
      var foot = elRecent.querySelector(".bv-recent-foot");
      if (foot) foot.classList.toggle("hidden", recentItems.length === 0);
    }
    disarmClear();
    updateHome();
  }

  function openRecentSheet() {
    if (!elRecent || !hasRecent) return;
    renderRecent();
    elRecent.classList.remove("hidden");
    try { window.Android.listRecent(); } catch (e) { alog("listRecent: " + e); }
  }

  function closeRecentSheet() {
    if (elRecent) elRecent.classList.add("hidden");
    disarmClear();
  }

  // Desktop clears without asking; on a touch screen a stray tap is easy,
  // so the first tap arms the button and a second one within 3 s clears.
  // (No confirm(): WKWebView without a UI delegate answers it false.)
  var clearArmed = false, clearTimer = 0;
  function disarmClear() {
    clearArmed = false;
    clearTimeout(clearTimer);
    var btns = document.querySelectorAll(".bv-recent-clear");
    for (var i = 0; i < btns.length; i++) {
      btns[i].textContent = "Clear recent";
      btns[i].classList.remove("armed");
    }
  }
  function clearRecentTap(btn) {
    if (!clearArmed) {
      disarmClear();
      clearArmed = true;
      btn.textContent = "Tap again to clear";
      btn.classList.add("armed");
      clearTimer = setTimeout(disarmClear, 3000);
      return;
    }
    disarmClear();
    try { window.Android.clearRecent(); } catch (e) { alog("clearRecent: " + e); }
  }

  function onRecentClick(e) {
    var t = e.target;
    while (t && t !== e.currentTarget && !(t.classList && (
      t.classList.contains("bv-recent-open") || t.classList.contains("bv-recent-remove") ||
      t.classList.contains("bv-recent-clear")))) t = t.parentNode;
    if (!t || t === e.currentTarget) return;
    if (t.classList.contains("bv-recent-clear")) { clearRecentTap(t); return; }
    var id = t.getAttribute("data-id");
    if (!id) return;
    if (t.classList.contains("bv-recent-remove")) {
      try { window.Android.removeRecent(id); } catch (e2) { alog("removeRecent: " + e2); }
      return;
    }
    closeRecentSheet();
    try { window.Android.openRecent(id); } catch (e3) { alog("openRecent: " + e3); }
  }

  window.bv.onRecent = function (json) {
    var obj = parseMaybe(json);
    var items = (obj && obj.items && obj.items.length !== undefined) ? obj.items : [];
    recentItems = [];
    for (var i = 0; i < items.length; i++) {
      if (items[i] && items[i].id != null) recentItems.push(items[i]);
    }
    renderRecent();
  };

  if (hasRecent) {
    if (btnRecent && !nativeToolbar) {
      btnRecent.classList.remove("hidden");
      btnRecent.addEventListener("click", openRecentSheet);
    }
    if (elHome) elHome.addEventListener("click", onRecentClick);
    if (elRecent) {
      elRecent.addEventListener("click", function (e) {
        if (e.target === elRecent) { closeRecentSheet(); return; }   // backdrop
        onRecentClick(e);
      });
      document.getElementById("bv-recent-close").addEventListener("click", closeRecentSheet);
      document.addEventListener("keydown", function (e) {
        if (e.key === "Escape") closeRecentSheet();
      });
    }
    try { window.Android.listRecent(); } catch (e) { alog("listRecent: " + e); }
  }

  /* ------------------------------------------------------------------ *
   *  TraceKit workspace controls (iOS shell)
   * ------------------------------------------------------------------ */
  var workspaceBoardID = null;
  var boardNotes = document.getElementById("bv-board-notes");
  var boardMarkupEditing = false;

  function setBoardMarkupEditing(editing) {
    boardMarkupEditing = editing;
    reportToolbarState();
    scheduleRender();
  }

  function navigateMarkup(id, x, y, dx, dy, scale) {
    if (!board || id !== workspaceBoardID || !boardMarkupEditing) return;
    if (scale !== 1) applyZoomAt(x, y, scale);
    var delta = rotVec(dx, dy, -view.rot);
    view.tx += delta.x;
    view.ty += delta.y;
    gestureActive = true;
    clearTimeout(settleTimer);
    settleTimer = setTimeout(function () {
      gestureActive = false;
      needRaster = true;
      scheduleRender();
    }, SETTLE_MS);
    scheduleRender();
  }

  function setWorkspaceBoard(id) {
    workspaceBoardID = id;
    boardNotes.disabled = !id || !board;
    document.getElementById("bv-diagnostics").disabled = !id || !board;
    document.getElementById("bv-board-markup").disabled = !id || !board;
    reportToolbarState();
    scheduleRender();
  }

  function performToolbarAction(action) {
    if (!nativeToolbar || !board || !workspaceBoardID) return;
    var controls = new Map([
      ["traces", btnTraces], ["fit", btnFit], ["rotateLeft", btnRotL], ["rotateRight", btnRotR],
      ["measure", btnMeasure], ["mirror", btnMirror], ["flip", btnFlip], ["notes", boardNotes],
      ["bothSides", document.getElementById("bv-both-sides")],
      ["map", document.getElementById("bv-map-toggle")],
      ["diagnostics", document.getElementById("bv-diagnostics")],
      ["markup", document.getElementById("bv-board-markup")]
    ]);
    var control = controls.get(action);
    if (control) control.click();
  }

  function reportToolbarState() {
    if (!nativeToolbar || !board || !workspaceBoardID) return;
    workspace.toolbarState(workspaceBoardID, {
      side: showBothSides ? "both" : layerIdx === 1 ? "bottom" : "top",
      traces: showTraces,
      measure: measureMode,
      mirror: isMirrored(),
      flip: showBothSides && dualSidesRotated,
      map: overviewVisible,
      markup: boardMarkupEditing
    });
  }

  var workspaceViewportKey;
  var workspaceViewportTimer;

  function reportBoardViewport() {
    if (!workspace || !board || !workspaceBoardID || !boardViewport || gestureActive ||
        boardViewport.right <= boardViewport.left || boardViewport.bottom <= boardViewport.top) return;
    var focus = boardCenterInWorld();
    var id = workspaceBoardID;
    var pose = {x: focus.x, y: focus.y, scale: view.k, rotation: view.rot,
      side: showBothSides ? lastBoardSide : layerIdx, bothSides: showBothSides,
      dualRotated: dualSidesRotated, mirrored: userMirror};
    var key = id + ":" + JSON.stringify(pose);
    if (workspaceViewportKey === key) return;
    workspaceViewportKey = key;
    clearTimeout(workspaceViewportTimer);
    workspaceViewportTimer = setTimeout(function () {
      if (id === workspaceBoardID && !gestureActive) workspace.boardViewport(id, pose);
      else if (id === workspaceBoardID) workspaceViewportKey = null;
    }, 150);
  }

  function restoreBoardViewport(id, pose) {
    if (!pose || !board || id !== workspaceBoardID ||
        ![pose.x, pose.y, pose.scale, pose.rotation].every(Number.isFinite) ||
        pose.scale <= 0 || (pose.side !== 0 && pose.side !== 1)) return;
    // The native shell sends this directly after opening the board.
    userMirror = pose.mirrored === true;
    view.rot = pose.rotation;
    layerIdx = pose.side;
    dualSidesRotated = pose.dualRotated === true;
    if (pose.bothSides) setBothSides(true);
    centerOn(pose.x, pose.y, pose.scale);
    needRaster = true;
    updateButtons();
    scheduleRender();
  }

  var markupViewportKey;
  function reportMarkupViewport() {
    if (!workspace || !workspaceBoardID || !boardViewport) return;
    // Normalize board coordinates so PencilKit stroke widths remain stable
    // across file formats with different raw coordinate scales.
    var units = singleBoard.diag / 1000;
    var rect = boardViewport;
    var bb = singleBoard.bbox;
    function projection(side) {
      function project(x, y) {
        var layout = showBothSides ? dualLayout[side] : null;
        return layout ? worldToScreen(layout.x(x), layout.y(y)) : worldToScreen(x, y);
      }
      var origin = project(bb[0], bb[3]);
      var east = project(bb[0] + units, bb[3]);
      var south = project(bb[0], bb[3] - units);
      return [east.x - origin.x, east.y - origin.y, south.x - origin.x, south.y - origin.y,
              origin.x - rect.left, origin.y - rect.top];
    }
    var side = showBothSides ? -1 : layerIdx;
    var pose = [rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top]
      .concat(projection(showBothSides ? 0 : side), showBothSides ? projection(1) : []);
    // The PencilKit overlay sits above WebKit. Keep its ink underneath
    // floating controls where those controls overlap the drawing surface.
    var occlusions = [flyout, overview, elStatus, elReopen, document.getElementById("bv-tour")]
      .filter(function (element) { return !element.classList.contains("hidden"); })
      .map(function (element) {
        var bounds = element.getBoundingClientRect();
        var x = Math.max(rect.left, Math.floor(bounds.left));
        var y = Math.max(rect.top, Math.floor(bounds.top));
        var width = Math.min(rect.right, Math.ceil(bounds.right)) - x;
        var height = Math.min(rect.bottom, Math.ceil(bounds.bottom)) - y;
        return [x - rect.left, y - rect.top, width, height];
      }).filter(function (bounds) { return bounds[2] > 0 && bounds[3] > 0; });
    var key = workspaceBoardID + ":" + side + ":" + pose.join(",") + ":" + occlusions.join(";");
    if (key === markupViewportKey) return;
    markupViewportKey = key;
    workspace.markupViewport(workspaceBoardID, side, pose, occlusions);
  }

  function noteTarget() {
    if (sel && board.comps[sel.ci]) {
      var component = board.comps[sel.ci];
      var pin = component.pins[sel.pin];
      return pin ? { reference: component.ref, pin: String(pin.name == null ? sel.pin + 1 : pin.name) }
                 : { reference: component.ref };
    }
    var net = netName(hlNet);
    return net ? { net: net } : {};
  }

  var diagnosticSelection;
  function showDiagnosticPoint(id, target) {
    if (id !== workspaceBoardID || !board) return;
    if (!target) {
      if (diagnosticSelection && sel === diagnosticSelection) {
        sel = null;
        setHighlight(-1, false);
        closePanel();
        updateFlyout();
        scheduleRender();
      }
      diagnosticSelection = null;
      return;
    }

    var net = target.netID;
    if (board.nets[net] !== target.net) return;
    var components = board.comps.filter(function (c) { return c.ref === target.reference; });
    if (components.length !== 1 || components[0].layer !== target.side) return;
    var component = components[0];
    var pins = [];
    component.pins.forEach(function (pin, i) {
      if (String(pin.name) === target.pin) pins.push(i);
    });
    if (pins.length !== 1 || board.pinNet[component.pinStart + pins[0]] !== net) return;
    suppressProbe = true;
    selectComp(board.comps.indexOf(component), pins[0], false, "net");
    suppressProbe = false;
    diagnosticSelection = sel;
    var index = component.pinStart + pins[0];
    centerOn(board.pinX[index], board.pinY[index], view.k);
  }

  function searchDiagnosticNet(id, name) {
    if (id !== workspaceBoardID || !board) return;
    if (name && board.nets.filter(function (net) { return net === name; }).length === 1) {
      showBoardNote(id, { net: name });
    } else {
      elSearch.value = name || "";
      elSearch.focus();
      elSearch.dispatchEvent(new Event("input", { bubbles: true }));
    }
  }

  function showBoardNote(id, target) {
    if (id !== workspaceBoardID || !board) return;
    if (target.reference) {
      var ci = board.comps.findIndex(function (c) { return c.ref === target.reference; });
      if (ci < 0) { showToast("Component is unavailable"); return; }
      var component = board.comps[ci];
      var pin = target.pin === undefined ? -1 : component.pins.findIndex(function (p, index) {
        return String(p.name == null ? index + 1 : p.name) === target.pin;
      });
      if (layerIdx >= 0 && layerIdx !== component.layer) {
        reorient(function () { layerIdx = component.layer; });
      }
      suppressProbe = true;
      selectComp(ci, pin, true, pin >= 0 ? "net" : "pins");
      suppressProbe = false;
    } else if (target.net) {
      var net = board.nets.indexOf(target.net);
      if (net < 0) { showToast("Net is unavailable"); return; }
      setHighlight(net, false);
      centerNet(net);
      suppressProbe = true;
      openNetPanel(net);
      suppressProbe = false;
    } else {
      fitView();
    }
  }

  var snapRotation = true;
  var suppressProbe = false;
  function notifySelection(kind, value, component, pin, manual) {
    if (workspace && workspaceBoardID && value && (!suppressProbe || manual)) {
      workspace.followSelection(workspaceBoardID, kind, value, component || null, pin || null, !!manual);
    }
  }
  var deviceAppearance = window.matchMedia("(prefers-color-scheme: dark)");
  var interfaceTheme = "system";
  var showPinLabels = false;

  function applyInterfaceTheme() {
    document.documentElement.dataset.uiTheme = interfaceTheme === "system"
      ? (deviceAppearance.matches ? "dark" : "light") : interfaceTheme;
  }

  function setRotationSnap(enabled) {
    if (enabled === snapRotation) return;
    snapRotation = enabled;
    if (!board || !enabled) return;
    var quarterTurn = Math.PI / 2;
    view.rot = Math.round(view.rot / quarterTurn) * quarterTurn;
    needRaster = true;
    scheduleRender();
  }

  function setAppearance(settings) {
    interfaceTheme = settings.interfaceTheme || "system";
    setRotationSnap(settings.snapRotation !== false);
    showPinLabels = settings.pinLabels === true;
    setInspectorDock(settings.inspectorDock || "bottom");
    setOverviewVisible(settings.overviewVisible === true);
    overviewSize = settings.overviewSize || "medium";
    overviewCorner = settings.overviewCorner || "topRight";
    showSelectionFlyout = settings.selectionFlyout !== false;
    colorComponents = settings.colorComponents === true;
    var infoBarColors = settings.infoBarColors || {};
    ["background", "outline", "text"].forEach(function (role) {
      elStatus.style.setProperty("--info-bar-" + role, infoBarColors[role] || "");
    });
    elStatus.style.setProperty("--info-bar-text-size",
      Number.isFinite(settings.infoBarTextSize) ? settings.infoBarTextSize + "px" : "");
    applyInterfaceTheme();
    applyBoardPalette(settings.boardPalette || "classic");
    if (board && sel && sel.pin < 0) elPanelMeta.textContent = describeComponent(board.comps[sel.ci]);
  }

  function setInspectorDock(dock) {
    elPanel.dataset.dock = dock;
    if (cssW && cssH) syncBoardViewport();
    if (activeTab === "net") revealSelectedNetRow();
  }

  var tourIndex = -1;
  var tourTarget;
  var tourSteps = [
    { title: "Orient the board", target: nativeToolbar ? "bv-canvas" : "bv-flip",
      copy: nativeToolbar
        ? "Pinch to zoom and drag to pan. Tap TOP or BOTTOM in the toolbar to flip. Touch and hold it to switch to Both Sides."
        : "Pinch to zoom and drag to pan. Flip switches sides in the single-side view and turns each half 180° in Both Sides." },
    { title: "Follow a pin", target: "bv-tab-net",
      copy: "R1 pin 2 is on the LED_A net. The Net tab lists every connected pin, its component, and its board side.",
      action: function () {
        var ci = board.comps.findIndex(function (component) { return component.ref === "R1"; });
        if (ci >= 0) {
          var pin = board.comps[ci].pins.findIndex(function (item) { return String(item.name) === "2"; });
          if (pin >= 0) selectComp(ci, pin, true, "net");
        }
      } },
    { title: "Follow the same net in the PDF", target: "bv-pdf-references",
      copy: "Tap PDF References to find LED_A in the paired schematic. Tap D1 in the PDF or choose its row in the Net tab to jump to the Bottom side." },
    { title: "Arrange your workspace", target: "bv-toolbar",
      copy: "Use Settings to place the inspector, show pin labels, and choose the map size and corner. The practice pair is saved in Library." }
  ];

  function endTour() {
    if (tourTarget) tourTarget.classList.remove("bv-tour-focus");
    tourTarget = null;
    tourIndex = -1;
    document.getElementById("bv-tour").classList.add("hidden");
    scheduleRender();
  }

  function showTourStep(index) {
    if (!board || index >= tourSteps.length) { endTour(); return; }
    var step = tourSteps[index];
    if (tourTarget) tourTarget.classList.remove("bv-tour-focus");
    tourIndex = index;
    tourTarget = document.getElementById(step.target);
    tourTarget.classList.add("bv-tour-focus");
    document.getElementById("bv-tour-title").textContent = (index + 1) + " of " + tourSteps.length + " · " + step.title;
    document.getElementById("bv-tour-copy").textContent = step.copy;
    document.getElementById("bv-tour-back").disabled = index === 0;
    document.getElementById("bv-tour-next").textContent = index + 1 === tourSteps.length ? "Finish" : "Next";
    document.getElementById("bv-tour").classList.remove("hidden");
    scheduleRender();
    if (step.action) step.action();
  }

  function startTour() { showTourStep(0); }

  function setupGuide() {
    var guide = document.getElementById("bv-guide");
    var opener;
    function openGuide(e) {
      opener = e ? e.currentTarget : null;
      guide.classList.remove("hidden");
      document.getElementById("bv-guide-close").focus({ preventScroll: true });
    }
    function closeGuide() {
      guide.classList.add("hidden");
      if (opener) opener.focus({ preventScroll: true });
    }
    function openPractice(tour) {
      closeGuide();
      workspace.openPractice(tour);
    }
    document.getElementById("bv-home-learning").classList.remove("hidden");
    document.getElementById("bv-home-help").addEventListener("click", openGuide);
    window.bv.showGuide = openGuide;
    document.getElementById("bv-guide-close").addEventListener("click", closeGuide);
    document.getElementById("bv-practice").addEventListener("click", function () { openPractice(false); });
    document.getElementById("bv-start-tour").addEventListener("click", function () { openPractice(true); });
    document.getElementById("bv-tour-close").addEventListener("click", endTour);
    document.getElementById("bv-tour-next").addEventListener("click", function () { showTourStep(tourIndex + 1); });
    document.getElementById("bv-tour-back").addEventListener("click", function () {
      if (tourIndex > 0) showTourStep(tourIndex - 1);
    });
    guide.addEventListener("keydown", function (e) {
      if (e.key === "Escape") closeGuide();
      if (e.key !== "Tab") return;
      var buttons = guide.querySelectorAll("button");
      var first = buttons[0], last = buttons[buttons.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    });
  }

  if (workspace) {
    if (nativeToolbar) document.documentElement.classList.add("native-toolbar");
    btnLayer.classList.add("hidden");
    btnKeys.classList.add("hidden");
    btnAbout.classList.add("hidden");
    document.getElementById("bv-workspace").insertBefore(btnMirror, btnFlip);
    document.getElementById("bv-both-sides").addEventListener("click", function () {
      setBothSides(!showBothSides);
    });
    document.getElementById("bv-map-toggle").addEventListener("click", function () {
      setOverviewVisible(!overviewVisible);
      workspace.setOverviewVisible(overviewVisible);
    });
    document.getElementById("bv-workspace").classList.remove("hidden");
    setupGuide();
    updateHome();
    var pdfReferences = document.getElementById("bv-pdf-references");
    pdfReferences.classList.remove("hidden");
    pdfReferences.addEventListener("click", function () {
      if (!board || !workspaceBoardID) return;
      var net = netName(hlNet);
      var component = sel ? board.comps[sel.ci] : null;
      if (net && (activeTab === "net" || !sel)) {
        notifySelection("net", net, component && component.ref, noteTarget().pin, true);
      } else if (component) {
        notifySelection("component", component.ref, null, null, true);
      }
    });
    document.getElementById("bv-board-markup").addEventListener("click", function () {
      if (!board || !workspaceBoardID) return;
      reportMarkupViewport();
      workspace.openBoardMarkup(workspaceBoardID);
    });
    deviceAppearance.addEventListener("change", applyInterfaceTheme);
    document.getElementById("bv-diagnostics").addEventListener("click", function () {
      if (board && workspaceBoardID) workspace.openDiagnostics(workspaceBoardID);
    });
    boardNotes.addEventListener("click", function () {
      if (board && workspaceBoardID) workspace.openBoardNotes(workspaceBoardID, noteTarget());
    });
  }

  /* ------------------------------------------------------------------ *
   *  Boot
   * ------------------------------------------------------------------ */
  window.addEventListener("resize", resizeCanvas);
  if (typeof ResizeObserver !== "undefined") {
    var viewportObserver = new ResizeObserver(function () {
      syncToolbarBounds();
      syncBoardViewport();
    });
    viewportObserver.observe(elToolbar);
    viewportObserver.observe(elPanel);
  }
  if (window.visualViewport) {
    window.visualViewport.addEventListener("resize", resizeCanvas);
  }
  window.addEventListener("error", function (e) {
    alog("js error: " + e.message + " @" + e.filename + ":" + e.lineno);
  });

  if (workspace) setAppearance(workspace.appearance || {});
  else applyBoardPalette("classic");
  if (!hasAndroid) initDevHarness();
  resizeCanvas();
  scheduleRender();
  alog("viewer.js ready (dpr=" + dpr + ", android=" + hasAndroid + ")");
})();
