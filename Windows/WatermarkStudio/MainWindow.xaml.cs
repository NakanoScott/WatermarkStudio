using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media.Imaging;
using Microsoft.Web.WebView2.Core;
using Microsoft.Win32;

namespace WatermarkStudio;

public partial class MainWindow : Window
{
    private readonly WatermarkLibrary _watermarkLibrary;
    private readonly ExportPresetStore _exportPresetStore;
    private readonly PreferencesStore _preferencesStore;

    private readonly ConcurrentDictionary<string, string> _photoMap = new();
    private readonly HashSet<string> _importedPaths = new(StringComparer.OrdinalIgnoreCase);
    private readonly object _importedLock = new();

    private readonly ConcurrentDictionary<string, byte[]> _thumbCache = new();
    private readonly ConcurrentDictionary<string, byte[]> _previewCache = new();
    private readonly BlockingCollection<Action> _thumbStaQueue = new();
    private readonly Thread _thumbStaThread;

    private volatile bool _isExporting;
    private volatile bool _exportCancelled;
    private bool _uiReady;
    private readonly List<string> _pendingStartupPaths = new();

    // P/Invoke for native Windows 10/11 dark title bar
    [DllImport("dwmapi.dll", PreserveSig = true)]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public MainWindow()
    {
        InitializeComponent();

        string baseDir = WatermarkLibrary.DefaultBaseDirectory;
        _watermarkLibrary = new WatermarkLibrary(baseDir);
        _exportPresetStore = new ExportPresetStore(baseDir, GetDefaultOutputFolderPath());
        _preferencesStore = new PreferencesStore(baseDir);

        // Background STA worker thread for WIC thumbnail/preview rendering
        _thumbStaThread = new Thread(RunThumbStaLoop)
        {
            IsBackground = true,
            Name = "WatermarkStudio.ThumbSTA"
        };
        _thumbStaThread.SetApartmentState(ApartmentState.STA);
        _thumbStaThread.Start();

        // Capture any file/folder paths passed via command line (drag onto .exe)
        string[] args = Environment.GetCommandLineArgs();
        for (int i = 1; i < args.Length; i++)
        {
            if (File.Exists(args[i]) || Directory.Exists(args[i]))
            {
                _pendingStartupPaths.Add(args[i]);
            }
        }

        Loaded += MainWindow_Loaded;
        Closed += MainWindow_Closed;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        try
        {
            IntPtr hwnd = new WindowInteropHelper(this).Handle;
            int useDark = 1;
            if (DwmSetWindowAttribute(hwnd, 20, ref useDark, sizeof(int)) != 0)
            {
                DwmSetWindowAttribute(hwnd, 19, ref useDark, sizeof(int));
            }
        }
        catch { }
    }

    private void RunThumbStaLoop()
    {
        foreach (Action work in _thumbStaQueue.GetConsumingEnumerable())
        {
            try { work(); } catch { }
        }
    }

    private void MainWindow_Closed(object? sender, EventArgs e)
    {
        _exportCancelled = true;
        _thumbStaQueue.CompleteAdding();
    }

    private async void MainWindow_Loaded(object sender, RoutedEventArgs e)
    {
        try
        {
            string userDataDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "WatermarkStudio",
                "WebView2Data");
            Directory.CreateDirectory(userDataDir);

            var env = await CoreWebView2Environment.CreateAsync(null, userDataDir);
            await WebView.EnsureCoreWebView2Async(env);

            var core = WebView.CoreWebView2;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;

            string uiDir = Path.Combine(AppContext.BaseDirectory, "UI");
            core.SetVirtualHostNameToFolderMapping(
                "app.local",
                uiDir,
                CoreWebView2HostResourceAccessKind.Allow);

            core.AddWebResourceRequestedFilter("https://wmphoto.local/*", CoreWebView2WebResourceContext.All);
            core.WebResourceRequested += Core_WebResourceRequested;
            core.WebMessageReceived += Core_WebMessageReceived;

            core.Navigate("https://app.local/index.html");
        }
        catch (WebView2RuntimeNotFoundException)
        {
            var res = MessageBox.Show(
                "本软件需要 Microsoft Edge WebView2 运行时（Windows 11 默认自带）。\n\n点击「是」前往微软官网下载安装。",
                "缺少 WebView2 运行时",
                MessageBoxButton.YesNo,
                MessageBoxImage.Warning);
            if (res == MessageBoxResult.Yes)
            {
                Process.Start(new ProcessStartInfo("https://developer.microsoft.com/microsoft-edge/webview2/") { UseShellExecute = true });
            }
            Close();
        }
        catch (Exception ex)
        {
            MessageBox.Show($"初始化界面失败：{ex.Message}", "水印工坊", MessageBoxButton.OK, MessageBoxImage.Error);
            Close();
        }
    }

    // ==================== VIRTUAL IMAGE SERVER (https://wmphoto.local/*) ====================

    private void Core_WebResourceRequested(object? sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        var deferral = e.GetDeferral();
        Uri reqUri = new(e.Request.Uri);
        string[] segments = reqUri.AbsolutePath.Trim('/').Split('/', StringSplitOptions.RemoveEmptyEntries);
        string kind = segments.Length > 0 ? segments[0].ToLowerInvariant() : "";
        string id = segments.Length > 1 ? Uri.UnescapeDataString(segments[1]) : "";

        _thumbStaQueue.Add(() =>
        {
            byte[]? payload = null;
            string mime = "image/jpeg";
            string cacheHeader = "no-store";

            try
            {
                if (kind == "wm" && !string.IsNullOrEmpty(id))
                {
                    string? wmPath = _watermarkLibrary.GetFilePathForWatermarkId(id);
                    if (!string.IsNullOrEmpty(wmPath) && File.Exists(wmPath))
                    {
                        payload = File.ReadAllBytes(wmPath);
                        mime = GetMimeTypeForPath(wmPath);
                        cacheHeader = "max-age=3600";
                    }
                }
                else if (kind == "watermark")
                {
                    string? wmPath = _watermarkLibrary.GetActiveWatermarkFilePath();
                    if (!string.IsNullOrEmpty(wmPath) && File.Exists(wmPath))
                    {
                        payload = File.ReadAllBytes(wmPath);
                        mime = GetMimeTypeForPath(wmPath);
                    }
                }
                else if (kind == "thumb" && !string.IsNullOrEmpty(id))
                {
                    if (!_thumbCache.TryGetValue(id, out payload))
                    {
                        if (_photoMap.TryGetValue(id, out string? photoPath))
                        {
                            payload = ImageEngine.GenerateThumbnailJpegBytes(photoPath, 240, 78);
                            if (payload != null)
                            {
                                if (_thumbCache.Count > 250) _thumbCache.Clear();
                                _thumbCache[id] = payload;
                            }
                        }
                    }
                }
                else if (kind == "preview" && !string.IsNullOrEmpty(id))
                {
                    if (!_previewCache.TryGetValue(id, out payload))
                    {
                        if (_photoMap.TryGetValue(id, out string? photoPath))
                        {
                            payload = ImageEngine.GenerateThumbnailJpegBytes(photoPath, 2200, 88);
                            if (payload != null)
                            {
                                if (_previewCache.Count > 20) _previewCache.Clear();
                                _previewCache[id] = payload;
                            }
                        }
                    }
                }
            }
            catch { }

            Dispatcher.BeginInvoke(() =>
            {
                try
                {
                    if (WebView.CoreWebView2 == null)
                    {
                        deferral.Complete();
                        return;
                    }

                    if (payload == null)
                    {
                        e.Response = WebView.CoreWebView2.Environment.CreateWebResourceResponse(
                            null, 404, "Not Found", "Access-Control-Allow-Origin: *");
                    }
                    else
                    {
                        var stream = new MemoryStream(payload, writable: false);
                        string headers = $"Content-Type: {mime}\r\nCache-Control: {cacheHeader}\r\nAccess-Control-Allow-Origin: *";
                        e.Response = WebView.CoreWebView2.Environment.CreateWebResourceResponse(
                            stream, 200, "OK", headers);
                    }
                }
                catch { }
                finally
                {
                    deferral.Complete();
                }
            });
        });
    }

    private static string GetMimeTypeForPath(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".png"  => "image/png",
        ".webp" => "image/webp",
        ".gif"  => "image/gif",
        ".jpg" or ".jpeg" => "image/jpeg",
        _       => "image/png"
    };

    // ==================== JS <-> C# BRIDGE ====================

    private void SendEventToJS(object payload)
    {
        try
        {
            string json = JsonSerializer.Serialize(payload);
            string script = $"window.__onNativeEvent && window.__onNativeEvent({json});";
            Dispatcher.BeginInvoke(() =>
            {
                try { WebView.CoreWebView2?.ExecuteScriptAsync(script); } catch { }
            });
        }
        catch { }
    }

    private void PushLibraryState(string? toast = null, string? savedPresetId = null)
    {
        var evt = new Dictionary<string, object?>
        {
            ["type"] = "libraryUpdated",
            ["library"] = _watermarkLibrary.GetSerializedState()
        };
        if (!string.IsNullOrEmpty(savedPresetId)) evt["savedPresetId"] = savedPresetId;
        if (!string.IsNullOrEmpty(toast)) evt["toast"] = toast;
        SendEventToJS(evt);
    }

    private void PushExportPresets(string? toast = null, string? savedExportPresetId = null)
    {
        var evt = new Dictionary<string, object?>
        {
            ["type"] = "exportPresetsUpdated",
            ["exportPresets"] = _exportPresetStore.GetSnapshot()
        };
        if (!string.IsNullOrEmpty(savedExportPresetId)) evt["savedExportPresetId"] = savedExportPresetId;
        if (!string.IsNullOrEmpty(toast)) evt["toast"] = toast;
        SendEventToJS(evt);
    }

    private static string? GetStr(JsonObject? obj, string key)
    {
        if (obj == null || !obj.TryGetPropertyValue(key, out JsonNode? n) || n == null) return null;
        try { return n.GetValue<string>(); } catch { return null; }
    }

    private static double GetDouble(JsonObject? obj, string key, double fallback)
    {
        if (obj == null || !obj.TryGetPropertyValue(key, out JsonNode? n) || n == null) return fallback;
        try
        {
            double d = n.GetValue<double>();
            return (double.IsNaN(d) || double.IsInfinity(d)) ? fallback : d;
        }
        catch { return fallback; }
    }

    private static bool GetBool(JsonObject? obj, string key, bool fallback)
    {
        if (obj == null || !obj.TryGetPropertyValue(key, out JsonNode? n) || n == null) return fallback;
        try { return n.GetValue<bool>(); } catch { return fallback; }
    }

    private void Core_WebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            if (JsonNode.Parse(e.WebMessageAsJson) is not JsonObject body) return;
            string? action = GetStr(body, "action");
            if (string.IsNullOrEmpty(action)) return;

            switch (action)
            {
                case "ready":
                    _uiReady = true;
                    SendInitialState();
                    if (_pendingStartupPaths.Count > 0)
                    {
                        var copy = _pendingStartupPaths.ToList();
                        _pendingStartupPaths.Clear();
                        ImportPhotoPathsAsync(copy);
                    }
                    break;

                case "droppedFiles":
                {
                    bool inWm = GetBool(body, "inWatermarkZone", false);
                    var paths = new List<string>();
                    if (e.AdditionalObjects != null)
                    {
                        foreach (object obj in e.AdditionalObjects)
                        {
                            if (obj is CoreWebView2File f && !string.IsNullOrEmpty(f.Path))
                            {
                                paths.Add(f.Path);
                            }
                        }
                    }
                    if (paths.Count > 0)
                    {
                        if (inWm) ImportWatermarks(paths);
                        else ImportPhotoPathsAsync(paths);
                    }
                    break;
                }

                case "pickPhotos":
                    OpenPhotosDialog();
                    break;

                case "pickWatermark":
                    OpenWatermarkDialog();
                    break;

                case "selectWatermark":
                    _watermarkLibrary.SelectWatermark(GetStr(body, "id"));
                    PushLibraryState();
                    break;

                case "renameWatermark":
                {
                    string? id = GetStr(body, "id");
                    string? name = GetStr(body, "name");
                    if (!string.IsNullOrEmpty(id) && !string.IsNullOrEmpty(name) &&
                        _watermarkLibrary.RenameWatermark(id, name))
                    {
                        PushLibraryState("已重命名水印");
                    }
                    break;
                }

                case "deleteWatermark":
                {
                    string? id = GetStr(body, "id");
                    if (!string.IsNullOrEmpty(id) && _watermarkLibrary.DeleteWatermark(id))
                    {
                        PushLibraryState("已从水印库删除");
                    }
                    break;
                }

                case "savePositionPreset":
                {
                    string? wmId = GetStr(body, "watermarkId");
                    if (!string.IsNullOrEmpty(wmId) && body["preset"] is JsonObject pObj)
                    {
                        var model = new PositionPresetModel
                        {
                            Id = GetStr(pObj, "id") ?? "",
                            Name = GetStr(pObj, "name") ?? "位置预设",
                            Mode = GetStr(pObj, "mode") ?? "anchor",
                            Anchor = GetStr(pObj, "anchor") ?? "bottomRight",
                            MarginRatio = GetDouble(pObj, "marginRatio", 0.04),
                            CenterXNorm = GetDouble(pObj, "centerXNorm", 0.85),
                            CenterYNorm = GetDouble(pObj, "centerYNorm", 0.90),
                            Scale = GetDouble(pObj, "scale", 0.24),
                            Opacity = GetDouble(pObj, "opacity", 0.85)
                        };
                        var saved = _watermarkLibrary.SavePreset(wmId, model);
                        if (saved != null)
                        {
                            PushLibraryState($"已保存位置预设「{saved.Name}」", saved.Id);
                        }
                    }
                    break;
                }

                case "renamePositionPreset":
                {
                    string? wmId = GetStr(body, "watermarkId");
                    string? pid = GetStr(body, "presetId");
                    string? name = GetStr(body, "name");
                    if (!string.IsNullOrEmpty(wmId) && !string.IsNullOrEmpty(pid) && !string.IsNullOrEmpty(name) &&
                        _watermarkLibrary.RenamePreset(wmId, pid, name))
                    {
                        PushLibraryState("已重命名位置预设");
                    }
                    break;
                }

                case "deletePositionPreset":
                {
                    string? wmId = GetStr(body, "watermarkId");
                    string? pid = GetStr(body, "presetId");
                    if (!string.IsNullOrEmpty(wmId) && !string.IsNullOrEmpty(pid) &&
                        _watermarkLibrary.DeletePreset(wmId, pid))
                    {
                        PushLibraryState("已删除位置预设");
                    }
                    break;
                }

                case "setWatermarkLastPreset":
                {
                    string? wmId = GetStr(body, "watermarkId");
                    if (!string.IsNullOrEmpty(wmId))
                    {
                        _watermarkLibrary.SetLastUsedPreset(wmId, GetStr(body, "presetId"));
                    }
                    break;
                }

                case "pickOutputFolder":
                    OpenOutputFolderDialog(GetStr(body, "currentPath"), GetStr(body, "slot") ?? "A");
                    break;

                case "openOutputFolder":
                    OpenFolderInExplorer(GetStr(body, "path"));
                    break;

                case "saveExportPreset":
                {
                    if (body["preset"] is JsonObject pObj)
                    {
                        string pid = _exportPresetStore.SavePreset(pObj);
                        string pname = GetStr(pObj, "name") ?? "导出预设";
                        PushExportPresets($"已保存导出预设「{pname}」", pid);
                    }
                    break;
                }

                case "renameExportPreset":
                {
                    string? pid = GetStr(body, "id");
                    string? name = GetStr(body, "name");
                    if (!string.IsNullOrEmpty(pid) && !string.IsNullOrEmpty(name) &&
                        _exportPresetStore.RenamePreset(pid, name))
                    {
                        PushExportPresets("已重命名导出预设");
                    }
                    break;
                }

                case "deleteExportPreset":
                {
                    string? pid = GetStr(body, "id");
                    if (!string.IsNullOrEmpty(pid) && _exportPresetStore.DeletePreset(pid))
                    {
                        PushExportPresets("已删除导出预设");
                    }
                    break;
                }

                case "restoreDefaultExportPreset":
                    _exportPresetStore.RestoreDefaults();
                    PushExportPresets("已恢复默认导出预设（双版本 + 单版本 L / S）");
                    break;

                case "savePreferences":
                    _preferencesStore.Save(
                        body["globalSettings"] as JsonObject,
                        body["exportSettings"] as JsonObject);
                    break;

                case "removePhoto":
                {
                    string? id = GetStr(body, "id");
                    string? path = GetStr(body, "path");
                    if (!string.IsNullOrEmpty(id))
                    {
                        _photoMap.TryRemove(id, out _);
                        _thumbCache.TryRemove(id, out _);
                        _previewCache.TryRemove(id, out _);
                    }
                    if (!string.IsNullOrEmpty(path))
                    {
                        lock (_importedLock) _importedPaths.Remove(path);
                    }
                    break;
                }

                case "clearPhotos":
                    _photoMap.Clear();
                    _thumbCache.Clear();
                    _previewCache.Clear();
                    lock (_importedLock) _importedPaths.Clear();
                    break;

                case "startBatchExport":
                    HandleStartBatchExport(body);
                    break;

                case "cancelBatchExport":
                    _exportCancelled = true;
                    break;
            }
        }
        catch (Exception ex)
        {
            Debug.WriteLine($"WebMessageReceived error: {ex}");
        }
    }

    // ==================== INITIAL STATE ====================

    private static string GetDefaultOutputFolderPath()
    {
        string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        if (string.IsNullOrEmpty(desktop))
        {
            desktop = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }
        return Path.Combine(desktop, "水印导出");
    }

    private void SendInitialState()
    {
        string defaultOut = GetDefaultOutputFolderPath();
        JsonObject exportSettings = _preferencesStore.ExportSettings != null
            ? (JsonObject)_preferencesStore.ExportSettings.DeepClone()
            : new JsonObject();

        var payload = new Dictionary<string, object?>
        {
            ["type"] = "init",
            ["homeDir"] = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            ["defaultOutputFolder"] = defaultOut,
            ["exportSettings"] = exportSettings,
            ["library"] = _watermarkLibrary.GetSerializedState(),
            ["exportPresets"] = _exportPresetStore.GetSnapshot()
        };
        if (_preferencesStore.GlobalSettings != null)
        {
            payload["globalSettings"] = _preferencesStore.GlobalSettings;
        }
        SendEventToJS(payload);
    }

    // ==================== FILE & FOLDER DIALOGS ====================

    private void OpenPhotosDialog()
    {
        var dlg = new OpenFileDialog
        {
            Title = "导入照片（也可直接将照片或整个文件夹拖进窗口）",
            Filter = "图片文件|*.jpg;*.jpeg;*.png;*.heic;*.heif;*.tif;*.tiff;*.webp;*.bmp|所有文件|*.*",
            Multiselect = true
        };
        if (dlg.ShowDialog(this) == true && dlg.FileNames.Length > 0)
        {
            ImportPhotoPathsAsync(dlg.FileNames);
        }
    }

    private void OpenWatermarkDialog()
    {
        var dlg = new OpenFileDialog
        {
            Title = "导入 PNG 水印到水印库（可多选）",
            Filter = "PNG / 图片文件|*.png;*.webp;*.tif;*.tiff;*.jpg;*.jpeg;*.bmp|所有文件|*.*",
            Multiselect = true
        };
        if (dlg.ShowDialog(this) == true && dlg.FileNames.Length > 0)
        {
            ImportWatermarks(dlg.FileNames);
        }
    }

    private void OpenOutputFolderDialog(string? currentPath, string slot)
    {
        var dlg = new OpenFolderDialog
        {
            Title = "选择导出目标文件夹",
            Multiselect = false
        };
        if (!string.IsNullOrEmpty(currentPath) && Directory.Exists(currentPath))
        {
            dlg.InitialDirectory = currentPath;
        }
        if (dlg.ShowDialog(this) == true && !string.IsNullOrEmpty(dlg.FolderName))
        {
            SendEventToJS(new
            {
                type = "outputFolderSelected",
                path = dlg.FolderName,
                slot
            });
        }
    }

    private static void OpenFolderInExplorer(string? folderPath)
    {
        if (string.IsNullOrWhiteSpace(folderPath)) return;
        try
        {
            Directory.CreateDirectory(folderPath);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{folderPath}\"") { UseShellExecute = true });
        }
        catch { }
    }

    // ==================== IMPORT WATERMARKS & PHOTOS ====================

    private void ImportWatermarks(IEnumerable<string> paths)
    {
        int imported = 0;
        int duplicates = 0;
        WatermarkEntryModel? lastEntry = null;
        string? lastErr = null;

        foreach (string p in paths)
        {
            if (!File.Exists(p)) continue;
            var entry = _watermarkLibrary.ImportWatermark(p, out bool existed, out string? err);
            if (entry != null)
            {
                lastEntry = entry;
                if (existed) duplicates++;
                else imported++;
            }
            else if (!string.IsNullOrEmpty(err))
            {
                lastErr = err;
            }
        }

        if (imported == 0 && duplicates == 0)
        {
            SendEventToJS(new { type = "alert", message = lastErr ?? "无法导入该图片作为水印。" });
            return;
        }

        string toast = "";
        if (imported > 1) toast = $"已保存 {imported} 个水印到水印库";
        else if (imported == 1 && lastEntry != null) toast = $"已保存水印「{lastEntry.Name}」到水印库";
        else if (duplicates > 0 && lastEntry != null) toast = $"水印「{lastEntry.Name}」已在水印库中，已自动切换";

        PushLibraryState(toast);
    }

    private void ImportPhotoPathsAsync(IEnumerable<string> inputPaths)
    {
        var inputs = inputPaths.ToList();
        HashSet<string> existingSnapshot;
        lock (_importedLock) existingSnapshot = new HashSet<string>(_importedPaths, StringComparer.OrdinalIgnoreCase);

        Task.Run(() =>
        {
            var discovered = new List<string>();
            foreach (string raw in inputs)
            {
                try
                {
                    if (Directory.Exists(raw))
                    {
                        foreach (string f in Directory.EnumerateFiles(raw, "*.*", SearchOption.AllDirectories))
                        {
                            string name = Path.GetFileName(f);
                            if (name.StartsWith(".")) continue;
                            if (ImageEngine.IsSupportedImagePath(f)) discovered.Add(f);
                        }
                    }
                    else if (File.Exists(raw) && ImageEngine.IsSupportedImagePath(raw))
                    {
                        discovered.Add(raw);
                    }
                }
                catch { }
            }

            discovered.Sort((a, b) => StringComparer.CurrentCultureIgnoreCase.Compare(
                Path.GetFileName(a), Path.GetFileName(b)));

            var seen = new HashSet<string>(existingSnapshot, StringComparer.OrdinalIgnoreCase);
            var addedItems = new List<object>();
            var addedFullPaths = new List<string>();

            foreach (string filePath in discovered)
            {
                string fullPath;
                try { fullPath = Path.GetFullPath(filePath); } catch { continue; }
                if (!seen.Add(fullPath)) continue;

                Size sz = ImageEngine.InspectImagePixelSize(fullPath);
                if (sz.IsEmpty || sz.Width <= 0 || sz.Height <= 0) continue;

                string id = Guid.NewGuid().ToString().ToUpperInvariant();
                _photoMap[id] = fullPath;
                addedFullPaths.Add(fullPath);
                addedItems.Add(new
                {
                    id,
                    path = fullPath,
                    fileName = Path.GetFileName(fullPath),
                    width = (int)sz.Width,
                    height = (int)sz.Height
                });
            }

            lock (_importedLock)
            {
                foreach (string p in addedFullPaths) _importedPaths.Add(p);
            }

            SendEventToJS(new
            {
                type = "photosImported",
                photos = addedItems
            });
        });
    }

    // ==================== BATCH EXPORT ENGINE (DEDICATED STA THREAD) ====================

    private void HandleStartBatchExport(JsonObject body)
    {
        if (_isExporting) return;

        if (body["items"] is not JsonArray itemsArr || itemsArr.Count == 0)
        {
            SendEventToJS(new { type = "alert", message = "请先导入需要添加水印的照片。" });
            return;
        }

        var versions = new List<JsonObject>();
        if (body["versions"] is JsonArray versArr && versArr.Count > 0)
        {
            foreach (JsonNode? vn in versArr)
            {
                if (vn is JsonObject vo) versions.Add((JsonObject)vo.DeepClone());
            }
        }
        else if (body["exportSettings"] is JsonObject singleExp)
        {
            versions.Add((JsonObject)singleExp.DeepClone());
        }

        if (versions.Count == 0)
        {
            SendEventToJS(new { type = "alert", message = "缺少导出版本配置。" });
            return;
        }

        var itemsSnapshot = new List<JsonObject>();
        foreach (JsonNode? n in itemsArr)
        {
            if (n is JsonObject io) itemsSnapshot.Add((JsonObject)io.DeepClone());
        }

        var globalDict = body["globalSettings"] as JsonObject;
        ImageEngine.ParseAnchorName(GetStr(globalDict, "anchor"), out int aRow, out int aCol);
        var globalSettings = new GlobalWatermarkSettings
        {
            AnchorRow = aRow,
            AnchorCol = aCol,
            MarginRatio = GetDouble(globalDict, "marginRatio", 0.04),
            Scale = GetDouble(globalDict, "scale", 0.24),
            Opacity = GetDouble(globalDict, "opacity", 0.85),
            HasCustomCenter = false,
            CustomCenterXNorm = 0.5,
            CustomCenterYNorm = 0.5
        };

        if (globalDict?["customCenter"] is JsonObject cc &&
            cc["x"] != null && cc["y"] != null)
        {
            globalSettings.HasCustomCenter = true;
            globalSettings.CustomCenterXNorm = GetDouble(cc, "x", 0.5);
            globalSettings.CustomCenterYNorm = GetDouble(cc, "y", 0.5);
        }

        bool autoOpenFolder = GetBool(body, "autoOpenOutputFolder", true);
        string defaultOutDir = GetDefaultOutputFolderPath();

        _isExporting = true;
        _exportCancelled = false;

        int versionCount = versions.Count;
        int totalTasks = itemsSnapshot.Count * versionCount;

        SendEventToJS(new
        {
            type = "exportStarted",
            total = totalTasks,
            photoCount = itemsSnapshot.Count,
            versionCount
        });

        var exportThread = new Thread(() =>
        {
            int successCount = 0;
            int completedTasks = 0;
            bool cancelled = false;
            var errors = new List<string>();
            var touchedFolders = new List<string>();
            var touchedFolderSet = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            try
            {
                // Pre-load default watermark + all per-photo independent watermarks on this STA thread
                string? defaultWmPath = _watermarkLibrary.GetActiveWatermarkFilePath();
                BitmapSource? defaultWmBmp = !string.IsNullOrEmpty(defaultWmPath)
                    ? ImageEngine.LoadUprightBitmap(defaultWmPath, out _)
                    : null;

                var wmCache = new Dictionary<string, BitmapSource>();
                foreach (var item in itemsSnapshot)
                {
                    string? indWmId = (item["override"] is JsonObject ov) ? GetStr(ov, "watermarkId") : null;
                    if (!string.IsNullOrEmpty(indWmId) && !wmCache.ContainsKey(indWmId))
                    {
                        string? p = _watermarkLibrary.GetFilePathForWatermarkId(indWmId);
                        if (!string.IsNullOrEmpty(p))
                        {
                            var bmp = ImageEngine.LoadUprightBitmap(p, out _);
                            if (bmp != null) wmCache[indWmId] = bmp;
                        }
                    }
                }

                for (int i = 0; i < itemsSnapshot.Count && !cancelled; i++)
                {
                    var item = itemsSnapshot[i];
                    string? filePath = GetStr(item, "path");
                    string fileName = GetStr(item, "fileName") ?? "";
                    if (string.IsNullOrEmpty(filePath))
                    {
                        completedTasks += versionCount;
                        continue;
                    }

                    PlacementSpec spec = PlacementSpec.None;
                    BitmapSource? effectiveWm = defaultWmBmp;

                    if (item["override"] is JsonObject ov)
                    {
                        bool hasPos = GetBool(ov, "hasPosition", false);
                        if (!hasPos && ov["hasPosition"] == null && ov["centerXNorm"] != null && ov["centerYNorm"] != null)
                        {
                            hasPos = true;
                        }
                        if (hasPos)
                        {
                            spec.HasCustomPosition = true;
                            spec.CenterXNorm = GetDouble(ov, "centerXNorm", 0.5);
                            spec.CenterYNorm = GetDouble(ov, "centerYNorm", 0.5);
                        }
                        if (ov["scale"] != null)
                        {
                            spec.Scale = GetDouble(ov, "scale", -1.0);
                        }
                        if (ov["opacity"] != null)
                        {
                            spec.Opacity = GetDouble(ov, "opacity", -1.0);
                        }
                        string? indWmId = GetStr(ov, "watermarkId");
                        if (!string.IsNullOrEmpty(indWmId) && wmCache.TryGetValue(indWmId, out BitmapSource? indBmp))
                        {
                            effectiveWm = indBmp;
                        }
                    }

                    for (int vIdx = 0; vIdx < versionCount; vIdx++)
                    {
                        if (_exportCancelled)
                        {
                            cancelled = true;
                            break;
                        }

                        var ver = versions[vIdx];
                        string verLabel = GetStr(ver, "label") ?? (versionCount > 1 ? (vIdx == 0 ? "版本 A" : "版本 B") : "");

                        SendEventToJS(new
                        {
                            type = "exportProgress",
                            completed = completedTasks,
                            total = totalTasks,
                            fileName = string.IsNullOrEmpty(verLabel) ? fileName : $"[{verLabel}] {fileName}"
                        });

                        if (effectiveWm == null)
                        {
                            errors.Add($"{fileName}：未找到有效 PNG 水印");
                            completedTasks++;
                            continue;
                        }

                        string destMode = GetStr(ver, "destinationMode") ?? "newSubfolder";
                        string rawSub = (GetStr(ver, "newSubfolderName") ?? "水印导出").Trim();
                        foreach (char bad in Path.GetInvalidFileNameChars())
                        {
                            rawSub = rawSub.Replace(bad, '_');
                        }
                        if (string.IsNullOrWhiteSpace(rawSub)) rawSub = "水印导出";

                        string customPath = GetStr(ver, "outputFolderPath") ?? "";
                        if (string.IsNullOrWhiteSpace(customPath)) customPath = defaultOutDir;

                        string sourceDir = Path.GetDirectoryName(filePath) ?? defaultOutDir;
                        string destFolder = destMode switch
                        {
                            "sameAsOriginal" => sourceDir,
                            "newSubfolder"   => Path.Combine(sourceDir, rawSub),
                            _                => customPath
                        };

                        try
                        {
                            Directory.CreateDirectory(destFolder);
                        }
                        catch (Exception ex)
                        {
                            errors.Add($"{fileName}：无法创建目录 ({ex.Message})");
                            completedTasks++;
                            continue;
                        }

                        string qualityMode = GetStr(ver, "qualityMode") ?? "autoMatch";
                        double targetMB = GetDouble(ver, "targetSizeMB", 5.0);
                        bool isAutoMatch = qualityMode == "autoMatch";
                        bool isTargetSize = !isAutoMatch && qualityMode == "targetSize" && targetMB > 0.05;
                        bool forceJpeg = isAutoMatch || isTargetSize;

                        var exportOpts = new ExportOptions
                        {
                            QualityTier = ImageEngine.ParseQualityTier(GetStr(ver, "qualityTier")),
                            AutoMatchOriginalSize = isAutoMatch,
                            TargetFileSizeBytes = isTargetSize ? (long)Math.Max(51200.0, Math.Round(targetMB * 1024.0 * 1024.0)) : 0,
                            MaxMegapixels = GetDouble(ver, "maxMegapixels", 0.0),
                            OverwriteExisting = GetBool(ver, "overwriteExisting", false)
                        };

                        string suffix = GetStr(ver, "filenameSuffix") ?? "";
                        string destPath = ImageEngine.ResolveOutputFilePath(
                            filePath, destFolder, suffix, exportOpts.QualityTier, forceJpeg, exportOpts.OverwriteExisting);

                        bool ok = ImageEngine.RenderAndExport(
                            filePath, destPath, effectiveWm, globalSettings, spec, exportOpts,
                            out long writtenBytes, out string? renderErr);

                        if (ok)
                        {
                            successCount++;
                            string stdFolder = Path.GetFullPath(destFolder);
                            if (touchedFolderSet.Add(stdFolder))
                            {
                                touchedFolders.Add(stdFolder);
                            }
                        }
                        else
                        {
                            errors.Add(renderErr ?? $"{fileName}：导出失败");
                        }

                        completedTasks++;
                        string outName = Path.GetFileName(destPath);
                        SendEventToJS(new
                        {
                            type = "exportProgress",
                            completed = completedTasks,
                            total = totalTasks,
                            fileName = string.IsNullOrEmpty(verLabel) ? outName : $"[{verLabel}] {outName}",
                            lastBytes = writtenBytes
                        });
                    }
                }
            }
            catch (Exception ex)
            {
                errors.Add($"导出过程异常：{ex.Message}");
            }
            finally
            {
                _isExporting = false;
                string primaryFolder = touchedFolders.FirstOrDefault() ?? defaultOutDir;

                SendEventToJS(new
                {
                    type = "exportComplete",
                    successCount,
                    totalCount = totalTasks,
                    versionCount,
                    cancelled,
                    errors,
                    outputFolderPath = primaryFolder
                });

                if (!cancelled && autoOpenFolder && successCount > 0)
                {
                    int limit = Math.Min(touchedFolders.Count, 3);
                    for (int f = 0; f < limit; f++)
                    {
                        OpenFolderInExplorer(touchedFolders[f]);
                    }
                }
            }
        })
        {
            IsBackground = true,
            Name = "WatermarkStudio.ExportSTA"
        };
        exportThread.SetApartmentState(ApartmentState.STA);
        exportThread.Start();
    }
}
