using System;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using WatermarkStudio;

namespace WatermarkStudio.Tests;

internal static class Program
{
    private static void Assert(bool condition, string message)
    {
        if (!condition) throw new Exception($"ASSERTION FAILED: {message}");
    }

    private static void WriteSolidJpeg(string path, int w, int h, byte r, byte g, byte b, ushort exifOrientation)
    {
        var wb = new WriteableBitmap(w, h, 96, 96, PixelFormats.Bgr32, null);
        byte[] pixels = new byte[w * h * 4];
        for (int i = 0; i < w * h; i++)
        {
            pixels[i * 4 + 0] = b;
            pixels[i * 4 + 1] = g;
            pixels[i * 4 + 2] = r;
            pixels[i * 4 + 3] = 255;
        }
        wb.WritePixels(new Int32Rect(0, 0, w, h), pixels, w * 4, 0);

        var meta = new BitmapMetadata("jpg");
        meta.SetQuery("/app1/ifd/{ushort=274}", exifOrientation);

        var enc = new JpegBitmapEncoder { QualityLevel = 95 };
        enc.Frames.Add(BitmapFrame.Create(wb, null, meta, null));
        using var fs = new FileStream(path, FileMode.Create, FileAccess.Write);
        enc.Save(fs);
    }

    private static void WritePhotoLikeJpeg(string path, int w, int h)
    {
        var wb = new WriteableBitmap(w, h, 96, 96, PixelFormats.Bgr32, null);
        byte[] pixels = new byte[w * h * 4];
        uint seed = 0x12345678u;
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                seed = seed * 1664525u + 1013904223u;
                int grain = (int)((seed >> 24) % 28) - 14;
                double nx = (double)x / w;
                double ny = (double)y / h;
                int r = (int)(128 + 90 * Math.Sin(nx * 28.0 + ny * 11.0) + 30 * Math.Cos(nx * 90.0) + grain);
                int g = (int)(128 + 80 * Math.Cos(ny * 22.0 - nx * 17.0) + 35 * Math.Sin(ny * 75.0) + grain);
                int b = (int)(128 + 85 * Math.Sin((nx + ny) * 35.0) + grain);
                int idx = (y * w + x) * 4;
                pixels[idx + 0] = (byte)Math.Clamp(b, 0, 255);
                pixels[idx + 1] = (byte)Math.Clamp(g, 0, 255);
                pixels[idx + 2] = (byte)Math.Clamp(r, 0, 255);
                pixels[idx + 3] = 255;
            }
        }
        wb.WritePixels(new Int32Rect(0, 0, w, h), pixels, w * 4, 0);

        var enc = new JpegBitmapEncoder { QualityLevel = 98 };
        enc.Frames.Add(BitmapFrame.Create(wb));
        using var fs = new FileStream(path, FileMode.Create, FileAccess.Write);
        enc.Save(fs);
    }

    private static void WriteTransparentPngWatermark(string path, int w, int h)
    {
        var wb = new WriteableBitmap(w, h, 96, 96, PixelFormats.Bgra32, null);
        byte[] pixels = new byte[w * h * 4];
        for (int y = 0; y < h; y++)
        {
            for (int x = 0; x < w; x++)
            {
                bool inCenter = x >= w * 0.25 && x < w * 0.75 && y >= h * 0.25 && y < h * 0.75;
                int idx = (y * w + x) * 4;
                if (inCenter)
                {
                    pixels[idx + 0] = 0;   // B
                    pixels[idx + 1] = 0;   // G
                    pixels[idx + 2] = 255; // R
                    pixels[idx + 3] = 255; // A
                }
            }
        }
        wb.WritePixels(new Int32Rect(0, 0, w, h), pixels, w * 4, 0);

        var enc = new PngBitmapEncoder();
        enc.Frames.Add(BitmapFrame.Create(wb));
        using var fs = new FileStream(path, FileMode.Create, FileAccess.Write);
        enc.Save(fs);
    }

    private static (byte r, byte g, byte b) SamplePixelTopLeft(string path, int x, int y)
    {
        var bmp = ImageEngine.LoadUprightBitmap(path, out _);
        Assert(bmp != null, "Failed to load image for pixel sampling");
        var conv = new FormatConvertedBitmap(bmp!, PixelFormats.Bgra32, null, 0);
        byte[] px = new byte[4];
        conv.CopyPixels(new Int32Rect(x, y, 1, 1), px, 4, 0);
        return (px[2], px[1], px[0]);
    }

    [STAThread]
    private static int Main()
    {
        string tmpDir = Path.Combine(Path.GetTempPath(), "WatermarkStudioWinTest_" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tmpDir);

        try
        {
            string landscapePath = Path.Combine(tmpDir, "landscape.jpg");
            string portraitExif6Path = Path.Combine(tmpDir, "portrait_exif6.jpg");
            string photoLikePath = Path.Combine(tmpDir, "photolike.jpg");
            string wmPath = Path.Combine(tmpDir, "wm.png");

            WriteSolidJpeg(landscapePath, 2400, 1600, 0, 50, 230, 1);
            WriteSolidJpeg(portraitExif6Path, 1800, 1200, 0, 50, 230, 6);
            WritePhotoLikeJpeg(photoLikePath, 2000, 1500);
            WriteTransparentPngWatermark(wmPath, 400, 200);

            // 1. MP math (45MP -> 24MP exact 6000x4000; 12MP never upscaled)
            Size mp24From45 = ImageEngine.ComputeTargetExportSizeForMegapixels(new Size(8256, 5504), 24.0);
            Assert((int)mp24From45.Width == 6000 && (int)mp24From45.Height == 4000, $"Expected 6000x4000, got {mp24From45}");
            Size mp24From12 = ImageEngine.ComputeTargetExportSizeForMegapixels(new Size(4000, 3000), 24.0);
            Assert((int)mp24From12.Width == 4000 && (int)mp24From12.Height == 3000, "12MP must not upscale");
            Console.WriteLine("[PASS] MP resolution cap math verified (8256x5504 -> 6000x4000 @24MP; 12MP never upscaled)");

            // 2. EXIF orientation 6 portrait size inspection
            Size sPort = ImageEngine.InspectImagePixelSize(portraitExif6Path);
            Assert((int)sPort.Width == 1200 && (int)sPort.Height == 1800, $"Expected 1200x1800, got {sPort}");
            Console.WriteLine("[PASS] EXIF orientation-aware pixel size inspection (portrait 1200x1800)");

            var wmBmp = ImageEngine.LoadUprightBitmap(wmPath, out _);
            Assert(wmBmp != null, "Watermark bitmap failed to load");

            var global = new GlobalWatermarkSettings
            {
                AnchorRow = 2,
                AnchorCol = 2,
                MarginRatio = 0.05,
                Scale = 0.20,
                Opacity = 1.0,
                HasCustomCenter = false
            };

            // 3. MP downscale + PNG transparency + bottom-right placement
            string outMpPath = Path.Combine(tmpDir, "out_1mp.jpg");
            var optMp = new ExportOptions { QualityTier = QualityTier.HighJpeg, MaxMegapixels = 1.0, OverwriteExisting = true };
            Assert(ImageEngine.RenderAndExport(landscapePath, outMpPath, wmBmp!, global, PlacementSpec.None, optMp, out long bytes1, out string? err1), err1 ?? "Export failed");
            Assert(bytes1 > 0, "Written bytes should be > 0");

            Size outMpSize = ImageEngine.InspectImagePixelSize(outMpPath);
            Assert((int)outMpSize.Width == 1225 && (int)outMpSize.Height == 816, $"Expected 1225x816, got {outMpSize}");

            Rect expectedRect = ImageEngine.ComputeWatermarkTopLeftRect(outMpSize, new Size(400, 200), global, PlacementSpec.None, out _);
            var (r1, _, b1) = SamplePixelTopLeft(outMpPath, (int)(expectedRect.X + expectedRect.Width / 2), (int)(expectedRect.Y + expectedRect.Height / 2));
            Assert(r1 > 200 && b1 < 40, $"Expected red watermark center, got R={r1}, B={b1}");
            var (r2, _, b2) = SamplePixelTopLeft(outMpPath, (int)(expectedRect.X + 3), (int)(expectedRect.Y + 3));
            Assert(b2 > 180 && r2 < 40, $"Expected transparent PNG border letting blue through, got R={r2}, B={b2}");
            Console.WriteLine("[PASS] MP downscaling (3.84MP -> 1.0MP), PNG alpha transparency, and bottom-right placement");

            // 4. Independent per-photo watermark size override
            var indepScale = new PlacementSpec { HasCustomPosition = false, Scale = 0.50, Opacity = -1.0 };
            Rect rGlobal = ImageEngine.ComputeWatermarkTopLeftRect(new Size(2400, 1600), new Size(400, 200), global, PlacementSpec.None, out _);
            Rect rIndep  = ImageEngine.ComputeWatermarkTopLeftRect(new Size(2400, 1600), new Size(400, 200), global, indepScale, out _);
            Assert(Math.Abs(rGlobal.Width - 320.0) < 0.5 && Math.Abs(rIndep.Width - 800.0) < 0.5, "Independent scale mismatch");
            Assert(Math.Abs(rGlobal.Right - 2320.0) < 0.5 && Math.Abs(rIndep.Right - 2320.0) < 0.5, "Anchor edge mismatch");
            Console.WriteLine("[PASS] Independent per-photo watermark size override decoupled from global size slider");

            // 5. Lightroom-style Target File Size (MB) binary search
            string outTargetPath = Path.Combine(tmpDir, "out_target_600kb.jpg");
            long targetLimit = 600 * 1024;
            var optTarget = new ExportOptions { QualityTier = QualityTier.HighJpeg, TargetFileSizeBytes = targetLimit, OverwriteExisting = true };
            Assert(ImageEngine.RenderAndExport(photoLikePath, outTargetPath, wmBmp!, global, PlacementSpec.None, optTarget, out long targetBytes, out string? err2), err2 ?? "Target export failed");
            Assert(targetBytes <= targetLimit && targetBytes >= 400 * 1024, $"Expected 400..600KB, got {targetBytes / 1024}KB");
            Console.WriteLine($"[PASS] Lightroom-style target file size encoder verified (target <= 600 KB, actual = {targetBytes / 1024} KB)");

            // 6. Smart Auto-Match JPG
            string outAutoPath = Path.Combine(tmpDir, "out_auto.jpg");
            long origBytes = new FileInfo(photoLikePath).Length;
            var optAuto = new ExportOptions { AutoMatchOriginalSize = true, OverwriteExisting = true };
            Assert(ImageEngine.RenderAndExport(photoLikePath, outAutoPath, wmBmp!, global, PlacementSpec.None, optAuto, out long autoBytes, out string? err3), err3 ?? "AutoMatch export failed");
            Assert(autoBytes > 0 && autoBytes <= (long)(origBytes * 1.06), $"AutoMatch exceeded budget: {autoBytes} vs {origBytes}");
            Console.WriteLine($"[PASS] Smart Auto-Match JPG verified (orig Q98 = {origBytes / 1024} KB -> auto-matched = {autoBytes / 1024} KB)");

            // 7. WatermarkLibrary & ExportPresetStore persistence
            string libDir = Path.Combine(tmpDir, "AppData");
            var lib = new WatermarkLibrary(libDir);
            var e1 = lib.ImportWatermark(wmPath, out bool existed1, out string? wmErr);
            Assert(e1 != null && !existed1, wmErr ?? "Import failed");
            var eDup = lib.ImportWatermark(wmPath, out bool existed2, out _);
            Assert(existed2 && eDup!.Id == e1!.Id, "SHA-256 dedup failed");
            Assert(lib.SavePreset(e1!.Id, new PositionPresetModel { Name = "右下角24%", Mode = "anchor", Anchor = "bottomRight", MarginRatio = 0.04, Scale = 0.24, Opacity = 0.85 }) != null, "Save preset failed");
            File.Delete(wmPath);
            var libReloaded = new WatermarkLibrary(libDir);
            Assert(libReloaded.GetEntry(e1.Id)!.Presets.Count == 1, "Reloaded presets count mismatch");
            Assert(File.Exists(libReloaded.GetFilePathForWatermarkId(e1.Id)), "Copied watermark missing after deleting source");

            var expStore = new ExportPresetStore(libDir, tmpDir);
            Assert(expStore.GetSnapshot().Count == 3, "Expected 3 built-in export presets (Dual L+S, Single L, Single S)");
            Console.WriteLine("[PASS] WatermarkLibrary & ExportPresetStore (3 built-in presets) persistence verified");

            Console.WriteLine("\nALL WINDOWS TESTS PASSED!");
            return 0;
        }
        finally
        {
            try { Directory.Delete(tmpDir, recursive: true); } catch { }
        }
    }
}
