using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Windows;

namespace WatermarkStudio;

public class PositionPresetModel
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "位置预设";
    [JsonPropertyName("mode")] public string Mode { get; set; } = "anchor";
    [JsonPropertyName("anchor")] public string Anchor { get; set; } = "bottomRight";
    [JsonPropertyName("marginRatio")] public double MarginRatio { get; set; } = 0.04;
    [JsonPropertyName("centerXNorm")] public double CenterXNorm { get; set; } = 0.85;
    [JsonPropertyName("centerYNorm")] public double CenterYNorm { get; set; } = 0.90;
    [JsonPropertyName("scale")] public double Scale { get; set; } = 0.24;
    [JsonPropertyName("opacity")] public double Opacity { get; set; } = 0.85;
}

public class WatermarkEntryModel
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("originalFileName")] public string OriginalFileName { get; set; } = "";
    [JsonPropertyName("storedFileName")] public string StoredFileName { get; set; } = "";
    [JsonPropertyName("sha256")] public string Sha256 { get; set; } = "";
    [JsonPropertyName("width")] public int Width { get; set; }
    [JsonPropertyName("height")] public int Height { get; set; }
    [JsonPropertyName("createdAt")] public long CreatedAt { get; set; }
    [JsonPropertyName("lastUsedPresetId")] public string? LastUsedPresetId { get; set; }
    [JsonPropertyName("presets")] public List<PositionPresetModel> Presets { get; set; } = new();
}

public class WatermarkLibraryCatalog
{
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    [JsonPropertyName("activeWatermarkId")] public string? ActiveWatermarkId { get; set; }
    [JsonPropertyName("watermarks")] public List<WatermarkEntryModel> Watermarks { get; set; } = new();
}

public class WatermarkLibrary
{
    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };

    private readonly object _lock = new();
    private readonly string _watermarksDir;
    private readonly string _catalogPath;
    private WatermarkLibraryCatalog _catalog = new();

    public string BaseDirectory { get; }

    public string? ActiveWatermarkId
    {
        get { lock (_lock) return _catalog.ActiveWatermarkId; }
    }

    public static string DefaultBaseDirectory =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "WatermarkStudio");

    public WatermarkLibrary(string baseDirectory)
    {
        BaseDirectory = baseDirectory;
        _watermarksDir = Path.Combine(baseDirectory, "Watermarks");
        _catalogPath = Path.Combine(baseDirectory, "library.json");
        Directory.CreateDirectory(_watermarksDir);
        LoadFromDisk();
    }

    private void LoadFromDisk()
    {
        lock (_lock)
        {
            _catalog = new WatermarkLibraryCatalog();
            if (!File.Exists(_catalogPath)) return;

            try
            {
                string json = File.ReadAllText(_catalogPath);
                var loaded = JsonSerializer.Deserialize<WatermarkLibraryCatalog>(json);
                if (loaded == null) return;

                foreach (var entry in loaded.Watermarks ?? new List<WatermarkEntryModel>())
                {
                    if (string.IsNullOrEmpty(entry.StoredFileName)) continue;
                    string full = Path.Combine(_watermarksDir, entry.StoredFileName);
                    if (!File.Exists(full)) continue;
                    entry.Presets ??= new List<PositionPresetModel>();
                    _catalog.Watermarks.Add(entry);
                }

                if (!string.IsNullOrEmpty(loaded.ActiveWatermarkId) &&
                    _catalog.Watermarks.Any(w => w.Id == loaded.ActiveWatermarkId))
                {
                    _catalog.ActiveWatermarkId = loaded.ActiveWatermarkId;
                }
                else if (_catalog.Watermarks.Count > 0)
                {
                    _catalog.ActiveWatermarkId = _catalog.Watermarks[0].Id;
                }
            }
            catch
            {
                _catalog = new WatermarkLibraryCatalog();
            }
        }
    }

    private void SaveToDiskLocked()
    {
        try
        {
            string json = JsonSerializer.Serialize(_catalog, JsonOpts);
            string tmp = _catalogPath + ".tmp";
            File.WriteAllText(tmp, json);
            File.Move(tmp, _catalogPath, overwrite: true);
        }
        catch { }
    }

    private static string ComputeSha256Hex(byte[] data)
    {
        byte[] hash = SHA256.HashData(data);
        return Convert.ToHexString(hash).ToLowerInvariant();
    }

    public WatermarkEntryModel? ImportWatermark(string sourcePath, out bool alreadyExisted, out string? error)
    {
        alreadyExisted = false;
        error = null;

        Size sz = ImageEngine.InspectImagePixelSize(sourcePath);
        if (sz.IsEmpty || sz.Width <= 0 || sz.Height <= 0)
        {
            error = $"无法读取该图片作为水印：{Path.GetFileName(sourcePath)}";
            return null;
        }

        byte[] fileData;
        try
        {
            fileData = File.ReadAllBytes(sourcePath);
            if (fileData.Length == 0)
            {
                error = "图片文件为空";
                return null;
            }
        }
        catch (Exception ex)
        {
            error = ex.Message;
            return null;
        }

        string hash = ComputeSha256Hex(fileData);

        lock (_lock)
        {
            var existing = _catalog.Watermarks.FirstOrDefault(w => w.Sha256 == hash);
            if (existing != null)
            {
                _catalog.ActiveWatermarkId = existing.Id;
                SaveToDiskLocked();
                alreadyExisted = true;
                return existing;
            }

            string wmId = Guid.NewGuid().ToString().ToUpperInvariant();
            string ext = Path.GetExtension(sourcePath).ToLowerInvariant();
            if (string.IsNullOrEmpty(ext)) ext = ".png";
            string storedFileName = $"{wmId}{ext}";
            string destPath = Path.Combine(_watermarksDir, storedFileName);

            try
            {
                File.WriteAllBytes(destPath, fileData);
            }
            catch (Exception ex)
            {
                error = ex.Message;
                return null;
            }

            string baseName = Path.GetFileNameWithoutExtension(sourcePath);
            if (string.IsNullOrWhiteSpace(baseName)) baseName = "未命名水印";

            var entry = new WatermarkEntryModel
            {
                Id = wmId,
                Name = baseName,
                OriginalFileName = Path.GetFileName(sourcePath),
                StoredFileName = storedFileName,
                Sha256 = hash,
                Width = (int)sz.Width,
                Height = (int)sz.Height,
                CreatedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                Presets = new List<PositionPresetModel>()
            };

            _catalog.Watermarks.Insert(0, entry);
            _catalog.ActiveWatermarkId = wmId;
            SaveToDiskLocked();
            return entry;
        }
    }

    public bool SelectWatermark(string? watermarkId)
    {
        lock (_lock)
        {
            if (string.IsNullOrEmpty(watermarkId))
            {
                _catalog.ActiveWatermarkId = null;
                SaveToDiskLocked();
                return true;
            }
            if (!_catalog.Watermarks.Any(w => w.Id == watermarkId)) return false;
            _catalog.ActiveWatermarkId = watermarkId;
            SaveToDiskLocked();
            return true;
        }
    }

    public bool RenameWatermark(string watermarkId, string newName)
    {
        string trimmed = (newName ?? "").Trim();
        if (string.IsNullOrEmpty(trimmed)) return false;

        lock (_lock)
        {
            var wm = _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
            if (wm == null) return false;
            wm.Name = trimmed;
            SaveToDiskLocked();
            return true;
        }
    }

    public bool DeleteWatermark(string watermarkId)
    {
        lock (_lock)
        {
            int idx = _catalog.Watermarks.FindIndex(w => w.Id == watermarkId);
            if (idx < 0) return false;

            string stored = _catalog.Watermarks[idx].StoredFileName;
            if (!string.IsNullOrEmpty(stored))
            {
                try { File.Delete(Path.Combine(_watermarksDir, stored)); } catch { }
            }

            _catalog.Watermarks.RemoveAt(idx);
            if (_catalog.ActiveWatermarkId == watermarkId)
            {
                _catalog.ActiveWatermarkId = _catalog.Watermarks.Count > 0
                    ? _catalog.Watermarks[Math.Min(idx, _catalog.Watermarks.Count - 1)].Id
                    : null;
            }
            SaveToDiskLocked();
            return true;
        }
    }

    public PositionPresetModel? SavePreset(string watermarkId, PositionPresetModel preset)
    {
        lock (_lock)
        {
            var wm = _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
            if (wm == null) return null;

            string pid = string.IsNullOrWhiteSpace(preset.Id) ? Guid.NewGuid().ToString().ToUpperInvariant() : preset.Id;
            string name = string.IsNullOrWhiteSpace(preset.Name) ? "位置预设" : preset.Name.Trim();

            var clean = new PositionPresetModel
            {
                Id = pid,
                Name = name,
                Mode = preset.Mode == "custom" ? "custom" : "anchor",
                Anchor = string.IsNullOrWhiteSpace(preset.Anchor) ? "bottomRight" : preset.Anchor,
                MarginRatio = preset.MarginRatio,
                CenterXNorm = preset.CenterXNorm,
                CenterYNorm = preset.CenterYNorm,
                Scale = preset.Scale,
                Opacity = preset.Opacity
            };

            int existing = wm.Presets.FindIndex(p => p.Id == pid);
            if (existing >= 0) wm.Presets[existing] = clean;
            else wm.Presets.Add(clean);

            wm.LastUsedPresetId = pid;
            SaveToDiskLocked();
            return clean;
        }
    }

    public bool RenamePreset(string watermarkId, string presetId, string newName)
    {
        string trimmed = (newName ?? "").Trim();
        if (string.IsNullOrEmpty(trimmed)) return false;

        lock (_lock)
        {
            var wm = _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
            var preset = wm?.Presets.FirstOrDefault(p => p.Id == presetId);
            if (preset == null) return false;
            preset.Name = trimmed;
            SaveToDiskLocked();
            return true;
        }
    }

    public bool DeletePreset(string watermarkId, string presetId)
    {
        lock (_lock)
        {
            var wm = _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
            if (wm == null) return false;
            int idx = wm.Presets.FindIndex(p => p.Id == presetId);
            if (idx < 0) return false;
            wm.Presets.RemoveAt(idx);
            if (wm.LastUsedPresetId == presetId) wm.LastUsedPresetId = null;
            SaveToDiskLocked();
            return true;
        }
    }

    public bool SetLastUsedPreset(string watermarkId, string? presetId)
    {
        lock (_lock)
        {
            var wm = _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
            if (wm == null) return false;
            wm.LastUsedPresetId = string.IsNullOrEmpty(presetId) ? null : presetId;
            SaveToDiskLocked();
            return true;
        }
    }

    public string? GetFilePathForWatermarkId(string watermarkId)
    {
        lock (_lock)
        {
            var wm = _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
            if (wm == null || string.IsNullOrEmpty(wm.StoredFileName)) return null;
            return Path.Combine(_watermarksDir, wm.StoredFileName);
        }
    }

    public string? GetActiveWatermarkFilePath()
    {
        string? activeId = ActiveWatermarkId;
        return string.IsNullOrEmpty(activeId) ? null : GetFilePathForWatermarkId(activeId);
    }

    public WatermarkEntryModel? GetEntry(string watermarkId)
    {
        lock (_lock) return _catalog.Watermarks.FirstOrDefault(w => w.Id == watermarkId);
    }

    public object GetSerializedState()
    {
        lock (_lock)
        {
            return new
            {
                activeWatermarkId = _catalog.ActiveWatermarkId,
                watermarks = _catalog.Watermarks.ToList()
            };
        }
    }
}
