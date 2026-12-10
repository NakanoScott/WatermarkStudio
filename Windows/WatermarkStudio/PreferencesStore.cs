using System.IO;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace WatermarkStudio;

public class PreferencesStore
{
    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };
    private readonly string _prefsFilePath;

    public JsonObject? GlobalSettings { get; private set; }
    public JsonObject? ExportSettings { get; private set; }

    public PreferencesStore(string baseDirectory)
    {
        Directory.CreateDirectory(baseDirectory);
        _prefsFilePath = Path.Combine(baseDirectory, "preferences.json");
        Load();
    }

    private void Load()
    {
        if (!File.Exists(_prefsFilePath)) return;
        try
        {
            string raw = File.ReadAllText(_prefsFilePath);
            if (JsonNode.Parse(raw) is JsonObject root)
            {
                if (root["globalSettings"] is JsonObject g) GlobalSettings = (JsonObject)g.DeepClone();
                if (root["exportSettings"] is JsonObject e) ExportSettings = (JsonObject)e.DeepClone();
            }
        }
        catch { }
    }

    public void Save(JsonObject? globalSettings, JsonObject? exportSettings)
    {
        if (globalSettings != null) GlobalSettings = (JsonObject)globalSettings.DeepClone();
        if (exportSettings != null) ExportSettings = (JsonObject)exportSettings.DeepClone();

        try
        {
            var root = new JsonObject();
            if (GlobalSettings != null) root["globalSettings"] = GlobalSettings.DeepClone();
            if (ExportSettings != null) root["exportSettings"] = ExportSettings.DeepClone();

            string tmp = _prefsFilePath + ".tmp";
            File.WriteAllText(tmp, root.ToJsonString(JsonOpts));
            File.Move(tmp, _prefsFilePath, overwrite: true);
        }
        catch { }
    }
}
