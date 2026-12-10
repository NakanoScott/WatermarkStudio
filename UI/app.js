(() => {
  "use strict";

  // ==================== CONSTANTS ====================
  const ANCHORS = [
    { id: "topLeft",      label: "左上", row: 0, col: 0 },
    { id: "topCenter",    label: "中上", row: 0, col: 1 },
    { id: "topRight",     label: "右上", row: 0, col: 2 },
    { id: "middleLeft",   label: "左中", row: 1, col: 0 },
    { id: "center",       label: "居中", row: 1, col: 1 },
    { id: "middleRight",  label: "右中", row: 1, col: 2 },
    { id: "bottomLeft",   label: "左下", row: 2, col: 0 },
    { id: "bottomCenter", label: "中下", row: 2, col: 1 },
    { id: "bottomRight",  label: "右下", row: 2, col: 2 }
  ];

  const QUALITY_HINTS = {
    ultraJPEG: "极高清晰度，适合归档与打印输出",
    highJPEG: "清晰度与文件体积最佳平衡 (推荐)",
    standardJPEG: "适合微信朋友圈、小红书、微博分享",
    compactJPEG: "体积小巧，适合快速传输与网页展示",
    losslessPNG: "完全无压缩损失，保留透明通道，体积较大"
  };

  function makeDefaultVersionA(defaultFolder = "") {
    return {
      destinationMode: "newSubfolder",
      newSubfolderName: "水印导出",
      outputFolderPath: defaultFolder,
      filenameSuffix: "-WM L",
      overwriteExisting: false,
      mpPreset: "0",
      customMaxMP: 24,
      qualityMode: "autoMatch",
      targetSizeMB: 5,
      qualityTier: "highJPEG"
    };
  }

  function makeDefaultVersionB(defaultFolder = "") {
    return {
      destinationMode: "newSubfolder",
      newSubfolderName: "水印导出",
      outputFolderPath: defaultFolder,
      filenameSuffix: "-WM S",
      overwriteExisting: false,
      mpPreset: "24",
      customMaxMP: 24,
      qualityMode: "targetSize",
      targetSizeMB: 4.5,
      qualityTier: "highJPEG"
    };
  }

  // ==================== STATE ====================
  const state = {
    homeDir: "",
    defaultOutputFolder: "",
    // Photo item:
    // { id, path, fileName, width, height, override: null | { hasPosition, centerXNorm, centerYNorm, scale, opacity, watermarkId } }
    photos: [],
    selectedPhotoId: null,
    selectedPhotoIds: new Set(),
    selectionAnchorId: null,

    library: {
      activeWatermarkId: null,
      watermarks: []
    },
    activePresetId: null,
    wmLibraryScope: "global", // "global" | "current"

    exportPresets: [],
    activeExportPresetId: null,

    scope: "global", // "global" | "current"
    exportDialogScope: "all", // "all" | "selected"
    isExporting: false,

    // Memorizes the most recent manual single-photo edit (position + scale + opacity + independent watermark)
    lastManualEdit: null,

    globalSettings: {
      anchor: "bottomRight",
      marginRatio: 0.04,
      scale: 0.24,
      opacity: 0.85,
      customCenter: null
    },

    exportSettings: {
      sidebarWidth: 264,
      sidebarColumns: 1,
      sidebarThumbSize: 58,
      excludeDash2: false,

      dualVersionEnabled: true,
      autoOpenOutputFolder: true,
      versionA: makeDefaultVersionA(),
      versionB: makeDefaultVersionB()
    }
  };

  let displaySize = { width: 0, height: 0 };
  let toastTimer = null;
  let savePrefsTimer = null;
  let savePresetSource = "global";
  let renameContext = null; // { kind: "watermark" | "preset" | "exportPreset", watermarkId, presetId, exportPresetId }

  // ==================== DOM REFS ====================
  const $ = (id) => document.getElementById(id);

  const el = {
    photoSidebar: $("photoSidebar"),
    sidebarResizer: $("sidebarResizer"),
    photoCountBadge: $("photoCountBadge"),
    btnImportTop: $("btnImportTop"),
    btnClearPhotos: $("btnClearPhotos"),
    sliderThumbSize: $("sliderThumbSize"),
    btnCol1: $("btnCol1"),
    btnCol2: $("btnCol2"),
    selectionSummaryBar: $("selectionSummaryBar"),
    selectionSummaryText: $("selectionSummaryText"),
    btnExportSelectedQuick: $("btnExportSelectedQuick"),
    btnClearMultiSelect: $("btnClearMultiSelect"),
    syncMemoryBar: $("syncMemoryBar"),
    syncMemoryDesc: $("syncMemoryDesc"),
    btnSyncSidebar: $("btnSyncSidebar"),
    chkExcludeDash2: $("chkExcludeDash2"),
    excludedDash2Badge: $("excludedDash2Badge"),
    customSummaryBar: $("customSummaryBar"),
    customSummaryText: $("customSummaryText"),
    btnResetAllTop: $("btnResetAllTop"),
    photoListEmpty: $("photoListEmpty"),
    btnImportSidebar: $("btnImportSidebar"),
    photoList: $("photoList"),

    navGroup: $("navGroup"),
    btnPrevPhoto: $("btnPrevPhoto"),
    photoCounter: $("photoCounter"),
    btnNextPhoto: $("btnNextPhoto"),
    photoMetaBox: $("photoMetaBox"),
    photoTitleText: $("photoTitleText"),
    photoResolutionText: $("photoResolutionText"),
    canvasHeaderPlaceholder: $("canvasHeaderPlaceholder"),
    photoStatusActions: $("photoStatusActions"),
    statusPill: $("statusPill"),
    btnSyncTop: $("btnSyncTop"),
    btnSavePresetTop: $("btnSavePresetTop"),
    btnResetCurrentTop: $("btnResetCurrentTop"),
    btnApplyAllTop: $("btnApplyAllTop"),

    canvasStage: $("canvasStage"),
    canvasEmpty: $("canvasEmpty"),
    btnImportHero: $("btnImportHero"),
    btnPickWatermarkHero: $("btnPickWatermarkHero"),
    photoViewport: $("photoViewport"),
    previewImage: $("previewImage"),
    snapLineX: $("snapLineX"),
    snapLineY: $("snapLineY"),
    watermarkBox: $("watermarkBox"),
    watermarkImg: $("watermarkImg"),
    resizeHandle: $("resizeHandle"),
    dragHud: $("dragHud"),
    noWatermarkPrompt: $("noWatermarkPrompt"),
    btnPickWatermarkCanvas: $("btnPickWatermarkCanvas"),

    singlePhotoSizeBar: $("singlePhotoSizeBar"),
    singleSizeStatusBadge: $("singleSizeStatusBadge"),
    sliderCanvasSingleScale: $("sliderCanvasSingleScale"),
    valCanvasSingleScale: $("valCanvasSingleScale"),
    btnResetSingleSize: $("btnResetSingleSize"),

    // Watermark Library & Per-Watermark Presets
    watermarkDropZone: $("watermarkDropZone"),
    wmCountBadge: $("wmCountBadge"),
    btnPickWatermark: $("btnPickWatermark"),
    wmApplyScopeBar: $("wmApplyScopeBar"),
    btnWmScopeGlobal: $("btnWmScopeGlobal"),
    btnWmScopeCurrent: $("btnWmScopeCurrent"),
    wmIndependentBanner: $("wmIndependentBanner"),
    wmIndependentText: $("wmIndependentText"),
    btnResetPhotoWatermark: $("btnResetPhotoWatermark"),
    wmLibraryEmpty: $("wmLibraryEmpty"),
    wmLibraryGrid: $("wmLibraryGrid"),
    wmPresetsSection: $("wmPresetsSection"),
    activeWmNameHint: $("activeWmNameHint"),
    btnAddPositionPreset: $("btnAddPositionPreset"),
    wmPresetsEmpty: $("wmPresetsEmpty"),
    wmPresetsList: $("wmPresetsList"),

    // Placement & Style
    tabGlobal: $("tabGlobal"),
    tabCurrent: $("tabCurrent"),
    panelGlobal: $("panelGlobal"),
    panelCurrent: $("panelCurrent"),
    globalAnchorLabel: $("globalAnchorLabel"),
    globalNineGrid: $("globalNineGrid"),
    globalCustomCenterNote: $("globalCustomCenterNote"),
    globalCustomCenterText: $("globalCustomCenterText"),
    btnClearGlobalCustomCenter: $("btnClearGlobalCustomCenter"),
    sliderGlobalMargin: $("sliderGlobalMargin"),
    valGlobalMargin: $("valGlobalMargin"),
    sliderGlobalScale: $("sliderGlobalScale"),
    valGlobalScale: $("valGlobalScale"),
    globalIndependentSizeNote: $("globalIndependentSizeNote"),
    sliderGlobalOpacity: $("sliderGlobalOpacity"),
    valGlobalOpacity: $("valGlobalOpacity"),

    currentNoPhotoHint: $("currentNoPhotoHint"),
    currentControlsWrap: $("currentControlsWrap"),
    currentPhotoNameLabel: $("currentPhotoNameLabel"),
    currentPhotoBadge: $("currentPhotoBadge"),
    currentNineGrid: $("currentNineGrid"),
    sliderCurrentX: $("sliderCurrentX"),
    valCurrentX: $("valCurrentX"),
    sliderCurrentY: $("sliderCurrentY"),
    valCurrentY: $("valCurrentY"),
    labelCurrentScale: $("labelCurrentScale"),
    sliderCurrentScale: $("sliderCurrentScale"),
    valCurrentScale: $("valCurrentScale"),
    btnResetSingleSizePanel: $("btnResetSingleSizePanel"),
    labelCurrentOpacity: $("labelCurrentOpacity"),
    sliderCurrentOpacity: $("sliderCurrentOpacity"),
    valCurrentOpacity: $("valCurrentOpacity"),
    btnResetCurrentPanel: $("btnResetCurrentPanel"),
    btnApplyAllPanel: $("btnApplyAllPanel"),

    // Inspector Footer Launcher
    btnOpenExportAll: $("btnOpenExportAll"),
    btnOpenExportSelected: $("btnOpenExportSelected"),
    exportSummaryLine: $("exportSummaryLine"),
    exportMissingHint: $("exportMissingHint"),

    // Dedicated Export Settings Dialog (Single / Dual + Presets)
    exportSettingsModal: $("exportSettingsModal"),
    exportDialogCard: $("exportDialogCard"),
    btnCloseExportDialog: $("btnCloseExportDialog"),
    exportPresetsStrip: $("exportPresetsStrip"),
    btnSaveExportPreset: $("btnSaveExportPreset"),
    btnRestoreDefaultExportPreset: $("btnRestoreDefaultExportPreset"),
    scopeCardAll: $("scopeCardAll"),
    scopeCardSelected: $("scopeCardSelected"),
    scopeAllCountText: $("scopeAllCountText"),
    scopeSelectedCountText: $("scopeSelectedCountText"),
    dualToggleCard: $("dualToggleCard"),
    chkDualVersion: $("chkDualVersion"),
    exportColumnsGrid: $("exportColumnsGrid"),
    chkAutoOpen: $("chkAutoOpen"),
    exportDialogFooterSummary: $("exportDialogFooterSummary"),
    btnCancelExportDialog: $("btnCancelExportDialog"),
    btnStartExportConfirm: $("btnStartExportConfirm"),

    // Save Export Preset Modal
    saveExportPresetModal: $("saveExportPresetModal"),
    inputExportPresetName: $("inputExportPresetName"),
    saveExportPresetSummary: $("saveExportPresetSummary"),
    btnCancelSaveExportPreset: $("btnCancelSaveExportPreset"),
    btnConfirmSaveExportPreset: $("btnConfirmSaveExportPreset"),

    // Other Overlays & Modals
    globalDropOverlay: $("globalDropOverlay"),
    dropOverlayText: $("dropOverlayText"),

    savePresetModal: $("savePresetModal"),
    savePresetSourceWrap: $("savePresetSourceWrap"),
    btnSourceCurrent: $("btnSourceCurrent"),
    btnSourceGlobal: $("btnSourceGlobal"),
    inputPresetName: $("inputPresetName"),
    savePresetSummary: $("savePresetSummary"),
    btnCancelSavePreset: $("btnCancelSavePreset"),
    btnConfirmSavePreset: $("btnConfirmSavePreset"),

    renameModal: $("renameModal"),
    renameModalTitle: $("renameModalTitle"),
    inputRenameValue: $("inputRenameValue"),
    btnCancelRename: $("btnCancelRename"),
    btnConfirmRename: $("btnConfirmRename"),

    exportModal: $("exportModal"),
    exportProgressPct: $("exportProgressPct"),
    exportProgressBar: $("exportProgressBar"),
    exportCurrentFile: $("exportCurrentFile"),
    exportProgressCount: $("exportProgressCount"),
    exportLastFileSize: $("exportLastFileSize"),
    btnCancelExport: $("btnCancelExport"),

    alertModal: $("alertModal"),
    alertModalBody: $("alertModalBody"),
    btnAlertOk: $("btnAlertOk"),
    windowEdgeGlow: $("windowEdgeGlow"),
    toast: $("toast")
  };

  // ==================== NATIVE BRIDGE (macOS WKWebView + Windows WebView2) ====================
  const isWindowsWebView = Boolean(window.chrome && window.chrome.webview);
  const MOD_KEY = isWindowsWebView ? "Ctrl" : "⌘";

  function photoThumbURL(id) {
    return isWindowsWebView ? `https://wmphoto.local/thumb/${id}` : `wmphoto://thumb/${id}`;
  }

  function photoPreviewURL(id) {
    return isWindowsWebView ? `https://wmphoto.local/preview/${id}` : `wmphoto://preview/${id}`;
  }

  function watermarkAssetURL(id) {
    return isWindowsWebView ? `https://wmphoto.local/wm/${id}` : `wmphoto://wm/${id}`;
  }

  function postNative(payload) {
    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.native) {
      window.webkit.messageHandlers.native.postMessage(payload);
    } else if (window.chrome && window.chrome.webview) {
      window.chrome.webview.postMessage(payload);
    }
  }

  function applyPlatformLabels() {
    if (!isWindowsWebView) return;
    // Swap macOS-specific symbols/terms for Windows users seamlessly
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    let node;
    while ((node = walker.nextNode())) {
      if (node.nodeValue && (node.nodeValue.includes("⌘") || node.nodeValue.includes("访达"))) {
        node.nodeValue = node.nodeValue.replace(/⌘/g, "Ctrl").replace(/访达/g, "资源管理器");
      }
    }
    document.querySelectorAll("[title]").forEach((elNode) => {
      const t = elNode.getAttribute("title");
      if (t && (t.includes("⌘") || t.includes("访达"))) {
        elNode.setAttribute("title", t.replace(/⌘/g, "Ctrl").replace(/访达/g, "资源管理器"));
      }
    });
  }

  function sanitizeVersionObj(ver) {
    return {
      destinationMode: ver.destinationMode || "newSubfolder",
      newSubfolderName: ver.newSubfolderName || "水印导出",
      outputFolderPath: ver.outputFolderPath || state.defaultOutputFolder || "",
      filenameSuffix: ver.filenameSuffix || "",
      overwriteExisting: Boolean(ver.overwriteExisting),
      mpPreset: String(ver.mpPreset ?? "0"),
      customMaxMP: parseFloat(ver.customMaxMP) || 24,
      qualityMode: ver.qualityMode || "autoMatch",
      targetSizeMB: parseFloat(ver.targetSizeMB) || 5,
      qualityTier: ver.qualityTier || "highJPEG"
    };
  }

  function scheduleSavePreferences() {
    clearTimeout(savePrefsTimer);
    savePrefsTimer = setTimeout(() => {
      const cleanGlobal = {
        anchor: state.globalSettings.anchor,
        marginRatio: state.globalSettings.marginRatio,
        scale: state.globalSettings.scale,
        opacity: state.globalSettings.opacity
      };
      if (state.globalSettings.customCenter &&
          typeof state.globalSettings.customCenter.x === "number" &&
          typeof state.globalSettings.customCenter.y === "number") {
        cleanGlobal.customCenter = {
          x: state.globalSettings.customCenter.x,
          y: state.globalSettings.customCenter.y
        };
      }
      const cleanExport = {
        sidebarWidth: state.exportSettings.sidebarWidth,
        sidebarColumns: state.exportSettings.sidebarColumns,
        sidebarThumbSize: state.exportSettings.sidebarThumbSize,
        excludeDash2: Boolean(state.exportSettings.excludeDash2),
        dualVersionEnabled: Boolean(state.exportSettings.dualVersionEnabled),
        autoOpenOutputFolder: Boolean(state.exportSettings.autoOpenOutputFolder),
        versionA: sanitizeVersionObj(state.exportSettings.versionA),
        versionB: sanitizeVersionObj(state.exportSettings.versionB)
      };
      if (state.activeExportPresetId) {
        cleanExport.activeExportPresetId = state.activeExportPresetId;
      }
      postNative({
        action: "savePreferences",
        globalSettings: cleanGlobal,
        exportSettings: cleanExport
      });
    }, 180);
  }

  // ==================== STATE & WATERMARK HELPERS ====================
  function getWatermarkById(wmId) {
    if (!wmId) return null;
    return (state.library.watermarks || []).find((w) => w.id === wmId) || null;
  }

  function getActiveWatermark() {
    return getWatermarkById(state.library.activeWatermarkId);
  }

  /// Returns this photo's independent watermark if assigned (and present in library), else global watermark.
  function getEffectiveWatermarkForPhoto(photo) {
    if (photo && photo.override && photo.override.watermarkId) {
      const ind = getWatermarkById(photo.override.watermarkId);
      if (ind) return ind;
    }
    return getActiveWatermark();
  }

  function hasIndependentWatermark(photo) {
    return Boolean(photo && photo.override && photo.override.watermarkId && getWatermarkById(photo.override.watermarkId));
  }

  function isDash2Photo(fileName) {
    if (!fileName) return false;
    const dotIdx = fileName.lastIndexOf(".");
    const stem = dotIdx > 0 ? fileName.slice(0, dotIdx) : fileName;
    return stem.endsWith("-2");
  }

  function getVisiblePhotos() {
    if (!state.exportSettings.excludeDash2) return state.photos;
    return state.photos.filter((p) => !isDash2Photo(p.fileName));
  }

  function getExcludedDash2Count() {
    if (!state.exportSettings.excludeDash2) return 0;
    return state.photos.reduce((acc, p) => acc + (isDash2Photo(p.fileName) ? 1 : 0), 0);
  }

  function getSelectedPhotosList() {
    const visible = getVisiblePhotos();
    const list = visible.filter((p) => state.selectedPhotoIds.has(p.id));
    if (list.length > 0) return list;
    const active = getSelectedPhoto();
    return active ? [active] : [];
  }

  function getSelectedPhoto() {
    if (!state.selectedPhotoId) return null;
    return getVisiblePhotos().find((p) => p.id === state.selectedPhotoId) || null;
  }

  function getSelectedPhotoIndex() {
    if (!state.selectedPhotoId) return -1;
    return getVisiblePhotos().findIndex((p) => p.id === state.selectedPhotoId);
  }

  function ensureValidSelection() {
    const visible = getVisiblePhotos();
    const visibleIdSet = new Set(visible.map((p) => p.id));

    for (const id of Array.from(state.selectedPhotoIds)) {
      if (!visibleIdSet.has(id)) state.selectedPhotoIds.delete(id);
    }

    if (visible.length === 0) {
      state.selectedPhotoId = null;
      state.selectionAnchorId = null;
      state.selectedPhotoIds.clear();
      return;
    }

    if (!state.selectedPhotoId || !visibleIdSet.has(state.selectedPhotoId)) {
      state.selectedPhotoId = visible[0].id;
    }
    if (state.selectedPhotoIds.size === 0 && state.selectedPhotoId) {
      state.selectedPhotoIds.add(state.selectedPhotoId);
      state.selectionAnchorId = state.selectedPhotoId;
    }
  }

  function hasAnyOverride(photo) {
    if (!photo || !photo.override) return false;
    const ov = photo.override;
    return Boolean(ov.hasPosition) || ov.scale != null || ov.opacity != null || hasIndependentWatermark(photo);
  }

  function hasIndependentScale(photo) {
    return Boolean(photo && photo.override && photo.override.scale != null);
  }

  function hasCustomPosition(photo) {
    return Boolean(photo && photo.override && photo.override.hasPosition);
  }

  function cleanOverrideOrNull(ov) {
    if (!ov) return null;
    const wmValid = Boolean(ov.watermarkId && getWatermarkById(ov.watermarkId));
    if (!wmValid) ov.watermarkId = null;
    if (!ov.hasPosition && ov.scale == null && ov.opacity == null && !ov.watermarkId) return null;
    return ov;
  }

  function getAnchorLabel(anchorId) {
    const a = ANCHORS.find((item) => item.id === anchorId);
    return a ? a.label : "右下";
  }

  // ==================== MATH (EXACT PARITY WITH ImageEngine.m) ====================
  function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v));
  }

  function getVersionMaxMP(ver) {
    const preset = String(ver.mpPreset ?? "0");
    if (preset === "0") return 0;
    if (preset === "custom") {
      const v = parseFloat(ver.customMaxMP);
      return (!isNaN(v) && v > 0) ? v : 0;
    }
    const n = parseFloat(preset);
    return (!isNaN(n) && n > 0) ? n : 0;
  }

  function computeTargetExportSizeForMP(origW, origH, maxMP) {
    const w = Math.round(origW);
    const h = Math.round(origH);
    if (!maxMP || maxMP <= 0) return { width: w, height: h };
    const maxPixels = maxMP * 1_000_000;
    const origPixels = w * h;
    if (origPixels <= maxPixels) return { width: w, height: h };
    const ratio = Math.sqrt(maxPixels / origPixels);
    return {
      width: Math.max(1, Math.round(w * ratio)),
      height: Math.max(1, Math.round(h * ratio))
    };
  }

  function formatMP(w, h) {
    return ((w * h) / 1_000_000).toFixed(1) + " MP";
  }

  function formatBytes(bytes) {
    if (!bytes || bytes <= 0) return "";
    if (bytes >= 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(2) + " MB";
    return Math.round(bytes / 1024) + " KB";
  }

  function anchorCenterNorm(imgW, imgH, wmImgW, wmImgH, anchorId, marginRatio, scale) {
    const anchor = ANCHORS.find((a) => a.id === anchorId) || ANCHORS[8];
    const shortEdge = Math.min(imgW, imgH);
    const wmW = Math.max(1, shortEdge * scale);
    const wmH = Math.max(1, wmW * (wmImgH / wmImgW));
    const margin = shortEdge * clamp(marginRatio, 0, 0.35);

    let originX = 0;
    if (anchor.col === 0) originX = margin;
    else if (anchor.col === 1) originX = (imgW - wmW) / 2;
    else originX = imgW - margin - wmW;

    let originY = 0;
    if (anchor.row === 0) originY = margin;
    else if (anchor.row === 1) originY = (imgH - wmH) / 2;
    else originY = imgH - margin - wmH;

    return {
      x: (originX + wmW / 2) / imgW,
      y: (originY + wmH / 2) / imgH
    };
  }

  function resolvePlacement(imgW, imgH, photo) {
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!wm || wm.width <= 0 || imgW <= 0 || imgH <= 0) return null;
    const wmImgW = wm.width;
    const wmImgH = wm.height;
    const ov = photo && photo.override ? photo.override : null;

    const effScale = clamp(ov && ov.scale != null ? ov.scale : state.globalSettings.scale, 0.02, 1.5);
    const effOpacity = clamp(ov && ov.opacity != null ? ov.opacity : state.globalSettings.opacity, 0.0, 1.0);

    const shortEdge = Math.min(imgW, imgH);
    const wmW = Math.max(1, shortEdge * effScale);
    const wmH = Math.max(1, wmW * (wmImgH / wmImgW));

    let cxNorm, cyNorm;
    if (ov && ov.hasPosition) {
      cxNorm = ov.centerXNorm;
      cyNorm = ov.centerYNorm;
    } else if (state.globalSettings.customCenter &&
               typeof state.globalSettings.customCenter.x === "number" &&
               typeof state.globalSettings.customCenter.y === "number") {
      cxNorm = state.globalSettings.customCenter.x;
      cyNorm = state.globalSettings.customCenter.y;
    } else {
      const c = anchorCenterNorm(
        imgW, imgH, wmImgW, wmImgH,
        state.globalSettings.anchor,
        state.globalSettings.marginRatio,
        effScale
      );
      cxNorm = c.x;
      cyNorm = c.y;
    }

    const left = cxNorm * imgW - wmW / 2;
    const top = cyNorm * imgH - wmH / 2;
    return {
      left,
      top,
      width: wmW,
      height: wmH,
      centerXNorm: cxNorm,
      centerYNorm: cyNorm,
      effectiveScale: effScale,
      effectiveOpacity: effOpacity
    };
  }

  // ==================== TOAST & ALERTS ====================
  function showToast(msg, duration = 2600) {
    if (!msg) return;
    clearTimeout(toastTimer);
    el.toast.textContent = msg;
    el.toast.classList.remove("hidden");
    toastTimer = setTimeout(() => {
      el.toast.classList.add("hidden");
    }, duration);
  }

  function showAlert(msg) {
    el.alertModalBody.textContent = msg;
    el.alertModal.classList.remove("hidden");
  }

  // ==================== SIDEBAR VIEW CONTROLS & RESIZER ====================
  function applySidebarLayoutStyles() {
    const width = clamp(state.exportSettings.sidebarWidth || 264, 224, 480);
    const cols = state.exportSettings.sidebarColumns === 2 ? 2 : 1;
    const thumbSize = clamp(state.exportSettings.sidebarThumbSize || 58, 46, 150);

    el.photoSidebar.style.width = `${width}px`;
    el.photoList.style.setProperty("--thumb-size", `${thumbSize}px`);
    el.photoList.classList.toggle("cols-1", cols === 1);
    el.photoList.classList.toggle("cols-2", cols === 2);
    el.photoList.classList.toggle("large-cards", cols === 1 && thumbSize >= 96);

    el.sliderThumbSize.value = String(thumbSize);
    el.btnCol1.classList.toggle("active", cols === 1);
    el.btnCol2.classList.toggle("active", cols === 2);
  }

  function setupSidebarResizer() {
    let resizing = false;
    let startX = 0;
    let startW = 264;

    el.sidebarResizer.addEventListener("pointerdown", (e) => {
      e.preventDefault();
      resizing = true;
      startX = e.clientX;
      startW = el.photoSidebar.getBoundingClientRect().width;
      el.sidebarResizer.classList.add("resizing");
      el.sidebarResizer.setPointerCapture(e.pointerId);
    });

    el.sidebarResizer.addEventListener("pointermove", (e) => {
      if (!resizing) return;
      const nextW = clamp(Math.round(startW + (e.clientX - startX)), 224, 480);
      state.exportSettings.sidebarWidth = nextW;
      el.photoSidebar.style.width = `${nextW}px`;
    });

    function endResize(e) {
      if (!resizing) return;
      resizing = false;
      el.sidebarResizer.classList.remove("resizing");
      try { el.sidebarResizer.releasePointerCapture(e.pointerId); } catch (_) {}
      scheduleSavePreferences();
    }

    el.sidebarResizer.addEventListener("pointerup", endResize);
    el.sidebarResizer.addEventListener("pointercancel", endResize);
  }

  // ==================== WATERMARK LIBRARY & PER-PHOTO WATERMARK ====================
  function describePresetShort(preset) {
    const scalePct = Math.round((preset.scale || 0.24) * 100);
    const opPct = Math.round((preset.opacity || 0.85) * 100);
    if (preset.mode === "custom") {
      const xPct = Math.round((preset.centerXNorm || 0.5) * 100);
      const yPct = Math.round((preset.centerYNorm || 0.5) * 100);
      return `自定义(${xPct}%,${yPct}%) · 大小${scalePct}% · 透明${opPct}%`;
    }
    const anchorLbl = getAnchorLabel(preset.anchor);
    const marginPct = Math.round((preset.marginRatio || 0) * 1000) / 10;
    return `${anchorLbl} · 距边${marginPct}% · 大小${scalePct}% · 透明${opPct}%`;
  }

  function applyPresetToGlobal(preset, silent = false) {
    const wm = getActiveWatermark();
    if (!wm || !preset) return;

    state.globalSettings.anchor = preset.anchor || "bottomRight";
    state.globalSettings.marginRatio = typeof preset.marginRatio === "number" ? preset.marginRatio : 0.04;
    state.globalSettings.scale = typeof preset.scale === "number" ? preset.scale : 0.24;
    state.globalSettings.opacity = typeof preset.opacity === "number" ? preset.opacity : 0.85;
    if (preset.mode === "custom") {
      state.globalSettings.customCenter = {
        x: typeof preset.centerXNorm === "number" ? preset.centerXNorm : 0.5,
        y: typeof preset.centerYNorm === "number" ? preset.centerYNorm : 0.5
      };
    } else {
      state.globalSettings.customCenter = null;
    }

    state.activePresetId = preset.id;
    wm.lastUsedPresetId = preset.id;
    postNative({ action: "setWatermarkLastPreset", watermarkId: wm.id, presetId: preset.id });
    scheduleSavePreferences();
    renderAll();

    if (!silent) {
      showToast(`已应用全局预设「${preset.name}」`);
    }
  }

  function applyPresetToCurrentPhoto(preset) {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!wm || !photo || !preset) return;

    const effScale = typeof preset.scale === "number" ? preset.scale : state.globalSettings.scale;
    const effOpacity = typeof preset.opacity === "number" ? preset.opacity : state.globalSettings.opacity;

    let cx, cy;
    if (preset.mode === "custom") {
      cx = typeof preset.centerXNorm === "number" ? preset.centerXNorm : 0.5;
      cy = typeof preset.centerYNorm === "number" ? preset.centerYNorm : 0.5;
    } else {
      const c = anchorCenterNorm(
        photo.width, photo.height,
        wm.width, wm.height,
        preset.anchor || "bottomRight",
        typeof preset.marginRatio === "number" ? preset.marginRatio : 0.04,
        effScale
      );
      cx = c.x;
      cy = c.y;
    }

    const existingWmId = photo.override && photo.override.watermarkId ? photo.override.watermarkId : null;
    photo.override = {
      hasPosition: true,
      centerXNorm: clamp(cx, -0.2, 1.2),
      centerYNorm: clamp(cy, -0.2, 1.2),
      scale: clamp(effScale, 0.03, 1.0),
      opacity: clamp(effOpacity, 0.05, 1.0),
      watermarkId: existingWmId
    };
    rememberManualEditFromPhoto(photo);

    renderAll();
    showToast(`已对当前照片应用预设「${preset.name}」`);
  }

  function assignWatermarkToCurrentPhotoOnly(wmId) {
    const photo = getSelectedPhoto();
    const target = getWatermarkById(wmId);
    if (!photo || !target) return;

    updateSelectedPhotoOverride({ watermarkId: wmId }, true);
    renderWatermarkLibraryCard();
    showToast(`已仅对当前照片更换独立水印「${target.name}」（不受全局切换影响）`);
  }

  function resetSelectedPhotoWatermarkOnly() {
    const photo = getSelectedPhoto();
    if (!photo || !hasIndependentWatermark(photo)) return;
    updateSelectedPhotoOverride({ watermarkId: null }, false);
    renderWatermarkLibraryCard();
    showToast("当前照片已恢复跟随全局水印");
  }

  function selectWatermarkFromLibrary(wmId) {
    const target = getWatermarkById(wmId);
    if (!target) return;

    const photo = getSelectedPhoto();
    // Respect Card 1's explicit scope toggle ("仅换当前单张" vs "切换全局水印") with zero ambiguity
    if (photo && state.wmLibraryScope === "current") {
      assignWatermarkToCurrentPhotoOnly(wmId);
      return;
    }

    // Otherwise switch GLOBAL watermark (strictly leaving photos with independent watermarkId untouched!)
    if (state.library.activeWatermarkId === wmId) return;
    state.library.activeWatermarkId = wmId;
    postNative({ action: "selectWatermark", id: wmId });

    const presets = target.presets || [];
    const lastPreset = target.lastUsedPresetId
      ? presets.find((p) => p.id === target.lastUsedPresetId)
      : null;

    const keepNote = (photo && hasIndependentWatermark(photo))
      ? "（当前照片保持独立水印不变）"
      : "";

    if (lastPreset) {
      applyPresetToGlobal(lastPreset, true);
      showToast(`已切换全局水印「${target.name}」· 预设「${lastPreset.name}」${keepNote}`);
    } else {
      state.activePresetId = null;
      renderAll();
      showToast(`已切换全局水印「${target.name}」${keepNote}`);
    }
  }

  // ==================== SAVE POSITION PRESET & RENAME MODALS ====================
  function buildPresetPayloadFromSource(source) {
    const photo = getSelectedPhoto();
    if (source === "current" && photo && hasAnyOverride(photo)) {
      const placement = resolvePlacement(photo.width, photo.height, photo);
      const ov = photo.override;
      if (ov.hasPosition) {
        return {
          mode: "custom",
          anchor: state.globalSettings.anchor,
          marginRatio: state.globalSettings.marginRatio,
          centerXNorm: ov.centerXNorm,
          centerYNorm: ov.centerYNorm,
          scale: placement ? placement.effectiveScale : state.globalSettings.scale,
          opacity: placement ? placement.effectiveOpacity : state.globalSettings.opacity
        };
      }
      return {
        mode: state.globalSettings.customCenter ? "custom" : "anchor",
        anchor: state.globalSettings.anchor,
        marginRatio: state.globalSettings.marginRatio,
        centerXNorm: state.globalSettings.customCenter ? state.globalSettings.customCenter.x : 0.5,
        centerYNorm: state.globalSettings.customCenter ? state.globalSettings.customCenter.y : 0.5,
        scale: placement ? placement.effectiveScale : state.globalSettings.scale,
        opacity: placement ? placement.effectiveOpacity : state.globalSettings.opacity
      };
    }

    const g = state.globalSettings;
    if (g.customCenter) {
      return {
        mode: "custom",
        anchor: g.anchor,
        marginRatio: g.marginRatio,
        centerXNorm: g.customCenter.x,
        centerYNorm: g.customCenter.y,
        scale: g.scale,
        opacity: g.opacity
      };
    }

    return {
      mode: "anchor",
      anchor: g.anchor,
      marginRatio: g.marginRatio,
      centerXNorm: 0.5,
      centerYNorm: 0.5,
      scale: g.scale,
      opacity: g.opacity
    };
  }

  function suggestPresetName(payload) {
    const scalePct = Math.round((payload.scale || 0.24) * 100);
    if (payload.mode === "custom") {
      const xPct = Math.round((payload.centerXNorm || 0.5) * 100);
      const yPct = Math.round((payload.centerYNorm || 0.5) * 100);
      return `自定义(${xPct}%,${yPct}%) · ${scalePct}%`;
    }
    return `${getAnchorLabel(payload.anchor)} · ${scalePct}%`;
  }

  function updateSavePresetModalPreview() {
    el.btnSourceCurrent.classList.toggle("active", savePresetSource === "current");
    el.btnSourceGlobal.classList.toggle("active", savePresetSource === "global");
    const payload = buildPresetPayloadFromSource(savePresetSource);
    el.savePresetSummary.textContent = `将保存参数：${describePresetShort(payload)}`;
    return payload;
  }

  function openSavePresetModal(preferCurrent = false) {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!wm) {
      showAlert("请先导入或选择一个 PNG 水印。");
      return;
    }

    const hasCurrentOverride = hasAnyOverride(photo);
    el.savePresetSourceWrap.classList.toggle("hidden", !hasCurrentOverride);
    savePresetSource = (hasCurrentOverride && (preferCurrent || state.scope === "current")) ? "current" : "global";

    const payload = updateSavePresetModalPreview();
    el.inputPresetName.value = suggestPresetName(payload);
    el.savePresetModal.classList.remove("hidden");
    setTimeout(() => {
      el.inputPresetName.focus();
      el.inputPresetName.select();
    }, 30);
  }

  function confirmSavePreset() {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!wm) return;
    const payload = buildPresetPayloadFromSource(savePresetSource);
    const name = el.inputPresetName.value.trim() || suggestPresetName(payload);
    payload.name = name;

    postNative({
      action: "savePositionPreset",
      watermarkId: wm.id,
      preset: payload
    });
    el.savePresetModal.classList.add("hidden");
  }

  function openRenameModal(ctx, title, currentValue) {
    renameContext = ctx;
    el.renameModalTitle.textContent = title;
    el.inputRenameValue.value = currentValue || "";
    el.renameModal.classList.remove("hidden");
    setTimeout(() => {
      el.inputRenameValue.focus();
      el.inputRenameValue.select();
    }, 30);
  }

  function confirmRename() {
    if (!renameContext) return;
    const newName = el.inputRenameValue.value.trim();
    if (!newName) return;

    if (renameContext.kind === "watermark") {
      postNative({ action: "renameWatermark", id: renameContext.watermarkId, name: newName });
    } else if (renameContext.kind === "preset") {
      postNative({
        action: "renamePositionPreset",
        watermarkId: renameContext.watermarkId,
        presetId: renameContext.presetId,
        name: newName
      });
    } else if (renameContext.kind === "exportPreset") {
      postNative({
        action: "renameExportPreset",
        id: renameContext.exportPresetId,
        name: newName
      });
    }
    renameContext = null;
    el.renameModal.classList.add("hidden");
  }

  // ==================== BUILD 9-GRIDS ====================
  function buildNineGrids() {
    el.globalNineGrid.innerHTML = "";
    el.currentNineGrid.innerHTML = "";

    ANCHORS.forEach((a) => {
      const gBtn = document.createElement("button");
      gBtn.className = "grid-anchor-btn";
      gBtn.dataset.anchor = a.id;
      gBtn.innerHTML = `<span class="grid-dot"></span><span>${a.label}</span>`;
      gBtn.addEventListener("click", () => {
        state.globalSettings.anchor = a.id;
        state.globalSettings.customCenter = null;
        state.activePresetId = null;
        scheduleSavePreferences();
        renderAll();
      });
      el.globalNineGrid.appendChild(gBtn);

      const cBtn = document.createElement("button");
      cBtn.className = "grid-anchor-btn";
      cBtn.dataset.anchor = a.id;
      cBtn.innerHTML = `<span class="grid-dot"></span><span>${a.label}</span>`;
      cBtn.addEventListener("click", () => {
        snapSelectedPhotoToAnchor(a.id);
      });
      el.currentNineGrid.appendChild(cBtn);
    });
  }

  // ==================== PER-PHOTO ADJUSTMENT & SYNC MEMORY ====================
  function rememberManualEditFromPhoto(photo) {
    if (!photo || !hasAnyOverride(photo)) return;
    const ov = photo.override;
    state.lastManualEdit = {
      sourcePhotoId: photo.id,
      sourceFileName: photo.fileName,
      hasPosition: Boolean(ov.hasPosition),
      centerXNorm: ov.hasPosition ? ov.centerXNorm : null,
      centerYNorm: ov.hasPosition ? ov.centerYNorm : null,
      scale: ov.scale != null ? ov.scale : null,
      opacity: ov.opacity != null ? ov.opacity : null,
      watermarkId: ov.watermarkId || null
    };
  }

  function describeMemorizedEdit(mem) {
    if (!mem) return "";
    const parts = [];
    if (mem.watermarkId) {
      const wm = getWatermarkById(mem.watermarkId);
      parts.push(wm ? `水印:${wm.name}` : "独立水印");
    }
    if (mem.hasPosition) parts.push("位置");
    if (mem.scale != null) parts.push(`大小${Math.round(mem.scale * 100)}%`);
    if (mem.opacity != null) parts.push(`透明${Math.round(mem.opacity * 100)}%`);
    const detail = parts.length > 0 ? parts.join("+") : "修改";
    return `${mem.sourceFileName} (${detail})`;
  }

  function syncMemorizedEditToSelected() {
    const mem = state.lastManualEdit;
    if (!mem) {
      showToast("请先手动修改一张照片的水印位置、大小或水印样式");
      return;
    }
    const targets = getSelectedPhotosList();
    if (targets.length === 0) {
      showToast("请先在图片库中选择至少一张照片");
      return;
    }

    // Apply memorized edit to every selected photo WITHOUT overwriting state.lastManualEdit!
    targets.forEach((p) => {
      p.override = cleanOverrideOrNull({
        hasPosition: Boolean(mem.hasPosition),
        centerXNorm: mem.hasPosition ? mem.centerXNorm : null,
        centerYNorm: mem.hasPosition ? mem.centerYNorm : null,
        scale: mem.scale != null ? mem.scale : null,
        opacity: mem.opacity != null ? mem.opacity : null,
        watermarkId: mem.watermarkId || null
      });
    });

    renderAll();
    const msg = targets.length === 1
      ? `已将「${mem.sourceFileName}」的修改同步到当前照片`
      : `已将「${mem.sourceFileName}」的修改同步到 ${targets.length} 张选中照片`;
    showToast(msg, 2800);
  }

  function renderSyncControls() {
    const mem = state.lastManualEdit;
    const selectedList = getSelectedPhotosList();
    const canSync = Boolean(mem && selectedList.length > 0 && (state.library.watermarks || []).length > 0);

    el.syncMemoryBar.classList.toggle("hidden", !canSync);
    el.btnSyncTop.classList.toggle("hidden", !canSync);
    if (!canSync) return;

    const desc = describeMemorizedEdit(mem);
    el.syncMemoryDesc.textContent = desc;
    el.syncMemoryDesc.title = `上次手动修改：${desc}`;

    const n = selectedList.length;
    el.btnSyncSidebar.textContent = n > 1 ? `同步 (${n}张)` : "同步";
    el.btnSyncTop.textContent = n > 1 ? `同步上次修改 (${n}张)` : "同步上次修改";
    el.btnSyncTop.title = `同步「${desc}」到当前选中的 ${n} 张照片`;
  }

  function renderWindowEdgeGlow() {
    const photo = getSelectedPhoto();
    if (!photo) {
      el.windowEdgeGlow.className = "window-edge-glow glow-idle";
      return;
    }
    if (hasAnyOverride(photo)) {
      el.windowEdgeGlow.className = "window-edge-glow glow-orange";
    } else {
      el.windowEdgeGlow.className = "window-edge-glow glow-blue";
    }
  }

  function updateSelectedPhotoOverride(patch, recordMemory = true) {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!photo || (!wm && !patch.watermarkId)) return;

    const base = photo.override
      ? { ...photo.override }
      : {
          hasPosition: false,
          centerXNorm: null,
          centerYNorm: null,
          scale: null,
          opacity: null,
          watermarkId: null
        };

    if (patch.watermarkId !== undefined) {
      base.watermarkId = patch.watermarkId;
    }

    if (patch.centerXNorm !== undefined || patch.centerYNorm !== undefined) {
      const current = resolvePlacement(photo.width, photo.height, photo);
      base.hasPosition = true;
      base.centerXNorm = clamp(
        patch.centerXNorm !== undefined ? patch.centerXNorm : (base.centerXNorm ?? (current ? current.centerXNorm : 0.5)),
        -0.2, 1.2
      );
      base.centerYNorm = clamp(
        patch.centerYNorm !== undefined ? patch.centerYNorm : (base.centerYNorm ?? (current ? current.centerYNorm : 0.5)),
        -0.2, 1.2
      );
    }

    if (patch.scale !== undefined) {
      base.scale = patch.scale === null ? null : clamp(patch.scale, 0.03, 1.0);
    }

    if (patch.opacity !== undefined) {
      base.opacity = patch.opacity === null ? null : clamp(patch.opacity, 0.05, 1.0);
    }

    photo.override = cleanOverrideOrNull(base);
    if (recordMemory && photo.override) {
      rememberManualEditFromPhoto(photo);
    }

    renderCanvasWatermarkOnly();
    renderSinglePhotoSizeBar();
    renderTopBar();
    renderSidebarBadges();
    renderSyncControls();
    renderCurrentPhotoInspector();
    renderGlobalIndependentNote();
    renderWindowEdgeGlow();
  }

  function resetSelectedPhotoScaleOnly() {
    const photo = getSelectedPhoto();
    if (!photo || !hasIndependentScale(photo)) return;
    updateSelectedPhotoOverride({ scale: null }, false);
    showToast("当前照片水印大小已恢复跟随右侧整体滑块");
  }

  function snapSelectedPhotoToAnchor(anchorId) {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!photo || !wm) return;
    const effScale = hasIndependentScale(photo) ? photo.override.scale : state.globalSettings.scale;
    const c = anchorCenterNorm(
      photo.width, photo.height,
      wm.width, wm.height,
      anchorId,
      state.globalSettings.marginRatio,
      effScale
    );
    updateSelectedPhotoOverride({ centerXNorm: c.x, centerYNorm: c.y });
  }

  function resetSelectedPhoto() {
    const photo = getSelectedPhoto();
    if (!photo || !hasAnyOverride(photo)) return;
    photo.override = null;
    showToast("当前照片已恢复全局水印设置");
    renderAll();
  }

  function resetAllPhotosToGlobal() {
    const visible = getVisiblePhotos();
    visible.forEach((p) => { p.override = null; });
    showToast(`已将全部 ${visible.length} 张照片恢复为全局默认`);
    renderAll();
  }

  function applySelectedToAll() {
    const photo = getSelectedPhoto();
    if (!photo) return;
    const visible = getVisiblePhotos();
    if (hasAnyOverride(photo)) {
      const ov = photo.override;
      if (ov.watermarkId && getWatermarkById(ov.watermarkId)) {
        state.library.activeWatermarkId = ov.watermarkId;
        postNative({ action: "selectWatermark", id: ov.watermarkId });
      }
      if (ov.scale != null) state.globalSettings.scale = ov.scale;
      if (ov.opacity != null) state.globalSettings.opacity = ov.opacity;
      if (ov.hasPosition) {
        state.globalSettings.customCenter = { x: ov.centerXNorm, y: ov.centerYNorm };
      }
      state.activePresetId = null;
      visible.forEach((p) => { p.override = null; });
      scheduleSavePreferences();
      showToast(`已将当前水印、位置与大小应用到全部 ${visible.length} 张照片`);
      renderAll();
    } else {
      resetAllPhotosToGlobal();
    }
  }

  // ==================== EXPORT DIALOG (SINGLE / DUAL-VERSION + EXPORT PRESETS) ====================
  function describeSingleVersionCompact(ver) {
    const maxMP = getVersionMaxMP(ver);
    const mpText = maxMP > 0 ? `≤${maxMP}MP` : "原分辨率";
    let qText = "智能匹配";
    if (ver.qualityMode === "targetSize") {
      qText = `≤${parseFloat(ver.targetSizeMB) || 5}MB`;
    } else if (ver.qualityMode === "tier") {
      const map = { ultraJPEG: "JPG98%", highJPEG: "JPG90%", standardJPEG: "JPG82%", compactJPEG: "JPG68%", losslessPNG: "PNG" };
      qText = map[ver.qualityTier] || "JPG90%";
    }
    const suf = ver.filenameSuffix ? `后缀「${ver.filenameSuffix}」` : "原名";
    return `${suf} · ${mpText} · ${qText}`;
  }

  function buildCompactExportSummary() {
    const a = state.exportSettings.versionA;
    if (state.exportSettings.dualVersionEnabled) {
      const b = state.exportSettings.versionB;
      return `双版本：A(${a.filenameSuffix || "原名"}) + B(${b.filenameSuffix || "原名"})`;
    }
    return describeSingleVersionCompact(a);
  }

  function openExportDialog(preferredScope = null) {
    if (state.isExporting) return;
    if (!el.exportSettingsModal.classList.contains("hidden")) return;

    const visible = getVisiblePhotos();
    if (visible.length === 0) {
      showAlert('当前没有可导出的照片（请导入照片，或检查是否因勾选剔除 "-2" 而全部被过滤）。');
      return;
    }
    const anyWmReady = Boolean(getActiveWatermark()) || visible.some((p) => hasIndependentWatermark(p));
    if (!anyWmReady) {
      showAlert("请先在右侧水印库中导入或选择 PNG 水印图片。");
      return;
    }

    const selectedList = getSelectedPhotosList();
    if (preferredScope === "selected" && selectedList.length > 0) {
      state.exportDialogScope = "selected";
    } else if (preferredScope === "all") {
      state.exportDialogScope = "all";
    } else {
      state.exportDialogScope = selectedList.length > 1 ? "selected" : "all";
    }

    rebuildExportColumnsDOM();
    renderExportDialogState();
    el.exportSettingsModal.classList.remove("hidden");
  }

  function closeExportDialog() {
    el.exportSettingsModal.classList.add("hidden");
  }

  function getExportTargetList() {
    return state.exportDialogScope === "selected" ? getSelectedPhotosList() : getVisiblePhotos();
  }

  function getVersionBySlot(slot) {
    return slot === "B" ? state.exportSettings.versionB : state.exportSettings.versionA;
  }

  function createExportVersionColumnEl(slot) {
    const ver = getVersionBySlot(slot);
    const isDual = Boolean(state.exportSettings.dualVersionEnabled);
    const col = document.createElement("div");
    col.className = "export-version-col";
    col.dataset.slot = slot;

    const badgeClass = slot === "B" ? "ver-b" : "ver-a";
    const badgeLabel = isDual ? (slot === "B" ? "版本 B" : "版本 A") : "导出配置";

    col.innerHTML = `
      <div class="version-col-header">
        <span class="version-badge ${badgeClass}">${badgeLabel}</span>
        <span class="version-col-summary truncate-text" data-role="colSummary"></span>
      </div>

      <!-- Destination -->
      <div class="dialog-section">
        <div class="dialog-section-title">导出位置</div>
        <div class="segmented cols-3">
          <button class="seg-btn" type="button" data-action="dest" data-val="sameAsOriginal">原图文件夹</button>
          <button class="seg-btn" type="button" data-action="dest" data-val="newSubfolder">新建子文件夹</button>
          <button class="seg-btn" type="button" data-action="dest" data-val="customFolder">自定义文件夹</button>
        </div>

        <div class="dest-detail-box hidden" data-role="destOriginalHint">
          直接保存到每张原图所在的同一目录。建议添加后缀区分原图（未勾选覆盖时会自动编号）。
        </div>

        <div class="dest-detail-box hidden" data-role="destSubfolderBox">
          <div class="inline-row-gap">
            <span class="field-label">子文件夹名：</span>
            <input class="text-input flex-1" type="text" data-input="newSubfolderName" placeholder="例如：水印导出" />
          </div>
        </div>

        <div class="dest-detail-box hidden" data-role="destCustomBox">
          <div class="folder-picker-row">
            <div class="folder-path-box" data-role="outputFolderDisplay"></div>
            <button class="btn secondary small" type="button" data-action="pickFolder">选择…</button>
            <button class="btn secondary small" type="button" data-action="openFolder">打开</button>
          </div>
        </div>
      </div>

      <!-- Naming -->
      <div class="dialog-section">
        <div class="dialog-section-title">文件命名</div>
        <div class="inline-row-gap">
          <label class="field-label">后缀</label>
          <input class="text-input suffix-input" type="text" data-input="filenameSuffix" placeholder="留空保持原名，如 -WM L" />
          <span class="filename-preview mono" data-role="filenamePreview"></span>
        </div>
        <label class="checkbox-row compact">
          <input type="checkbox" data-input="overwriteExisting" />
          <span>目标目录同名文件直接覆盖</span>
        </label>
      </div>

      <!-- MP Resolution Cap -->
      <div class="dialog-section">
        <div class="dialog-section-title">分辨率缩限（MP 百万像素 · 不扩大）</div>
        <div class="mp-presets-row" data-role="mpBtns">
          <button class="pill-btn" type="button" data-action="mp" data-val="0">不限制</button>
          <button class="pill-btn" type="button" data-action="mp" data-val="24">24 MP (不扩大)</button>
          <button class="pill-btn" type="button" data-action="mp" data-val="16">16 MP</button>
          <button class="pill-btn" type="button" data-action="mp" data-val="12">12 MP</button>
          <button class="pill-btn" type="button" data-action="mp" data-val="8">8 MP</button>
          <button class="pill-btn" type="button" data-action="mp" data-val="4">4 MP</button>
          <button class="pill-btn" type="button" data-action="mp" data-val="custom">自定义…</button>
        </div>
        <div class="inline-row-gap hidden" data-role="customMPRow">
          <span class="field-label">自定义上限：</span>
          <input class="text-input num-input" type="number" min="0.5" max="200" step="0.5" data-input="customMaxMP" />
          <span class="field-label">MP (不扩大)</span>
        </div>
        <div class="dialog-info-note" data-role="mpPreviewNote"></div>
      </div>

      <!-- Quality & File Size -->
      <div class="dialog-section">
        <div class="dialog-section-title">导出画质与文件体积</div>
        <div class="segmented cols-3">
          <button class="seg-btn" type="button" data-action="qmode" data-val="autoMatch">不限制 (自适应)</button>
          <button class="seg-btn" type="button" data-action="qmode" data-val="targetSize">限制体积 (MB)</button>
          <button class="seg-btn" type="button" data-action="qmode" data-val="tier">固定档位/PNG</button>
        </div>

        <div class="dest-detail-box hidden" data-role="qAutoBox">
          自动匹配原图体积与像素比例，在不再次损失视觉画质的前提下控制体积紧凑 (JPG)。
        </div>

        <div class="control-stack hidden" data-role="qTargetBox">
          <div class="mp-presets-row" data-role="mbBtns">
            <button class="pill-btn" type="button" data-action="mb" data-val="1">1 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="2">2 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="3">3 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="4.5">4.5 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="5">5 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="8">8 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="10">10 MB</button>
            <button class="pill-btn" type="button" data-action="mb" data-val="15">15 MB</button>
          </div>
          <div class="inline-row-gap">
            <span class="field-label">单张不超过：</span>
            <input class="text-input num-input" type="number" min="0.1" max="100" step="0.1" data-input="targetSizeMB" />
            <span class="field-label">MB (JPG)</span>
          </div>
        </div>

        <div class="control-stack hidden" data-role="qTierBox">
          <select class="select-input" data-input="qualityTier">
            <option value="ultraJPEG">极高画质 (JPG 98%)</option>
            <option value="highJPEG">高清推荐 (JPG 90%)</option>
            <option value="standardJPEG">标准分享 (JPG 82%)</option>
            <option value="compactJPEG">轻量压缩 (JPG 68%)</option>
            <option value="losslessPNG">无损原画 (PNG)</option>
          </select>
          <div class="field-hint" data-role="tierHint"></div>
        </div>
      </div>
    `;

    // Bind column interactions cleanly
    col.querySelectorAll('[data-action="dest"]').forEach((btn) => {
      btn.addEventListener("click", () => {
        ver.destinationMode = btn.dataset.val;
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        renderExportDialogState();
        renderExportFooter();
      });
    });

    col.querySelector('[data-action="pickFolder"]').addEventListener("click", () => {
      postNative({
        action: "pickOutputFolder",
        currentPath: ver.outputFolderPath || state.defaultOutputFolder,
        slot
      });
    });

    col.querySelector('[data-action="openFolder"]').addEventListener("click", () => {
      postNative({
        action: "openOutputFolder",
        path: ver.outputFolderPath || state.defaultOutputFolder
      });
    });

    col.querySelector('[data-input="newSubfolderName"]').addEventListener("input", (e) => {
      ver.newSubfolderName = e.target.value;
      state.activeExportPresetId = null;
      scheduleSavePreferences();
      syncExportColumnValues(col, ver);
      renderExportPresetsStrip();
      renderExportFooter();
    });

    col.querySelector('[data-input="filenameSuffix"]').addEventListener("input", (e) => {
      ver.filenameSuffix = e.target.value;
      state.activeExportPresetId = null;
      scheduleSavePreferences();
      syncExportColumnValues(col, ver);
      renderExportPresetsStrip();
      renderExportFooter();
    });

    col.querySelector('[data-input="overwriteExisting"]').addEventListener("change", (e) => {
      ver.overwriteExisting = e.target.checked;
      state.activeExportPresetId = null;
      scheduleSavePreferences();
      renderExportPresetsStrip();
    });

    col.querySelectorAll('[data-action="mp"]').forEach((btn) => {
      btn.addEventListener("click", () => {
        ver.mpPreset = btn.dataset.val;
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        renderExportDialogState();
        renderTopBar();
        renderExportFooter();
      });
    });

    col.querySelector('[data-input="customMaxMP"]').addEventListener("input", (e) => {
      const val = parseFloat(e.target.value);
      if (!isNaN(val) && val > 0) {
        ver.customMaxMP = val;
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        syncExportColumnValues(col, ver);
        renderTopBar();
        renderExportPresetsStrip();
        renderExportFooter();
      }
    });

    col.querySelectorAll('[data-action="qmode"]').forEach((btn) => {
      btn.addEventListener("click", () => {
        ver.qualityMode = btn.dataset.val;
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        renderExportDialogState();
        renderExportFooter();
      });
    });

    col.querySelectorAll('[data-action="mb"]').forEach((btn) => {
      btn.addEventListener("click", () => {
        ver.targetSizeMB = parseFloat(btn.dataset.val) || 4.5;
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        renderExportDialogState();
        renderExportFooter();
      });
    });

    col.querySelector('[data-input="targetSizeMB"]').addEventListener("input", (e) => {
      const val = parseFloat(e.target.value);
      if (!isNaN(val) && val > 0) {
        ver.targetSizeMB = val;
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        syncExportColumnValues(col, ver);
        renderExportPresetsStrip();
        renderExportFooter();
      }
    });

    col.querySelector('[data-input="qualityTier"]').addEventListener("change", (e) => {
      ver.qualityTier = e.target.value;
      state.activeExportPresetId = null;
      scheduleSavePreferences();
      renderExportDialogState();
      renderExportFooter();
    });

    return col;
  }

  function rebuildExportColumnsDOM() {
    const isDual = Boolean(state.exportSettings.dualVersionEnabled);
    el.exportDialogCard.classList.toggle("dual-mode", isDual);
    el.exportColumnsGrid.classList.toggle("dual-col", isDual);
    el.exportColumnsGrid.classList.toggle("single-col", !isDual);

    el.exportColumnsGrid.innerHTML = "";
    el.exportColumnsGrid.appendChild(createExportVersionColumnEl("A"));
    if (isDual) {
      el.exportColumnsGrid.appendChild(createExportVersionColumnEl("B"));
    }
  }

  function syncExportColumnValues(col, ver) {
    const visible = getVisiblePhotos();
    const samplePhoto = getSelectedPhoto() || visible[0];

    col.querySelector('[data-role="colSummary"]').textContent = describeSingleVersionCompact(ver);

    // Destination
    const dm = ver.destinationMode || "newSubfolder";
    col.querySelectorAll('[data-action="dest"]').forEach((b) => {
      b.classList.toggle("active", b.dataset.val === dm);
    });
    col.querySelector('[data-role="destOriginalHint"]').classList.toggle("hidden", dm !== "sameAsOriginal");
    col.querySelector('[data-role="destSubfolderBox"]').classList.toggle("hidden", dm !== "newSubfolder");
    col.querySelector('[data-role="destCustomBox"]').classList.toggle("hidden", dm !== "customFolder");

    const subInput = col.querySelector('[data-input="newSubfolderName"]');
    if (document.activeElement !== subInput) subInput.value = ver.newSubfolderName || "水印导出";

    const outPath = ver.outputFolderPath || state.defaultOutputFolder || "";
    let shortPath = outPath || "未选择文件夹";
    if (!isWindowsWebView && state.homeDir && shortPath.startsWith(state.homeDir)) {
      shortPath = "~" + shortPath.slice(state.homeDir.length);
    }
    const folderBox = col.querySelector('[data-role="outputFolderDisplay"]');
    folderBox.textContent = shortPath;
    folderBox.title = outPath;

    // Naming
    const sufInput = col.querySelector('[data-input="filenameSuffix"]');
    if (document.activeElement !== sufInput) sufInput.value = ver.filenameSuffix || "";
    col.querySelector('[data-input="overwriteExisting"]').checked = Boolean(ver.overwriteExisting);

    const sampleOrig = samplePhoto ? samplePhoto.fileName : "DSC_0001.jpg";
    const dotIdx = sampleOrig.lastIndexOf(".");
    const stem = dotIdx > 0 ? sampleOrig.slice(0, dotIdx) : sampleOrig;
    const isPNG = ver.qualityMode === "tier" && ver.qualityTier === "losslessPNG";
    const ext = isPNG ? "png" : "jpg";
    col.querySelector('[data-role="filenamePreview"]').textContent = `${stem}${ver.filenameSuffix || ""}.${ext}`;

    // MP
    const mpPreset = String(ver.mpPreset ?? "0");
    col.querySelectorAll('[data-action="mp"]').forEach((b) => {
      b.classList.toggle("active", b.dataset.val === mpPreset);
    });
    col.querySelector('[data-role="customMPRow"]').classList.toggle("hidden", mpPreset !== "custom");
    const mpInput = col.querySelector('[data-input="customMaxMP"]');
    if (document.activeElement !== mpInput) mpInput.value = String(ver.customMaxMP || 24);

    const maxMP = getVersionMaxMP(ver);
    const mpNote = col.querySelector('[data-role="mpPreviewNote"]');
    if (samplePhoto) {
      const target = computeTargetExportSizeForMP(samplePhoto.width, samplePhoto.height, maxMP);
      const downscaled = target.width !== samplePhoto.width || target.height !== samplePhoto.height;
      if (maxMP <= 0) {
        mpNote.textContent = `原分辨率：${samplePhoto.width}×${samplePhoto.height} (${formatMP(samplePhoto.width, samplePhoto.height)})`;
      } else if (downscaled) {
        mpNote.textContent = `${samplePhoto.width}×${samplePhoto.height} (${formatMP(samplePhoto.width, samplePhoto.height)}) → ${target.width}×${target.height} (${formatMP(target.width, target.height)})`;
      } else {
        mpNote.textContent = `${samplePhoto.width}×${samplePhoto.height} (${formatMP(samplePhoto.width, samplePhoto.height)}) · 未超 ${maxMP} MP，不扩大`;
      }
    } else {
      mpNote.textContent = maxMP > 0 ? `仅缩小超过 ${maxMP} MP 的照片，不扩大` : "保持原始分辨率导出";
    }

    // Quality
    const qm = ver.qualityMode || "autoMatch";
    col.querySelectorAll('[data-action="qmode"]').forEach((b) => {
      b.classList.toggle("active", b.dataset.val === qm);
    });
    col.querySelector('[data-role="qAutoBox"]').classList.toggle("hidden", qm !== "autoMatch");
    col.querySelector('[data-role="qTargetBox"]').classList.toggle("hidden", qm !== "targetSize");
    col.querySelector('[data-role="qTierBox"]').classList.toggle("hidden", qm !== "tier");

    const tMB = parseFloat(ver.targetSizeMB) || 4.5;
    col.querySelectorAll('[data-action="mb"]').forEach((b) => {
      b.classList.toggle("active", Math.abs(parseFloat(b.dataset.val) - tMB) < 0.001);
    });
    const mbInput = col.querySelector('[data-input="targetSizeMB"]');
    if (document.activeElement !== mbInput) mbInput.value = String(tMB);

    const tierSelect = col.querySelector('[data-input="qualityTier"]');
    tierSelect.value = ver.qualityTier || "highJPEG";
    col.querySelector('[data-role="tierHint"]').textContent = QUALITY_HINTS[ver.qualityTier] || "";
  }

  function renderExportPresetsStrip() {
    el.exportPresetsStrip.innerHTML = "";
    const rawPresets = state.exportPresets || [];
    if (rawPresets.length === 0) {
      el.exportPresetsStrip.innerHTML = '<span class="field-hint">暂无导出预设</span>';
      return;
    }

    // Prioritize presets matching the current mode (Single vs Dual) at the front of the strip
    const isDual = Boolean(state.exportSettings.dualVersionEnabled);
    const presets = [...rawPresets].sort((a, b) => {
      const aMatch = Boolean(a.dualVersionEnabled) === isDual ? 0 : 1;
      const bMatch = Boolean(b.dualVersionEnabled) === isDual ? 0 : 1;
      return aMatch - bMatch;
    });

    const frag = document.createDocumentFragment();
    presets.forEach((p) => {
      const chip = document.createElement("div");
      chip.className = "export-preset-chip" + (state.activeExportPresetId === p.id ? " active" : "");

      const modeTag = p.dualVersionEnabled ? "双版" : "单版";
      chip.innerHTML = `
        <span>[${modeTag}] ${escapeHtml(p.name)}</span>
        <button class="chip-mini-btn btn-rename-ep" type="button" title="重命名预设">✎</button>
        <button class="chip-mini-btn danger btn-del-ep" type="button" title="删除预设">×</button>
      `;

      chip.addEventListener("click", (e) => {
        if (e.target.closest(".chip-mini-btn")) return;
        applyExportPreset(p);
      });

      chip.querySelector(".btn-rename-ep").addEventListener("click", (e) => {
        e.stopPropagation();
        openRenameModal({ kind: "exportPreset", exportPresetId: p.id }, "重命名导出预设", p.name);
      });

      chip.querySelector(".btn-del-ep").addEventListener("click", (e) => {
        e.stopPropagation();
        if (state.activeExportPresetId === p.id) state.activeExportPresetId = null;
        postNative({ action: "deleteExportPreset", id: p.id });
      });

      frag.appendChild(chip);
    });
    el.exportPresetsStrip.appendChild(frag);
  }

  function applyExportPreset(preset, silent = false) {
    if (!preset) return;
    state.exportSettings.dualVersionEnabled = Boolean(preset.dualVersionEnabled);
    if (typeof preset.autoOpenOutputFolder === "boolean") {
      state.exportSettings.autoOpenOutputFolder = preset.autoOpenOutputFolder;
    }
    if (preset.versionA) {
      state.exportSettings.versionA = sanitizeVersionObj({ ...makeDefaultVersionA(state.defaultOutputFolder), ...preset.versionA });
    }
    if (preset.versionB) {
      state.exportSettings.versionB = sanitizeVersionObj({ ...makeDefaultVersionB(state.defaultOutputFolder), ...preset.versionB });
    }
    state.activeExportPresetId = preset.id;
    scheduleSavePreferences();

    if (!el.exportSettingsModal.classList.contains("hidden")) {
      rebuildExportColumnsDOM();
      renderExportDialogState();
    }
    renderTopBar();
    renderExportFooter();
    if (!silent) {
      showToast(`已载入导出预设「${preset.name}」`);
    }
  }

  function openSaveExportPresetModal() {
    const isDual = Boolean(state.exportSettings.dualVersionEnabled);
    const a = state.exportSettings.versionA;
    const b = state.exportSettings.versionB;

    const defaultName = isDual
      ? `双版本 (${a.filenameSuffix || "A"} + ${b.filenameSuffix || "B"})`
      : `单版本 (${describeSingleVersionCompact(a)})`;

    el.inputExportPresetName.value = defaultName;
    el.saveExportPresetSummary.textContent = isDual
      ? `版本 A：${describeSingleVersionCompact(a)}\n版本 B：${describeSingleVersionCompact(b)}`
      : `配置：${describeSingleVersionCompact(a)}`;

    el.saveExportPresetModal.classList.remove("hidden");
    setTimeout(() => {
      el.inputExportPresetName.focus();
      el.inputExportPresetName.select();
    }, 30);
  }

  function confirmSaveExportPreset() {
    const name = el.inputExportPresetName.value.trim() || "自定义导出预设";
    postNative({
      action: "saveExportPreset",
      preset: {
        name,
        dualVersionEnabled: Boolean(state.exportSettings.dualVersionEnabled),
        autoOpenOutputFolder: Boolean(state.exportSettings.autoOpenOutputFolder),
        versionA: sanitizeVersionObj(state.exportSettings.versionA),
        versionB: sanitizeVersionObj(state.exportSettings.versionB)
      }
    });
    el.saveExportPresetModal.classList.add("hidden");
  }

  function renderExportDialogState() {
    const visible = getVisiblePhotos();
    const selectedList = getSelectedPhotosList();
    if (state.exportDialogScope === "selected" && selectedList.length === 0) {
      state.exportDialogScope = "all";
    }

    renderExportPresetsStrip();

    // Scope radios
    el.scopeCardAll.querySelector("input").checked = state.exportDialogScope === "all";
    el.scopeCardSelected.querySelector("input").checked = state.exportDialogScope === "selected";
    el.scopeCardAll.classList.toggle("selected", state.exportDialogScope === "all");
    el.scopeCardSelected.classList.toggle("selected", state.exportDialogScope === "selected");
    el.scopeAllCountText.textContent = `共 ${visible.length} 张`;
    el.scopeSelectedCountText.textContent = selectedList.length > 1
      ? `已多选 ${selectedList.length} 张 (${MOD_KEY} 多选)`
      : `当前选中 ${selectedList.length} 张`;

    // Dual toggle
    const isDual = Boolean(state.exportSettings.dualVersionEnabled);
    el.chkDualVersion.checked = isDual;
    el.dualToggleCard.classList.toggle("active", isDual);

    // Sync column values
    el.exportColumnsGrid.querySelectorAll(".export-version-col").forEach((col) => {
      const slot = col.dataset.slot;
      syncExportColumnValues(col, getVersionBySlot(slot));
    });

    el.chkAutoOpen.checked = Boolean(state.exportSettings.autoOpenOutputFolder);

    const targetList = getExportTargetList();
    const totalFiles = targetList.length * (isDual ? 2 : 1);
    el.btnStartExportConfirm.textContent = isDual
      ? `开始双版本导出 (${totalFiles} 个文件)`
      : `开始导出 (${totalFiles} 张)`;
    el.btnStartExportConfirm.disabled = targetList.length === 0 || state.isExporting;
    el.exportDialogFooterSummary.textContent = isDual
      ? `将对 ${targetList.length} 张照片同时输出版本 A 与版本 B，共生成 ${totalFiles} 个文件`
      : `将对 ${targetList.length} 张照片按上述配置导出`;
  }

  function executeBatchExportFromDialog() {
    if (state.isExporting) return;
    const exportList = getExportTargetList();
    if (exportList.length === 0) {
      showAlert("没有可导出的照片。");
      return;
    }

    const missingWmPhoto = exportList.find((p) => !getEffectiveWatermarkForPhoto(p));
    if (missingWmPhoto) {
      showAlert("请先在水印库中导入或选择 PNG 水印图片。");
      return;
    }

    const buildVersionPayload = (ver, label) => ({
      label,
      destinationMode: ver.destinationMode || "newSubfolder",
      newSubfolderName: ver.newSubfolderName || "水印导出",
      outputFolderPath: ver.outputFolderPath || state.defaultOutputFolder || "",
      filenameSuffix: ver.filenameSuffix || "",
      overwriteExisting: Boolean(ver.overwriteExisting),
      maxMegapixels: getVersionMaxMP(ver),
      qualityMode: ver.qualityMode || "autoMatch",
      targetSizeMB: parseFloat(ver.targetSizeMB) || 5,
      qualityTier: ver.qualityTier || "highJPEG"
    });

    const isDual = Boolean(state.exportSettings.dualVersionEnabled);
    if (isDual) {
      const a = state.exportSettings.versionA;
      const b = state.exportSettings.versionB;
      const sameDest = (a.destinationMode === b.destinationMode) &&
        ((a.destinationMode === "sameAsOriginal") ||
         (a.destinationMode === "newSubfolder" && (a.newSubfolderName || "水印导出") === (b.newSubfolderName || "水印导出")) ||
         (a.destinationMode === "customFolder" && (a.outputFolderPath || state.defaultOutputFolder) === (b.outputFolderPath || state.defaultOutputFolder)));
      const extA = (a.qualityMode === "tier" && a.qualityTier === "losslessPNG") ? "png" : "jpg";
      const extB = (b.qualityMode === "tier" && b.qualityTier === "losslessPNG") ? "png" : "jpg";
      if (sameDest && (a.filenameSuffix || "") === (b.filenameSuffix || "") && extA === extB && b.overwriteExisting) {
        showAlert("版本 A 与版本 B 的输出文件夹、文件名后缀与格式完全相同，且版本 B 开启了「同名直接覆盖」，这会导致版本 B 覆盖版本 A。\n\n请为两个版本设置不同的后缀或不同的输出目录。");
        return;
      }
    }

    const versions = isDual
      ? [
          buildVersionPayload(state.exportSettings.versionA, "版本 A"),
          buildVersionPayload(state.exportSettings.versionB, "版本 B")
        ]
      : [buildVersionPayload(state.exportSettings.versionA, "")];

    closeExportDialog();

    postNative({
      action: "startBatchExport",
      autoOpenOutputFolder: Boolean(state.exportSettings.autoOpenOutputFolder),
      versions,
      items: exportList.map((p) => ({
        id: p.id,
        path: p.path,
        fileName: p.fileName,
        override: p.override ? {
          hasPosition: Boolean(p.override.hasPosition),
          centerXNorm: p.override.centerXNorm,
          centerYNorm: p.override.centerYNorm,
          scale: p.override.scale,
          opacity: p.override.opacity,
          watermarkId: p.override.watermarkId || null
        } : null
      })),
      globalSettings: state.globalSettings
    });
  }

  // ==================== RENDERING ====================
  function renderAll() {
    applySidebarLayoutStyles();
    renderSidebar();
    renderSyncControls();
    renderTopBar();
    renderCanvasPhotoAndWatermark();
    renderSinglePhotoSizeBar();
    renderWatermarkLibraryCard();
    renderInspectorSettings();
    renderExportFooter();
    renderWindowEdgeGlow();
  }

  function badgeHTMLForPhoto(photo) {
    if (!hasAnyOverride(photo)) return "";
    const indWm = hasIndependentWatermark(photo);
    const pos = hasCustomPosition(photo);
    const sz = hasIndependentScale(photo);
    const parts = [];
    if (indWm) parts.push("水印");
    if (pos) parts.push("位置");
    if (sz) parts.push("大小");
    if (parts.length === 0) return '<span class="badge-custom">已微调</span>';
    if (parts.length === 1 && sz) return '<span class="badge-custom size-only">独立大小</span>';
    if (parts.length === 1 && indWm) return '<span class="badge-custom">独立水印</span>';
    if (parts.length === 1 && pos) return '<span class="badge-custom">已调位置</span>';
    return `<span class="badge-custom">${parts.join("+")}</span>`;
  }

  function renderSidebar() {
    const visible = getVisiblePhotos();
    const count = visible.length;
    const totalImported = state.photos.length;
    const excludedCount = getExcludedDash2Count();
    const selectedList = getSelectedPhotosList();
    const isMulti = selectedList.length > 1;

    el.chkExcludeDash2.checked = Boolean(state.exportSettings.excludeDash2);
    el.excludedDash2Badge.textContent = `已剔除 ${excludedCount}`;
    el.excludedDash2Badge.classList.toggle("hidden", excludedCount === 0);

    el.selectionSummaryBar.classList.toggle("hidden", !isMulti);
    if (isMulti) {
      el.selectionSummaryText.textContent = `已多选 ${selectedList.length} 张`;
    }

    el.photoCountBadge.textContent = String(count);
    el.photoCountBadge.classList.toggle("hidden", count === 0);
    el.btnClearPhotos.classList.toggle("hidden", totalImported === 0);
    el.photoListEmpty.classList.toggle("hidden", count > 0);
    el.photoList.classList.toggle("hidden", count === 0);

    const customCount = visible.filter((p) => hasAnyOverride(p)).length;
    el.customSummaryBar.classList.toggle("hidden", customCount === 0);
    el.customSummaryText.textContent = `已微调 ${customCount} 张`;

    el.photoList.innerHTML = "";
    const frag = document.createDocumentFragment();
    visible.forEach((photo, idx) => {
      const isActive = photo.id === state.selectedPhotoId;
      const isChecked = state.selectedPhotoIds.has(photo.id);
      const isMod = hasAnyOverride(photo);

      const row = document.createElement("div");
      row.className = "photo-row"
        + (isMod ? " is-modified" : " is-unmodified")
        + (isActive ? " active-preview" : "")
        + (!isActive && isChecked ? " multi-selected" : "");
      row.dataset.id = photo.id;

      row.innerHTML = `
        <div class="photo-thumb-wrap">
          <img src="${photoThumbURL(photo.id)}" loading="lazy" alt="" draggable="false" />
          <span class="photo-index-tag">${idx + 1}</span>
          ${isMulti && isChecked ? '<span class="photo-check-tag">✓</span>' : ""}
        </div>
        <div class="photo-row-info">
          <div class="photo-row-name" title="${escapeHtml(photo.fileName)}">${escapeHtml(photo.fileName)}</div>
          <div class="photo-row-meta">
            <span>${photo.width}×${photo.height}</span>
            ${badgeHTMLForPhoto(photo)}
          </div>
        </div>
        <button class="photo-remove-btn" title="从图片库移除">×</button>
      `;

      row.addEventListener("click", (e) => {
        if (e.target.closest(".photo-remove-btn")) return;
        handlePhotoItemClick(photo.id, e);
      });

      row.querySelector(".photo-remove-btn").addEventListener("click", (e) => {
        e.stopPropagation();
        removePhoto(photo.id);
      });

      frag.appendChild(row);
    });
    el.photoList.appendChild(frag);
  }

  function renderSidebarBadges() {
    const visible = getVisiblePhotos();
    const customCount = visible.filter((p) => hasAnyOverride(p)).length;
    el.customSummaryBar.classList.toggle("hidden", customCount === 0);
    el.customSummaryText.textContent = `已微调 ${customCount} 张`;

    const selected = getSelectedPhoto();
    if (!selected) return;
    const row = el.photoList.querySelector(`.photo-row[data-id="${selected.id}"]`);
    if (!row) return;
    const isMod = hasAnyOverride(selected);
    row.classList.toggle("is-modified", isMod);
    row.classList.toggle("is-unmodified", !isMod);
    const meta = row.querySelector(".photo-row-meta");
    if (meta) {
      meta.innerHTML = `<span>${selected.width}×${selected.height}</span>${badgeHTMLForPhoto(selected)}`;
    }
  }

  function renderTopBar() {
    const photo = getSelectedPhoto();
    const idx = getSelectedPhotoIndex();
    const hasPhoto = Boolean(photo);

    el.navGroup.classList.toggle("hidden", !hasPhoto);
    el.photoMetaBox.classList.toggle("hidden", !hasPhoto);
    el.photoStatusActions.classList.toggle("hidden", !hasPhoto);
    el.canvasHeaderPlaceholder.classList.toggle("hidden", hasPhoto);

    if (!photo) return;

    const visible = getVisiblePhotos();
    el.btnPrevPhoto.disabled = idx <= 0;
    el.btnNextPhoto.disabled = idx >= visible.length - 1;
    el.photoCounter.textContent = `${idx + 1} / ${visible.length}`;
    el.photoTitleText.textContent = photo.fileName;

    // Show resolution preview for Version A (and mention Dual Version if enabled)
    const maxMPA = getVersionMaxMP(state.exportSettings.versionA);
    const targetA = computeTargetExportSizeForMP(photo.width, photo.height, maxMPA);
    const scaledA = targetA.width !== photo.width || targetA.height !== photo.height;
    if (state.exportSettings.dualVersionEnabled) {
      const maxMPB = getVersionMaxMP(state.exportSettings.versionB);
      const targetB = computeTargetExportSizeForMP(photo.width, photo.height, maxMPB);
      el.photoResolutionText.innerHTML =
        `原图 ${photo.width}×${photo.height} (${formatMP(photo.width, photo.height)}) · ` +
        `<span class="scaled-highlight">双版：A ${formatMP(targetA.width, targetA.height)} / B ${formatMP(targetB.width, targetB.height)}</span>`;
    } else if (scaledA) {
      el.photoResolutionText.innerHTML =
        `原图 ${photo.width}×${photo.height} (${formatMP(photo.width, photo.height)}) → ` +
        `<span class="scaled-highlight">导出 ${targetA.width}×${targetA.height} (${formatMP(targetA.width, targetA.height)})</span>`;
    } else {
      el.photoResolutionText.textContent =
        `原图 ${photo.width}×${photo.height} (${formatMP(photo.width, photo.height)}) · 保持原尺寸`;
    }

    const isCustom = hasAnyOverride(photo);
    const parts = [];
    if (hasIndependentWatermark(photo)) parts.push("独立水印");
    if (hasCustomPosition(photo)) parts.push("独立位置");
    if (hasIndependentScale(photo)) parts.push("独立大小");
    el.statusPill.textContent = isCustom ? (parts.length > 0 ? parts.join(" + ") : "已微调") : "跟随全局";
    el.statusPill.className = "status-pill " + (isCustom ? "custom" : "global");

    el.btnSavePresetTop.classList.toggle("hidden", !isCustom || !getEffectiveWatermarkForPhoto(photo));
    el.btnResetCurrentTop.classList.toggle("hidden", !isCustom);
  }

  function computeViewportDisplaySize(photo) {
    const rect = el.canvasStage.getBoundingClientRect();
    const availW = Math.max(100, rect.width - 48);
    const availH = Math.max(100, rect.height - 48);
    const ratio = Math.min(availW / photo.width, availH / photo.height);
    return {
      width: Math.max(1, Math.floor(photo.width * ratio)),
      height: Math.max(1, Math.floor(photo.height * ratio))
    };
  }

  function renderCanvasPhotoAndWatermark() {
    const photo = getSelectedPhoto();
    if (!photo) {
      el.canvasEmpty.classList.remove("hidden");
      el.photoViewport.classList.add("hidden");
      return;
    }

    el.canvasEmpty.classList.add("hidden");
    el.photoViewport.classList.remove("hidden");

    displaySize = computeViewportDisplaySize(photo);
    el.photoViewport.style.width = `${displaySize.width}px`;
    el.photoViewport.style.height = `${displaySize.height}px`;

    const expectedSrc = photoPreviewURL(photo.id);
    if (el.previewImage.getAttribute("src") !== expectedSrc) {
      el.previewImage.src = expectedSrc;
    }

    renderCanvasWatermarkOnly();
  }

  function renderCanvasWatermarkOnly() {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    if (!photo || !wm) {
      el.watermarkBox.classList.add("hidden");
      el.noWatermarkPrompt.classList.toggle("hidden", !photo || Boolean(wm));
      return;
    }

    el.noWatermarkPrompt.classList.add("hidden");
    const placement = resolvePlacement(displaySize.width, displaySize.height, photo);
    if (!placement) return;

    const wmSrc = watermarkAssetURL(wm.id);
    if (el.watermarkImg.getAttribute("src") !== wmSrc) {
      el.watermarkImg.src = wmSrc;
    }

    el.watermarkBox.classList.remove("hidden");
    el.watermarkBox.classList.toggle("custom", hasAnyOverride(photo));
    el.watermarkBox.style.left = `${placement.left}px`;
    el.watermarkBox.style.top = `${placement.top}px`;
    el.watermarkBox.style.width = `${placement.width}px`;
    el.watermarkBox.style.height = `${placement.height}px`;
    el.watermarkImg.style.opacity = String(placement.effectiveOpacity);
  }

  function renderSinglePhotoSizeBar() {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    const show = Boolean(photo && wm);
    el.singlePhotoSizeBar.classList.toggle("hidden", !show);
    if (!show) return;

    const indScale = hasIndependentScale(photo);
    const effScale = indScale ? photo.override.scale : state.globalSettings.scale;
    const pct = Math.round(effScale * 100);

    el.sliderCanvasSingleScale.value = String(clamp(pct, 3, 85));
    el.valCanvasSingleScale.textContent = `${pct}%`;

    if (indScale) {
      el.singleSizeStatusBadge.textContent = "独立大小 · 不受整体控制";
      el.singleSizeStatusBadge.className = "size-mode-pill independent";
      el.btnResetSingleSize.classList.remove("hidden");
    } else {
      el.singleSizeStatusBadge.textContent = "跟随整体";
      el.singleSizeStatusBadge.className = "size-mode-pill global";
      el.btnResetSingleSize.classList.add("hidden");
    }
  }

  function renderWatermarkLibraryCard() {
    const list = state.library.watermarks || [];
    const globalWm = getActiveWatermark();
    const photo = getSelectedPhoto();
    const indWm = hasIndependentWatermark(photo) ? getWatermarkById(photo.override.watermarkId) : null;
    const displayedWm = indWm || globalWm;

    el.wmCountBadge.textContent = String(list.length);
    el.wmCountBadge.classList.toggle("hidden", list.length === 0);
    el.wmLibraryEmpty.classList.toggle("hidden", list.length > 0);
    el.wmLibraryGrid.classList.toggle("hidden", list.length === 0);
    el.wmPresetsSection.classList.toggle("hidden", !displayedWm);

    // Show Global vs Current Photo watermark target switcher when photos & watermarks exist
    const showScopeBar = Boolean(photo && list.length > 0);
    el.wmApplyScopeBar.classList.toggle("hidden", !showScopeBar);
    el.btnWmScopeGlobal.classList.toggle("active", state.wmLibraryScope === "global");
    el.btnWmScopeCurrent.classList.toggle("active", state.wmLibraryScope === "current");

    // Independent watermark banner for current photo
    el.wmIndependentBanner.classList.toggle("hidden", !indWm);
    if (indWm) {
      el.wmIndependentText.textContent = `当前单张独立水印：「${indWm.name}」`;
    }

    el.wmLibraryGrid.innerHTML = "";
    const frag = document.createDocumentFragment();
    list.forEach((wm) => {
      const isGlobalActive = Boolean(globalWm && wm.id === globalWm.id);
      const isPhotoIndep = Boolean(indWm && wm.id === indWm.id);
      const presetCount = (wm.presets || []).length;

      const tile = document.createElement("div");
      tile.className = "wm-tile"
        + (isPhotoIndep ? " photo-independent" : (isGlobalActive ? " active" : ""));

      let cornerBadge = "";
      if (isPhotoIndep) cornerBadge = '<span class="wm-tile-badge independent">当前独立</span>';
      else if (isGlobalActive) cornerBadge = '<span class="wm-tile-badge">全局</span>';

      tile.innerHTML = `
        <div class="wm-tile-thumb">
          <img src="${watermarkAssetURL(wm.id)}" alt="" draggable="false" />
          ${cornerBadge}
          ${photo && !isPhotoIndep ? '<button class="wm-tile-single-btn" type="button" title="仅对当前这张照片使用此水印">仅当前</button>' : ""}
        </div>
        <div class="wm-tile-body">
          <div class="wm-tile-name" title="${escapeHtml(wm.name)}">${escapeHtml(wm.name)}</div>
          <div class="wm-tile-meta">
            <span>${wm.width}×${wm.height}</span>
            ${presetCount > 0 ? `<span class="wm-tile-preset-count">${presetCount}预设</span>` : ""}
          </div>
        </div>
        <div class="wm-tile-actions">
          <button class="mini-action-btn btn-rename-wm" title="重命名水印">✎</button>
          <button class="mini-action-btn danger btn-del-wm" title="从水印库删除">×</button>
        </div>
      `;

      tile.addEventListener("click", (e) => {
        if (e.target.closest(".wm-tile-actions") || e.target.closest(".wm-tile-single-btn")) return;
        selectWatermarkFromLibrary(wm.id);
      });

      const singleWmBtn = tile.querySelector(".wm-tile-single-btn");
      if (singleWmBtn) {
        singleWmBtn.addEventListener("click", (e) => {
          e.stopPropagation();
          assignWatermarkToCurrentPhotoOnly(wm.id);
        });
      }

      tile.querySelector(".btn-rename-wm").addEventListener("click", (e) => {
        e.stopPropagation();
        openRenameModal({ kind: "watermark", watermarkId: wm.id }, "重命名水印", wm.name);
      });

      tile.querySelector(".btn-del-wm").addEventListener("click", (e) => {
        e.stopPropagation();
        postNative({ action: "deleteWatermark", id: wm.id });
      });

      frag.appendChild(tile);
    });
    el.wmLibraryGrid.appendChild(frag);

    if (!displayedWm) return;
    el.activeWmNameHint.textContent = indWm ? `(单张: ${displayedWm.name})` : `(${displayedWm.name})`;
    const presets = displayedWm.presets || [];
    el.wmPresetsEmpty.classList.toggle("hidden", presets.length > 0);
    el.wmPresetsList.classList.toggle("hidden", presets.length === 0);

    el.wmPresetsList.innerHTML = "";
    const hasSelectedPhoto = Boolean(photo);
    const pFrag = document.createDocumentFragment();
    presets.forEach((preset) => {
      const isActivePreset = state.activePresetId === preset.id && !indWm;
      const row = document.createElement("div");
      row.className = "preset-row" + (isActivePreset ? " active" : "");
      row.dataset.presetId = preset.id;

      row.innerHTML = `
        <div class="preset-row-info">
          <div class="preset-row-name" title="${escapeHtml(preset.name)}">${escapeHtml(preset.name)}</div>
          <div class="preset-row-spec">${escapeHtml(describePresetShort(preset))}</div>
        </div>
        <div class="preset-row-actions">
          ${hasSelectedPhoto ? '<button class="preset-chip-btn btn-apply-single" title="仅将此位置预设应用到当前照片">仅当前</button>' : ""}
          <button class="preset-icon-btn btn-rename-preset" title="重命名预设">✎</button>
          <button class="preset-icon-btn danger btn-del-preset" title="删除预设">×</button>
        </div>
      `;

      row.addEventListener("click", (e) => {
        if (e.target.closest(".preset-row-actions")) return;
        if ((state.scope === "current" || indWm) && getSelectedPhoto()) {
          applyPresetToCurrentPhoto(preset);
        } else {
          applyPresetToGlobal(preset);
        }
      });

      const singleBtn = row.querySelector(".btn-apply-single");
      if (singleBtn) {
        singleBtn.addEventListener("click", (e) => {
          e.stopPropagation();
          applyPresetToCurrentPhoto(preset);
        });
      }

      row.querySelector(".btn-rename-preset").addEventListener("click", (e) => {
        e.stopPropagation();
        openRenameModal(
          { kind: "preset", watermarkId: displayedWm.id, presetId: preset.id },
          "重命名位置预设",
          preset.name
        );
      });

      row.querySelector(".btn-del-preset").addEventListener("click", (e) => {
        e.stopPropagation();
        if (state.activePresetId === preset.id) state.activePresetId = null;
        postNative({
          action: "deletePositionPreset",
          watermarkId: displayedWm.id,
          presetId: preset.id
        });
      });

      pFrag.appendChild(row);
    });
    el.wmPresetsList.appendChild(pFrag);
  }

  function updateActivePresetHighlight() {
    el.wmPresetsList.querySelectorAll(".preset-row").forEach((row) => {
      row.classList.toggle("active", row.dataset.presetId === state.activePresetId);
    });
  }

  function renderGlobalIndependentNote() {
    const visible = getVisiblePhotos();
    const indSizeCount = visible.filter((p) => hasIndependentScale(p)).length;
    const indWmCount = visible.filter((p) => hasIndependentWatermark(p)).length;
    const msgs = [];
    if (indSizeCount > 0) msgs.push(`${indSizeCount} 张独立大小`);
    if (indWmCount > 0) msgs.push(`${indWmCount} 张独立水印`);
    el.globalIndependentSizeNote.classList.toggle("hidden", msgs.length === 0);
    if (msgs.length > 0) {
      el.globalIndependentSizeNote.textContent = `已有 ${msgs.join(" / ")}，不受整体控制覆盖`;
    }
  }

  function renderInspectorSettings() {
    el.tabGlobal.classList.toggle("active", state.scope === "global");
    el.tabCurrent.classList.toggle("active", state.scope === "current");
    el.panelGlobal.classList.toggle("hidden", state.scope !== "global");
    el.panelCurrent.classList.toggle("hidden", state.scope !== "current");

    const hasCustomGlobal = Boolean(state.globalSettings.customCenter);
    el.globalAnchorLabel.textContent = hasCustomGlobal
      ? "自定义坐标"
      : getAnchorLabel(state.globalSettings.anchor);

    el.globalNineGrid.querySelectorAll(".grid-anchor-btn").forEach((btn) => {
      btn.classList.toggle("selected", !hasCustomGlobal && btn.dataset.anchor === state.globalSettings.anchor);
    });

    el.globalCustomCenterNote.classList.toggle("hidden", !hasCustomGlobal);
    if (hasCustomGlobal) {
      const cx = Math.round(state.globalSettings.customCenter.x * 100);
      const cy = Math.round(state.globalSettings.customCenter.y * 100);
      el.globalCustomCenterText.textContent = `全局自定义坐标 (X ${cx}%, Y ${cy}%)`;
    }

    const marginPct = Math.round(state.globalSettings.marginRatio * 1000) / 10;
    const scalePct = Math.round(state.globalSettings.scale * 100);
    const opacityPct = Math.round(state.globalSettings.opacity * 100);

    el.sliderGlobalMargin.value = String(marginPct);
    el.valGlobalMargin.textContent = `${marginPct}%`;
    el.sliderGlobalScale.value = String(scalePct);
    el.valGlobalScale.textContent = `${scalePct}%`;
    el.sliderGlobalOpacity.value = String(opacityPct);
    el.valGlobalOpacity.textContent = `${opacityPct}%`;

    renderGlobalIndependentNote();
    renderCurrentPhotoInspector();
  }

  function renderCurrentPhotoInspector() {
    const photo = getSelectedPhoto();
    const wm = getEffectiveWatermarkForPhoto(photo);
    const ready = Boolean(photo && wm);
    el.currentNoPhotoHint.classList.toggle("hidden", ready);
    el.currentControlsWrap.classList.toggle("hidden", !ready);
    if (!ready) return;

    const placement = resolvePlacement(photo.width, photo.height, photo);
    if (!placement) return;

    el.currentPhotoNameLabel.textContent = photo.fileName;
    el.currentPhotoBadge.textContent = hasAnyOverride(photo) ? "已独立微调" : "跟随全局";
    el.currentPhotoBadge.className = "mini-badge" + (hasAnyOverride(photo) ? " custom" : "");

    const xPct = Math.round(placement.centerXNorm * 1000) / 10;
    const yPct = Math.round(placement.centerYNorm * 1000) / 10;
    const scPct = Math.round(placement.effectiveScale * 100);
    const opPct = Math.round(placement.effectiveOpacity * 100);

    el.sliderCurrentX.value = String(clamp(xPct, 0, 100));
    el.valCurrentX.textContent = `${Math.round(xPct)}%`;
    el.sliderCurrentY.value = String(clamp(yPct, 0, 100));
    el.valCurrentY.textContent = `${Math.round(yPct)}%`;

    const indScale = hasIndependentScale(photo);
    el.labelCurrentScale.textContent = indScale ? "单张水印大小 (独立)" : "单张水印大小 (跟随整体)";
    el.sliderCurrentScale.value = String(clamp(scPct, 3, 85));
    el.valCurrentScale.textContent = `${scPct}%`;
    el.btnResetSingleSizePanel.classList.toggle("hidden", !indScale);

    const indOp = Boolean(photo.override && photo.override.opacity != null);
    el.labelCurrentOpacity.textContent = indOp ? "单张透明度 (独立)" : "单张透明度 (全局)";
    el.sliderCurrentOpacity.value = String(clamp(opPct, 5, 100));
    el.valCurrentOpacity.textContent = `${opPct}%`;

    el.btnResetCurrentPanel.disabled = !hasAnyOverride(photo);
  }

  function renderExportFooter() {
    const visible = getVisiblePhotos();
    const count = visible.length;
    const selectedList = getSelectedPhotosList();
    const hasWm = Boolean(getActiveWatermark()) || visible.some((p) => hasIndependentWatermark(p));
    const canExport = count > 0 && hasWm && !state.isExporting;

    el.btnOpenExportAll.disabled = !canExport;
    el.btnOpenExportAll.textContent = count > 0
      ? `导出设置与导出 (${count} 张)…`
      : "导出设置与导出…";

    const showSelectedBtn = count > 0 && selectedList.length > 0;
    el.btnOpenExportSelected.classList.toggle("hidden", !showSelectedBtn);
    el.btnOpenExportSelected.disabled = !canExport;
    if (showSelectedBtn) {
      el.btnOpenExportSelected.textContent = selectedList.length > 1
        ? `仅导出已多选 (${selectedList.length} 张)…`
        : "仅导出当前选中 (1 张)…";
    }

    el.exportSummaryLine.textContent = buildCompactExportSummary();
    el.exportSummaryLine.classList.toggle("hidden", !canExport);

    if (count === 0 && !hasWm) {
      el.exportMissingHint.textContent = "请先导入照片并选择 PNG 水印图片";
      el.exportMissingHint.classList.remove("hidden");
    } else if (count === 0) {
      const excludedCount = getExcludedDash2Count();
      el.exportMissingHint.textContent = excludedCount > 0
        ? `当前 ${excludedCount} 张照片末尾均含 "-2" 已被剔除`
        : "请先导入需要添加水印的照片";
      el.exportMissingHint.classList.remove("hidden");
    } else if (!hasWm) {
      el.exportMissingHint.textContent = "请先在水印库中导入或选择 PNG 水印";
      el.exportMissingHint.classList.remove("hidden");
    } else {
      el.exportMissingHint.classList.add("hidden");
    }
  }

  // ==================== PHOTO SELECTION & CMD MULTI-SELECT ====================
  function updateSidebarSelectionInPlace() {
    const selectedList = getSelectedPhotosList();
    const isMulti = selectedList.length > 1;

    el.selectionSummaryBar.classList.toggle("hidden", !isMulti);
    if (isMulti) {
      el.selectionSummaryText.textContent = `已多选 ${selectedList.length} 张`;
    }

    el.photoList.querySelectorAll(".photo-row").forEach((row) => {
      const pid = row.dataset.id;
      const isActive = pid === state.selectedPhotoId;
      const isChecked = state.selectedPhotoIds.has(pid);

      row.classList.toggle("active-preview", isActive);
      row.classList.toggle("multi-selected", !isActive && isChecked);

      const thumbWrap = row.querySelector(".photo-thumb-wrap");
      if (!thumbWrap) return;
      let checkTag = thumbWrap.querySelector(".photo-check-tag");
      if (isMulti && isChecked) {
        if (!checkTag) {
          checkTag = document.createElement("span");
          checkTag.className = "photo-check-tag";
          checkTag.textContent = "✓";
          thumbWrap.appendChild(checkTag);
        }
      } else if (checkTag) {
        checkTag.remove();
      }
    });
  }

  function handlePhotoItemClick(photoId, event) {
    const visible = getVisiblePhotos();
    const isMeta = Boolean(event && (event.metaKey || event.ctrlKey));
    const isShift = Boolean(event && event.shiftKey);

    if (isShift && state.selectionAnchorId) {
      const aIdx = visible.findIndex((p) => p.id === state.selectionAnchorId);
      const bIdx = visible.findIndex((p) => p.id === photoId);
      if (aIdx >= 0 && bIdx >= 0) {
        const lo = Math.min(aIdx, bIdx);
        const hi = Math.max(aIdx, bIdx);
        if (!isMeta) state.selectedPhotoIds.clear();
        for (let i = lo; i <= hi; i++) {
          state.selectedPhotoIds.add(visible[i].id);
        }
        state.selectedPhotoId = photoId;
      }
    } else if (isMeta) {
      if (state.selectedPhotoIds.has(photoId)) {
        if (state.selectedPhotoIds.size > 1) {
          state.selectedPhotoIds.delete(photoId);
          if (state.selectedPhotoId === photoId) {
            const remaining = visible.find((p) => state.selectedPhotoIds.has(p.id));
            if (remaining) state.selectedPhotoId = remaining.id;
          }
        }
      } else {
        state.selectedPhotoIds.add(photoId);
        state.selectedPhotoId = photoId;
      }
      state.selectionAnchorId = photoId;
    } else {
      state.selectedPhotoIds.clear();
      state.selectedPhotoIds.add(photoId);
      state.selectedPhotoId = photoId;
      state.selectionAnchorId = photoId;
    }

    updateSidebarSelectionInPlace();
    renderSyncControls();
    renderTopBar();
    renderCanvasPhotoAndWatermark();
    renderSinglePhotoSizeBar();
    renderWatermarkLibraryCard();
    renderCurrentPhotoInspector();
    renderExportFooter();
    renderWindowEdgeGlow();
  }

  function selectSinglePhotoById(photoId) {
    state.selectedPhotoIds.clear();
    state.selectedPhotoIds.add(photoId);
    state.selectedPhotoId = photoId;
    state.selectionAnchorId = photoId;

    updateSidebarSelectionInPlace();
    const activeRow = el.photoList.querySelector(`.photo-row[data-id="${photoId}"]`);
    if (activeRow) activeRow.scrollIntoView({ block: "nearest", behavior: "smooth" });

    renderSyncControls();
    renderTopBar();
    renderCanvasPhotoAndWatermark();
    renderSinglePhotoSizeBar();
    renderWatermarkLibraryCard();
    renderCurrentPhotoInspector();
    renderExportFooter();
    renderWindowEdgeGlow();
  }

  function selectPrevPhoto() {
    const visible = getVisiblePhotos();
    const idx = getSelectedPhotoIndex();
    if (idx > 0) selectSinglePhotoById(visible[idx - 1].id);
  }

  function selectNextPhoto() {
    const visible = getVisiblePhotos();
    const idx = getSelectedPhotoIndex();
    if (idx >= 0 && idx + 1 < visible.length) selectSinglePhotoById(visible[idx + 1].id);
  }

  function clearMultiSelectKeepActive() {
    const active = getSelectedPhoto();
    state.selectedPhotoIds.clear();
    if (active) {
      state.selectedPhotoIds.add(active.id);
      state.selectionAnchorId = active.id;
    }
    updateSidebarSelectionInPlace();
    renderSyncControls();
    renderExportFooter();
  }

  function removePhoto(photoId) {
    const visibleBefore = getVisiblePhotos();
    const visibleIdx = visibleBefore.findIndex((p) => p.id === photoId);
    const idx = state.photos.findIndex((p) => p.id === photoId);
    if (idx < 0) return;
    const [removed] = state.photos.splice(idx, 1);
    state.selectedPhotoIds.delete(photoId);
    postNative({ action: "removePhoto", id: removed.id, path: removed.path });

    if (state.selectedPhotoId === photoId) {
      const visibleAfter = getVisiblePhotos();
      if (visibleAfter.length === 0) {
        state.selectedPhotoId = null;
        state.selectedPhotoIds.clear();
      } else {
        const nextIdx = Math.min(Math.max(0, visibleIdx), visibleAfter.length - 1);
        state.selectedPhotoId = visibleAfter[nextIdx].id;
        if (state.selectedPhotoIds.size === 0) {
          state.selectedPhotoIds.add(state.selectedPhotoId);
        }
      }
    }
    ensureValidSelection();
    renderAll();
  }

  function clearAllPhotos() {
    if (state.photos.length === 0) return;
    state.photos = [];
    state.selectedPhotoId = null;
    state.selectedPhotoIds.clear();
    state.selectionAnchorId = null;
    state.lastManualEdit = null;
    postNative({ action: "clearPhotos" });
    renderAll();
  }

  // ==================== INTERACTIVE DRAG & RESIZE ON CANVAS ====================
  function setupCanvasPointerInteractions() {
    let dragMode = null;
    let startClientX = 0;
    let startClientY = 0;
    let startCenterXNorm = 0;
    let startCenterYNorm = 0;
    let startScale = 0.24;
    let startHalfW = 50;

    function updateHud(text, rectLeft, rectTop, rectW) {
      el.dragHud.textContent = text;
      el.dragHud.classList.remove("hidden");
      const cx = clamp(rectLeft + rectW / 2, 54, Math.max(54, displaySize.width - 54));
      const y = Math.max(10, rectTop - 28);
      el.dragHud.style.left = `${cx}px`;
      el.dragHud.style.top = `${y}px`;
    }

    function applyMagneticSnap(proposedX, proposedY, effScale, wm) {
      let cx = proposedX;
      let cy = proposedY;
      let snapXPos = null;
      let snapYPos = null;
      if (!wm) return { cx, cy, snapXPos, snapYPos };

      const thresholdPx = 7;
      const leftAnchor = anchorCenterNorm(
        displaySize.width, displaySize.height,
        wm.width, wm.height,
        "topLeft", state.globalSettings.marginRatio, effScale
      );
      const rightAnchor = anchorCenterNorm(
        displaySize.width, displaySize.height,
        wm.width, wm.height,
        "bottomRight", state.globalSettings.marginRatio, effScale
      );
      const shortEdge = Math.min(displaySize.width, displaySize.height);
      const marginPx = shortEdge * state.globalSettings.marginRatio;

      const xCands = [
        { norm: 0.5, guide: displaySize.width / 2 },
        { norm: leftAnchor.x, guide: marginPx },
        { norm: rightAnchor.x, guide: displaySize.width - marginPx }
      ];
      for (const c of xCands) {
        if (Math.abs((cx - c.norm) * displaySize.width) <= thresholdPx) {
          cx = c.norm;
          snapXPos = c.guide;
          break;
        }
      }

      const yCands = [
        { norm: 0.5, guide: displaySize.height / 2 },
        { norm: leftAnchor.y, guide: marginPx },
        { norm: rightAnchor.y, guide: displaySize.height - marginPx }
      ];
      for (const c of yCands) {
        if (Math.abs((cy - c.norm) * displaySize.height) <= thresholdPx) {
          cy = c.norm;
          snapYPos = c.guide;
          break;
        }
      }

      return { cx, cy, snapXPos, snapYPos };
    }

    el.watermarkBox.addEventListener("pointerdown", (e) => {
      const photo = getSelectedPhoto();
      const wm = getEffectiveWatermarkForPhoto(photo);
      if (!photo || !wm) return;
      e.preventDefault();

      const placement = resolvePlacement(displaySize.width, displaySize.height, photo);
      if (!placement) return;

      const isHandle = e.target === el.resizeHandle;
      dragMode = isHandle ? "resize" : "move";
      startClientX = e.clientX;
      startClientY = e.clientY;
      startCenterXNorm = placement.centerXNorm;
      startCenterYNorm = placement.centerYNorm;
      startScale = placement.effectiveScale;
      startHalfW = Math.max(8, placement.width / 2);

      el.watermarkBox.classList.add("active");
      if (dragMode === "move") el.watermarkBox.classList.add("dragging");
      el.watermarkBox.setPointerCapture(e.pointerId);
    });

    el.watermarkBox.addEventListener("pointermove", (e) => {
      if (!dragMode) return;
      const photo = getSelectedPhoto();
      const wm = getEffectiveWatermarkForPhoto(photo);
      if (!photo || !wm || displaySize.width <= 0 || displaySize.height <= 0) return;

      const dx = e.clientX - startClientX;
      const dy = e.clientY - startClientY;

      if (dragMode === "move") {
        const rawX = startCenterXNorm + dx / displaySize.width;
        const rawY = startCenterYNorm + dy / displaySize.height;
        const effScale = hasIndependentScale(photo) ? photo.override.scale : state.globalSettings.scale;

        const snapped = applyMagneticSnap(rawX, rawY, effScale, wm);
        updateSelectedPhotoOverride({ centerXNorm: snapped.cx, centerYNorm: snapped.cy });

        if (snapped.snapXPos != null) {
          el.snapLineX.style.left = `${snapped.snapXPos}px`;
          el.snapLineX.classList.remove("hidden");
        } else {
          el.snapLineX.classList.add("hidden");
        }

        if (snapped.snapYPos != null) {
          el.snapLineY.style.top = `${snapped.snapYPos}px`;
          el.snapLineY.classList.remove("hidden");
        } else {
          el.snapLineY.classList.add("hidden");
        }

        const p = resolvePlacement(displaySize.width, displaySize.height, photo);
        if (p) {
          updateHud(`X ${Math.round(p.centerXNorm * 100)}% · Y ${Math.round(p.centerYNorm * 100)}%`, p.left, p.top, p.width);
        }
      } else if (dragMode === "resize") {
        const newHalfW = Math.max(8, startHalfW + dx);
        const nextScale = startScale * (newHalfW / startHalfW);
        updateSelectedPhotoOverride({ scale: nextScale });

        const p = resolvePlacement(displaySize.width, displaySize.height, photo);
        if (p) {
          updateHud(`独立大小 ${Math.round(p.effectiveScale * 100)}%`, p.left, p.top, p.width);
        }
      }
    });

    function endDrag(e) {
      if (!dragMode) return;
      dragMode = null;
      el.watermarkBox.classList.remove("active", "dragging");
      el.snapLineX.classList.add("hidden");
      el.snapLineY.classList.add("hidden");
      el.dragHud.classList.add("hidden");
      try { el.watermarkBox.releasePointerCapture(e.pointerId); } catch (_) {}
    }

    el.watermarkBox.addEventListener("pointerup", endDrag);
    el.watermarkBox.addEventListener("pointercancel", endDrag);
  }

  // ==================== NATIVE EVENT DISPATCHER ====================
  window.__isPointInWatermarkDropZone = (x, y) => {
    const r = el.watermarkDropZone.getBoundingClientRect();
    return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
  };

  window.__onNativeEvent = (event) => {
    if (!event || !event.type) return;

    switch (event.type) {
      case "init": {
        state.homeDir = event.homeDir || "";
        state.defaultOutputFolder = event.defaultOutputFolder || "";
        state.exportPresets = Array.isArray(event.exportPresets) ? event.exportPresets : [];

        if (event.globalSettings) {
          state.globalSettings = {
            ...state.globalSettings,
            ...event.globalSettings,
            customCenter: event.globalSettings.customCenter || null
          };
        }

        const savedExp = event.exportSettings || {};
        if (savedExp.sidebarWidth) state.exportSettings.sidebarWidth = savedExp.sidebarWidth;
        if (savedExp.sidebarColumns) state.exportSettings.sidebarColumns = savedExp.sidebarColumns;
        if (savedExp.sidebarThumbSize) state.exportSettings.sidebarThumbSize = savedExp.sidebarThumbSize;
        if (typeof savedExp.excludeDash2 === "boolean") state.exportSettings.excludeDash2 = savedExp.excludeDash2;
        if (typeof savedExp.autoOpenOutputFolder === "boolean") state.exportSettings.autoOpenOutputFolder = savedExp.autoOpenOutputFolder;

        if (savedExp.versionA && savedExp.versionB) {
          state.exportSettings.dualVersionEnabled = Boolean(savedExp.dualVersionEnabled);
          state.exportSettings.versionA = sanitizeVersionObj({ ...makeDefaultVersionA(state.defaultOutputFolder), ...savedExp.versionA });
          state.exportSettings.versionB = sanitizeVersionObj({ ...makeDefaultVersionB(state.defaultOutputFolder), ...savedExp.versionB });
          state.activeExportPresetId = savedExp.activeExportPresetId || null;
        } else {
          // Initialize from built-in default dual-version preset (-WM L + -WM S)!
          const builtIn = state.exportPresets.find((p) => p.id === "default-dual-wm-l-s") || state.exportPresets[0];
          if (builtIn) {
            state.exportSettings.dualVersionEnabled = Boolean(builtIn.dualVersionEnabled);
            state.exportSettings.versionA = sanitizeVersionObj({ ...makeDefaultVersionA(state.defaultOutputFolder), ...builtIn.versionA });
            state.exportSettings.versionB = sanitizeVersionObj({ ...makeDefaultVersionB(state.defaultOutputFolder), ...builtIn.versionB });
            state.activeExportPresetId = builtIn.id;
          } else {
            state.exportSettings.versionA = makeDefaultVersionA(state.defaultOutputFolder);
            state.exportSettings.versionB = makeDefaultVersionB(state.defaultOutputFolder);
          }
        }

        if (event.library) {
          state.library = event.library;
          const activeWm = getActiveWatermark();
          if (activeWm && activeWm.lastUsedPresetId) {
            const matched = (activeWm.presets || []).find((p) => p.id === activeWm.lastUsedPresetId);
            if (matched) state.activePresetId = matched.id;
          }
        }
        renderAll();
        break;
      }

      case "libraryUpdated": {
        const prevActiveId = state.library.activeWatermarkId;
        state.library = event.library || { activeWatermarkId: null, watermarks: [] };

        // Clean up any per-photo watermarkId or sync memory pointing to a deleted watermark
        state.photos.forEach((p) => {
          if (p.override && p.override.watermarkId && !getWatermarkById(p.override.watermarkId)) {
            p.override.watermarkId = null;
            p.override = cleanOverrideOrNull(p.override);
          }
        });
        if (state.lastManualEdit && state.lastManualEdit.watermarkId && !getWatermarkById(state.lastManualEdit.watermarkId)) {
          state.lastManualEdit.watermarkId = null;
          if (!state.lastManualEdit.hasPosition && state.lastManualEdit.scale == null && state.lastManualEdit.opacity == null) {
            state.lastManualEdit = null;
          }
        }

        if (event.savedPresetId) {
          state.activePresetId = event.savedPresetId;
        } else if (state.library.activeWatermarkId !== prevActiveId) {
          const activeWm = getActiveWatermark();
          const lastPreset = activeWm && activeWm.lastUsedPresetId
            ? (activeWm.presets || []).find((p) => p.id === activeWm.lastUsedPresetId)
            : null;
          if (lastPreset) {
            applyPresetToGlobal(lastPreset, true);
          } else {
            state.activePresetId = null;
          }
        }
        renderAll();
        if (event.toast) showToast(event.toast);
        break;
      }

      case "exportPresetsUpdated": {
        state.exportPresets = Array.isArray(event.exportPresets) ? event.exportPresets : [];
        if (event.savedExportPresetId) {
          state.activeExportPresetId = event.savedExportPresetId;
          const matched = state.exportPresets.find((p) => p.id === event.savedExportPresetId);
          if (matched && event.toast && event.toast.includes("恢复默认")) {
            applyExportPreset(matched, true);
          }
        }
        if (!el.exportSettingsModal.classList.contains("hidden")) {
          renderExportDialogState();
        }
        renderExportFooter();
        if (event.toast) showToast(event.toast);
        break;
      }

      case "photosImported": {
        const added = event.photos || [];
        if (added.length === 0) {
          showToast("未发现可导入的新照片");
          return;
        }
        added.forEach((p) => {
          state.photos.push({ ...p, override: null });
        });
        ensureValidSelection();
        renderAll();

        if (state.exportSettings.excludeDash2) {
          const excludedAdded = added.filter((p) => isDash2Photo(p.fileName)).length;
          const keptAdded = added.length - excludedAdded;
          if (excludedAdded > 0) {
            showToast(`已导入 ${keptAdded} 张照片（已自动剔除 ${excludedAdded} 张末尾含 "-2" 的照片）`, 3200);
          } else {
            showToast(`已导入 ${keptAdded} 张照片`);
          }
        } else {
          showToast(`已导入 ${added.length} 张照片`);
        }
        break;
      }

      case "outputFolderSelected": {
        const slot = event.slot === "B" ? "B" : "A";
        const ver = getVersionBySlot(slot);
        ver.outputFolderPath = event.path || "";
        ver.destinationMode = "customFolder";
        state.activeExportPresetId = null;
        scheduleSavePreferences();
        renderExportFooter();
        if (!el.exportSettingsModal.classList.contains("hidden")) {
          renderExportDialogState();
        }
        break;
      }

      case "dragState": {
        const active = Boolean(event.active);
        if (!active) {
          el.globalDropOverlay.classList.add("hidden");
          el.watermarkDropZone.classList.remove("drag-hover");
        } else {
          const inWm = window.__isPointInWatermarkDropZone(event.x, event.y);
          el.watermarkDropZone.classList.toggle("drag-hover", inWm);
          el.globalDropOverlay.classList.toggle("hidden", inWm);
          el.dropOverlayText.textContent = "松开鼠标导入照片或文件夹（拖到右侧水印库可保存新 PNG 水印）";
        }
        break;
      }

      case "triggerExport":
        openExportDialog();
        break;

      case "exportStarted":
        state.isExporting = true;
        el.exportProgressPct.textContent = "0%";
        el.exportProgressBar.style.width = "0%";
        el.exportCurrentFile.textContent = "正在准备导出…";
        el.exportProgressCount.textContent = `0 / ${event.total || 0}`;
        el.exportLastFileSize.textContent = "";
        el.exportModal.classList.remove("hidden");
        renderExportFooter();
        break;

      case "exportProgress": {
        const total = Math.max(1, event.total || 1);
        const done = event.completed || 0;
        const pct = Math.round((done / total) * 100);
        el.exportProgressPct.textContent = `${pct}%`;
        el.exportProgressBar.style.width = `${pct}%`;
        el.exportCurrentFile.textContent = event.fileName || "";
        el.exportProgressCount.textContent = `${done} / ${total}`;
        if (event.lastBytes && event.lastBytes > 0) {
          el.exportLastFileSize.textContent = `刚导出文件体积：${formatBytes(event.lastBytes)}`;
        }
        break;
      }

      case "exportComplete": {
        state.isExporting = false;
        el.exportModal.classList.add("hidden");
        renderExportFooter();

        const okCount = event.successCount || 0;
        const errs = event.errors || [];
        if (event.cancelled) {
          showToast(`已取消导出（已完成 ${okCount} 个文件）`, 3200);
        } else if (errs.length > 0) {
          showAlert(`导出完成：成功 ${okCount} 个文件，失败 ${errs.length} 个。\n\n${errs.slice(0, 6).join("\n")}`);
        } else {
          const openTip = state.exportSettings.autoOpenOutputFolder ? "，已自动打开目标文件夹" : "";
          const dualTip = (event.versionCount || 1) > 1 ? "（双版本）" : "";
          showToast(`批量导出完成${dualTip}！共生成 ${okCount} 个文件${openTip}`, 3800);
        }
        break;
      }

      case "alert":
        showAlert(event.message || "发生未知错误");
        break;
    }
  };

  // ==================== WIRE UP EVENTS ====================
  function bindEvents() {
    [el.btnImportTop, el.btnImportSidebar, el.btnImportHero].forEach((btn) => {
      btn.addEventListener("click", () => postNative({ action: "pickPhotos" }));
    });
    el.btnClearPhotos.addEventListener("click", clearAllPhotos);
    el.btnResetAllTop.addEventListener("click", resetAllPhotosToGlobal);

    // Sidebar view controls
    el.sliderThumbSize.addEventListener("input", () => {
      state.exportSettings.sidebarThumbSize = parseInt(el.sliderThumbSize.value, 10) || 58;
      applySidebarLayoutStyles();
      scheduleSavePreferences();
    });

    [el.btnCol1, el.btnCol2].forEach((btn) => {
      btn.addEventListener("click", () => {
        const cols = parseInt(btn.dataset.cols, 10) === 2 ? 2 : 1;
        state.exportSettings.sidebarColumns = cols;
        if (cols === 2 && (state.exportSettings.sidebarWidth || 264) < 276) {
          state.exportSettings.sidebarWidth = 288;
        }
        if (cols === 2 && (state.exportSettings.sidebarThumbSize || 58) < 76) {
          state.exportSettings.sidebarThumbSize = 92;
        }
        applySidebarLayoutStyles();
        scheduleSavePreferences();
      });
    });

    // Multi-selection & Sync Last Edit
    el.btnExportSelectedQuick.addEventListener("click", () => openExportDialog("selected"));
    el.btnClearMultiSelect.addEventListener("click", clearMultiSelectKeepActive);
    el.btnSyncSidebar.addEventListener("click", syncMemorizedEditToSelected);
    el.btnSyncTop.addEventListener("click", syncMemorizedEditToSelected);

    // Exclude "-2" filter
    el.chkExcludeDash2.addEventListener("change", () => {
      state.exportSettings.excludeDash2 = el.chkExcludeDash2.checked;
      scheduleSavePreferences();
      ensureValidSelection();
      renderAll();

      const dash2Total = state.photos.filter((p) => isDash2Photo(p.fileName)).length;
      if (state.exportSettings.excludeDash2) {
        showToast(dash2Total > 0 ? `已剔除 ${dash2Total} 张末尾含 "-2" 的照片` : '已开启：自动剔除末尾含 "-2" 的照片');
      } else {
        showToast(dash2Total > 0 ? `已取消剔除，恢复显示 ${dash2Total} 张末尾含 "-2" 的照片` : '已关闭：保留末尾含 "-2" 的照片');
      }
    });

    // Topbar actions
    el.btnPrevPhoto.addEventListener("click", selectPrevPhoto);
    el.btnNextPhoto.addEventListener("click", selectNextPhoto);
    el.btnSavePresetTop.addEventListener("click", () => openSavePresetModal(true));
    el.btnResetCurrentTop.addEventListener("click", resetSelectedPhoto);
    el.btnApplyAllTop.addEventListener("click", applySelectedToAll);

    // Single-Photo Independent Watermark Size bar
    el.sliderCanvasSingleScale.addEventListener("input", () => {
      updateSelectedPhotoOverride({ scale: parseFloat(el.sliderCanvasSingleScale.value) / 100 });
    });
    el.btnResetSingleSize.addEventListener("click", resetSelectedPhotoScaleOnly);
    el.btnResetSingleSizePanel.addEventListener("click", resetSelectedPhotoScaleOnly);

    // Watermark Library scope toggle & independent reset
    el.btnWmScopeGlobal.addEventListener("click", () => {
      state.wmLibraryScope = "global";
      renderWatermarkLibraryCard();
    });
    el.btnWmScopeCurrent.addEventListener("click", () => {
      state.wmLibraryScope = "current";
      renderWatermarkLibraryCard();
    });
    el.btnResetPhotoWatermark.addEventListener("click", resetSelectedPhotoWatermarkOnly);

    [el.wmLibraryEmpty, el.btnPickWatermark, el.btnPickWatermarkHero, el.btnPickWatermarkCanvas].forEach((node) => {
      node.addEventListener("click", () => postNative({ action: "pickWatermark" }));
    });
    el.btnAddPositionPreset.addEventListener("click", () => openSavePresetModal(false));

    // Save Position Preset Modal
    el.btnSourceCurrent.addEventListener("click", () => {
      savePresetSource = "current";
      const p = updateSavePresetModalPreview();
      el.inputPresetName.value = suggestPresetName(p);
    });
    el.btnSourceGlobal.addEventListener("click", () => {
      savePresetSource = "global";
      const p = updateSavePresetModalPreview();
      el.inputPresetName.value = suggestPresetName(p);
    });
    el.btnCancelSavePreset.addEventListener("click", () => el.savePresetModal.classList.add("hidden"));
    el.btnConfirmSavePreset.addEventListener("click", confirmSavePreset);
    el.inputPresetName.addEventListener("keydown", (e) => {
      if (e.key === "Enter") confirmSavePreset();
      else if (e.key === "Escape") el.savePresetModal.classList.add("hidden");
    });

    // Save Export Preset Modal
    el.btnSaveExportPreset.addEventListener("click", openSaveExportPresetModal);
    el.btnRestoreDefaultExportPreset.addEventListener("click", () => {
      postNative({ action: "restoreDefaultExportPreset" });
    });
    el.btnCancelSaveExportPreset.addEventListener("click", () => el.saveExportPresetModal.classList.add("hidden"));
    el.btnConfirmSaveExportPreset.addEventListener("click", confirmSaveExportPreset);
    el.inputExportPresetName.addEventListener("keydown", (e) => {
      if (e.key === "Enter") confirmSaveExportPreset();
      else if (e.key === "Escape") el.saveExportPresetModal.classList.add("hidden");
    });

    // Rename Modal
    el.btnCancelRename.addEventListener("click", () => {
      renameContext = null;
      el.renameModal.classList.add("hidden");
    });
    el.btnConfirmRename.addEventListener("click", confirmRename);
    el.inputRenameValue.addEventListener("keydown", (e) => {
      if (e.key === "Enter") confirmRename();
      else if (e.key === "Escape") {
        renameContext = null;
        el.renameModal.classList.add("hidden");
      }
    });

    // Inspector Scope Tabs
    el.tabGlobal.addEventListener("click", () => {
      state.scope = "global";
      renderInspectorSettings();
    });
    el.tabCurrent.addEventListener("click", () => {
      state.scope = "current";
      renderInspectorSettings();
    });

    el.btnClearGlobalCustomCenter.addEventListener("click", () => {
      state.globalSettings.customCenter = null;
      state.activePresetId = null;
      scheduleSavePreferences();
      renderAll();
    });

    // Global Sliders
    el.sliderGlobalMargin.addEventListener("input", () => {
      state.globalSettings.marginRatio = parseFloat(el.sliderGlobalMargin.value) / 100;
      state.globalSettings.customCenter = null;
      state.activePresetId = null;
      el.valGlobalMargin.textContent = `${el.sliderGlobalMargin.value}%`;
      renderCanvasWatermarkOnly();
      renderInspectorSettings();
      updateActivePresetHighlight();
      scheduleSavePreferences();
    });
    el.sliderGlobalScale.addEventListener("input", () => {
      state.globalSettings.scale = parseFloat(el.sliderGlobalScale.value) / 100;
      state.activePresetId = null;
      el.valGlobalScale.textContent = `${el.sliderGlobalScale.value}%`;
      renderCanvasWatermarkOnly();
      renderSinglePhotoSizeBar();
      renderCurrentPhotoInspector();
      updateActivePresetHighlight();
      scheduleSavePreferences();
    });
    el.sliderGlobalOpacity.addEventListener("input", () => {
      state.globalSettings.opacity = parseFloat(el.sliderGlobalOpacity.value) / 100;
      state.activePresetId = null;
      el.valGlobalOpacity.textContent = `${el.sliderGlobalOpacity.value}%`;
      renderCanvasWatermarkOnly();
      renderCurrentPhotoInspector();
      updateActivePresetHighlight();
      scheduleSavePreferences();
    });

    // Current Photo Panel Sliders & Nudge
    el.sliderCurrentX.addEventListener("input", () => {
      updateSelectedPhotoOverride({ centerXNorm: parseFloat(el.sliderCurrentX.value) / 100 });
    });
    el.sliderCurrentY.addEventListener("input", () => {
      updateSelectedPhotoOverride({ centerYNorm: parseFloat(el.sliderCurrentY.value) / 100 });
    });
    el.sliderCurrentScale.addEventListener("input", () => {
      updateSelectedPhotoOverride({ scale: parseFloat(el.sliderCurrentScale.value) / 100 });
    });
    el.sliderCurrentOpacity.addEventListener("input", () => {
      updateSelectedPhotoOverride({ opacity: parseFloat(el.sliderCurrentOpacity.value) / 100 });
    });

    document.querySelectorAll(".nudge-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        const photo = getSelectedPhoto();
        if (!photo || !getEffectiveWatermarkForPhoto(photo)) return;
        const p = resolvePlacement(photo.width, photo.height, photo);
        if (!p) return;
        const dx = parseFloat(btn.dataset.dx || "0");
        const dy = parseFloat(btn.dataset.dy || "0");
        updateSelectedPhotoOverride({
          centerXNorm: p.centerXNorm + dx,
          centerYNorm: p.centerYNorm + dy
        });
      });
    });

    el.btnResetCurrentPanel.addEventListener("click", resetSelectedPhoto);
    el.btnApplyAllPanel.addEventListener("click", applySelectedToAll);

    // Inspector Footer -> Export Dialog
    el.btnOpenExportAll.addEventListener("click", () => openExportDialog("all"));
    el.btnOpenExportSelected.addEventListener("click", () => openExportDialog("selected"));

    // Export Dialog top-level controls
    el.btnCloseExportDialog.addEventListener("click", closeExportDialog);
    el.btnCancelExportDialog.addEventListener("click", closeExportDialog);
    el.btnStartExportConfirm.addEventListener("click", executeBatchExportFromDialog);

    el.scopeCardAll.addEventListener("click", () => {
      state.exportDialogScope = "all";
      renderExportDialogState();
    });
    el.scopeCardSelected.addEventListener("click", () => {
      state.exportDialogScope = "selected";
      renderExportDialogState();
    });

    el.chkDualVersion.addEventListener("change", () => {
      state.exportSettings.dualVersionEnabled = el.chkDualVersion.checked;
      state.activeExportPresetId = null;
      scheduleSavePreferences();
      rebuildExportColumnsDOM();
      renderExportDialogState();
      renderTopBar();
      renderExportFooter();
    });

    el.chkAutoOpen.addEventListener("change", () => {
      state.exportSettings.autoOpenOutputFolder = el.chkAutoOpen.checked;
      scheduleSavePreferences();
    });

    // Progress & Alerts
    el.btnCancelExport.addEventListener("click", () => postNative({ action: "cancelBatchExport" }));
    el.btnAlertOk.addEventListener("click", () => el.alertModal.classList.add("hidden"));

    // Keyboard shortcuts (strictly modal-aware so keys never leak behind dialogs)
    function isAnyModalVisible() {
      return !el.alertModal.classList.contains("hidden")
        || !el.renameModal.classList.contains("hidden")
        || !el.saveExportPresetModal.classList.contains("hidden")
        || !el.savePresetModal.classList.contains("hidden")
        || !el.exportSettingsModal.classList.contains("hidden")
        || !el.exportModal.classList.contains("hidden");
    }

    window.addEventListener("keydown", (e) => {
      const tag = document.activeElement ? document.activeElement.tagName : "";

      if (e.key === "Escape") {
        if (!el.alertModal.classList.contains("hidden")) {
          e.preventDefault();
          el.alertModal.classList.add("hidden");
          return;
        }
        if (!el.renameModal.classList.contains("hidden")) {
          e.preventDefault();
          renameContext = null;
          el.renameModal.classList.add("hidden");
          return;
        }
        if (!el.saveExportPresetModal.classList.contains("hidden")) {
          e.preventDefault();
          el.saveExportPresetModal.classList.add("hidden");
          return;
        }
        if (!el.savePresetModal.classList.contains("hidden")) {
          e.preventDefault();
          el.savePresetModal.classList.add("hidden");
          return;
        }
        if (!el.exportSettingsModal.classList.contains("hidden")) {
          e.preventDefault();
          closeExportDialog();
          return;
        }
      }

      if (isAnyModalVisible()) return;
      if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") return;

      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "a") {
        const visible = getVisiblePhotos();
        if (visible.length > 0) {
          e.preventDefault();
          state.selectedPhotoIds = new Set(visible.map((p) => p.id));
          updateSidebarSelectionInPlace();
          renderSyncControls();
          renderExportFooter();
          showToast(`已全选 ${visible.length} 张照片`);
        }
        return;
      }

      if (isWindowsWebView && e.ctrlKey && !e.altKey) {
        const k = e.key.toLowerCase();
        if (k === "o" && !e.shiftKey) {
          e.preventDefault();
          postNative({ action: "pickPhotos" });
          return;
        }
        if (k === "w" && e.shiftKey) {
          e.preventDefault();
          postNative({ action: "pickWatermark" });
          return;
        }
        if (k === "e" && !e.shiftKey) {
          e.preventDefault();
          openExportDialog();
          return;
        }
      }

      if (e.metaKey || e.ctrlKey || e.altKey) return;

      if (e.key === "ArrowLeft") {
        e.preventDefault();
        selectPrevPhoto();
      } else if (e.key === "ArrowRight") {
        e.preventDefault();
        selectNextPhoto();
      }
    });

    // Drag-and-drop handling (macOS intercepts natively; Windows WebView2 forwards real paths via AdditionalObjects)
    if (isWindowsWebView) {
      let dragDepth = 0;
      window.addEventListener("dragenter", (e) => {
        e.preventDefault();
        dragDepth++;
      });
      window.addEventListener("dragover", (e) => {
        e.preventDefault();
        const inWm = window.__isPointInWatermarkDropZone(e.clientX, e.clientY);
        el.watermarkDropZone.classList.toggle("drag-hover", inWm);
        el.globalDropOverlay.classList.toggle("hidden", inWm);
        el.dropOverlayText.textContent = "松开鼠标导入照片或文件夹（拖到右侧水印库可保存新 PNG 水印）";
      });
      window.addEventListener("dragleave", (e) => {
        e.preventDefault();
        dragDepth = Math.max(0, dragDepth - 1);
        if (dragDepth === 0) {
          el.globalDropOverlay.classList.add("hidden");
          el.watermarkDropZone.classList.remove("drag-hover");
        }
      });
      window.addEventListener("drop", (e) => {
        e.preventDefault();
        dragDepth = 0;
        el.globalDropOverlay.classList.add("hidden");
        el.watermarkDropZone.classList.remove("drag-hover");

        const files = Array.from((e.dataTransfer && e.dataTransfer.files) || []);
        if (files.length > 0 && window.chrome && window.chrome.webview && window.chrome.webview.postMessageWithAdditionalObjects) {
          const inWm = window.__isPointInWatermarkDropZone(e.clientX, e.clientY);
          window.chrome.webview.postMessageWithAdditionalObjects(
            { action: "droppedFiles", inWatermarkZone: inWm },
            files
          );
        }
      });
    } else {
      window.addEventListener("dragover", (e) => e.preventDefault());
      window.addEventListener("drop", (e) => e.preventDefault());
    }

    const ro = new ResizeObserver(() => {
      if (getSelectedPhoto()) {
        renderCanvasPhotoAndWatermark();
      }
    });
    ro.observe(el.canvasStage);

    setupSidebarResizer();
    setupCanvasPointerInteractions();
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  // ==================== BOOTSTRAP ====================
  applyPlatformLabels();
  buildNineGrids();
  bindEvents();
  renderAll();
  postNative({ action: "ready" });
})();
