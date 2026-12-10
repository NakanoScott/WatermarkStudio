using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace WatermarkStudio;

public class ExportPresetStore
{
    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };

    private readonly string _presetsFilePath;
    private readonly string _defaultOutputFolder;
    private List<JsonObject> _presets = new();

    public ExportPresetStore(string baseDirectory, string defaultOutputFolder)
    {
        Directory.CreateDirectory(baseDirectory);
        _presetsFilePath = Path.Combine(baseDirectory, "export_presets.json");
        _defaultOutputFolder = defaultOutputFolder;
        LoadFromDisk();
    }

    private JsonObject MakeVersionL() => new()
    {
        ["destinationMode"] = "newSubfolder",
        ["newSubfolderName"] = "水印导出",
        ["outputFolderPath"] = _defaultOutputFolder,
        ["filenameSuffix"] = "-WM L",
        ["overwriteExisting"] = false,
        ["mpPreset"] = "0",
        ["customMaxMP"] = 24,
        ["qualityMode"] = "autoMatch",
        ["targetSizeMB"] = 5,
        ["qualityTier"] = "highJPEG"
    };

    private JsonObject MakeVersionS() => new()
    {
        ["destinationMode"] = "newSubfolder",
        ["newSubfolderName"] = "水印导出",
        ["outputFolderPath"] = _defaultOutputFolder,
        ["filenameSuffix"] = "-WM S",
        ["overwriteExisting"] = false,
        ["mpPreset"] = "24",
        ["customMaxMP"] = 24,
        ["qualityMode"] = "targetSize",
        ["targetSizeMB"] = 4.5,
        ["qualityTier"] = "highJPEG"
    };

    public List<JsonObject> BuiltInDefaultPresets() => new()
    {
        new JsonObject
        {
            ["id"] = "default-dual-wm-l-s",
            ["name"] = "双版本默认 (L 原图 + S 24MP/4.5MB)",
            ["dualVersionEnabled"] = true,
            ["autoOpenOutputFolder"] = true,
            ["versionA"] = MakeVersionL(),
            ["versionB"] = MakeVersionS()
        },
        new JsonObject
        {
            ["id"] = "default-single-wm-l",
            ["name"] = "单版本 L (-WM L · 原分辨率自适应)",
            ["dualVersionEnabled"] = false,
            ["autoOpenOutputFolder"] = true,
            ["versionA"] = MakeVersionL(),
            ["versionB"] = MakeVersionS()
        },
        new JsonObject
        {
            ["id"] = "default-single-wm-s",
            ["name"] = "单版本 S (-WM S · 24MP不扩大 ≤4.5MB)",
            ["dualVersionEnabled"] = false,
            ["autoOpenOutputFolder"] = true,
            ["versionA"] = MakeVersionS(),
            ["versionB"] = MakeVersionS()
        }
    };

    private void LoadFromDisk()
    {
        _presets.Clear();
        if (File.Exists(_presetsFilePath))
        {
            try
            {
                string raw = File.ReadAllText(_presetsFilePath);
                if (JsonNode.Parse(raw) is JsonArray arr)
                {
                    foreach (JsonNode? item in arr)
                    {
                        if (item is JsonObject obj) _presets.Add((JsonObject)obj.DeepClone());
                    }
                }
            }
            catch { }
        }

        if (_presets.Count == 0)
        {
            _presets.AddRange(BuiltInDefaultPresets());
            SaveToDisk();
        }
    }

    private void SaveToDisk()
    {
        try
        {
            var arr = new JsonArray(_presets.Select(p => p.DeepClone()).ToArray());
            string tmp = _presetsFilePath + ".tmp";
            File.WriteAllText(tmp, arr.ToJsonString(JsonOpts));
            File.Move(tmp, _presetsFilePath, overwrite: true);
        }
        catch { }
    }

    public JsonArray GetSnapshot() => new(_presets.Select(p => p.DeepClone()).ToArray());

    public string SavePreset(JsonObject presetObj)
    {
        var clean = (JsonObject)presetObj.DeepClone();
        string id = clean["id"]?.GetValue<string>() ?? "";
        if (string.IsNullOrWhiteSpace(id))
        {
            id = Guid.NewGuid().ToString().ToUpperInvariant();
            clean["id"] = id;
        }
        string name = (clean["name"]?.GetValue<string>() ?? "").Trim();
        clean["name"] = string.IsNullOrEmpty(name) ? "自定义导出预设" : name;

        int existingIdx = _presets.FindIndex(p => p["id"]?.GetValue<string>() == id);
        if (existingIdx >= 0) _presets[existingIdx] = clean;
        else _presets.Add(clean);

        SaveToDisk();
        return id;
    }

    public bool RenamePreset(string id, string newName)
    {
        string trimmed = (newName ?? "").Trim();
        if (string.IsNullOrEmpty(trimmed)) return false;
        var item = _presets.FirstOrDefault(p => p["id"]?.GetValue<string>() == id);
        if (item == null) return false;
        item["name"] = trimmed;
        SaveToDisk();
        return true;
    }

    public bool DeletePreset(string id)
    {
        int idx = _presets.FindIndex(p => p["id"]?.GetValue<string>() == id);
        if (idx < 0) return false;
        _presets.RemoveAt(idx);
        SaveToDisk();
        return true;
    }

    public void RestoreDefaults()
    {
        var defaults = BuiltInDefaultPresets();
        for (int k = defaults.Count - 1; k >= 0; k--)
        {
            var def = defaults[k];
            string defId = def["id"]!.GetValue<string>();
            int idx = _presets.FindIndex(p => p["id"]?.GetValue<string>() == defId);
            if (idx >= 0) _presets[idx] = def;
            else _presets.Insert(0, def);
        }
        SaveToDisk();
    }
}
