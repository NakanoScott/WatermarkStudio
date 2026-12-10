using System;
using System.Collections.Generic;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace WatermarkStudio;

public enum QualityTier
{
    LosslessPng = 0,
    UltraJpeg = 1,    // 98%
    HighJpeg = 2,     // 90%
    StandardJpeg = 3, // 82%
    CompactJpeg = 4   // 68%
}

public struct PlacementSpec
{
    public bool HasCustomPosition;
    public double CenterXNorm;
    public double CenterYNorm;
    /// <summary>&gt; 0 overrides global scale independently; &lt;= 0 inherits global scale</summary>
    public double Scale;
    /// <summary>&gt;= 0 overrides global opacity independently; &lt; 0 inherits global opacity</summary>
    public double Opacity;

    public static PlacementSpec None => new()
    {
        HasCustomPosition = false,
        CenterXNorm = 0.5,
        CenterYNorm = 0.5,
        Scale = -1.0,
        Opacity = -1.0
    };
}

public struct GlobalWatermarkSettings
{
    public int AnchorRow; // 0=top, 1=middle, 2=bottom
    public int AnchorCol; // 0=left, 1=center, 2=right
    public double MarginRatio;
    public double Scale;
    public double Opacity;
    public bool HasCustomCenter;
    public double CustomCenterXNorm;
    public double CustomCenterYNorm;
}

public struct ExportOptions
{
    public QualityTier QualityTier;
    public bool AutoMatchOriginalSize;
    public long TargetFileSizeBytes;
    public double MaxMegapixels;
    public bool OverwriteExisting;
}

public static class ImageEngine
{
    public static readonly HashSet<string> SupportedExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".jpg", ".jpeg", ".png", ".heic", ".heif", ".tif", ".tiff", ".webp", ".bmp"
    };

    public static bool IsSupportedImagePath(string path)
    {
        string ext = Path.GetExtension(path);
        return !string.IsNullOrEmpty(ext) && SupportedExtensions.Contains(ext);
    }

    public static void ParseAnchorName(string? anchorName, out int row, out int col)
    {
        row = 2;
        col = 2; // default bottomRight
        switch (anchorName)
        {
            case "topLeft":      row = 0; col = 0; break;
            case "topCenter":    row = 0; col = 1; break;
            case "topRight":     row = 0; col = 2; break;
            case "middleLeft":   row = 1; col = 0; break;
            case "center":       row = 1; col = 1; break;
            case "middleRight":  row = 1; col = 2; break;
            case "bottomLeft":   row = 2; col = 0; break;
            case "bottomCenter": row = 2; col = 1; break;
            case "bottomRight":  row = 2; col = 2; break;
        }
    }

    public static QualityTier ParseQualityTier(string? tierName) => tierName switch
    {
        "losslessPNG"  => QualityTier.LosslessPng,
        "ultraJPEG"    => QualityTier.UltraJpeg,
        "highJPEG"     => QualityTier.HighJpeg,
        "standardJPEG" => QualityTier.StandardJpeg,
        "compactJPEG"  => QualityTier.CompactJpeg,
        _              => QualityTier.HighJpeg
    };

    private static int JpegQualityForTier(QualityTier tier) => tier switch
    {
        QualityTier.LosslessPng  => 100,
        QualityTier.UltraJpeg    => 98,
        QualityTier.HighJpeg     => 90,
        QualityTier.StandardJpeg => 82,
        QualityTier.CompactJpeg  => 68,
        _                        => 90
    };

    private static string FileExtensionForExport(QualityTier tier, bool forceJpegOutput)
    {
        if (forceJpegOutput) return ".jpg";
        return tier == QualityTier.LosslessPng ? ".png" : ".jpg";
    }

    private static double Clamp(double v, double lo, double hi) => Math.Max(lo, Math.Min(hi, v));

    // ==================== EXIF ORIENTATION HELPERS ====================

    private static ushort ReadExifOrientation(BitmapFrame frame)
    {
        if (frame.Metadata is not BitmapMetadata meta) return 1;
        string[] queries = { "/app1/ifd/{ushort=274}", "/ifd/{ushort=274}", "System.Photo.Orientation" };
        foreach (string q in queries)
        {
            try
            {
                if (meta.ContainsQuery(q))
                {
                    object? val = meta.GetQuery(q);
                    if (val is ushort u && u >= 1 && u <= 8) return u;
                    if (val is int i && i >= 1 && i <= 8) return (ushort)i;
                }
            }
            catch
            {
                // Ignore unsupported metadata queries on PNG/WebP/BMP
            }
        }
        return 1;
    }

    private static BitmapSource ApplyExifOrientation(BitmapSource source, ushort orientation)
    {
        if (orientation <= 1 || orientation > 8) return source;

        Transform transform = orientation switch
        {
            2 => new ScaleTransform(-1, 1),
            3 => new RotateTransform(180),
            4 => new ScaleTransform(1, -1),
            5 => new TransformGroup { Children = { new RotateTransform(90), new ScaleTransform(-1, 1) } },
            6 => new RotateTransform(90),
            7 => new TransformGroup { Children = { new RotateTransform(270), new ScaleTransform(-1, 1) } },
            8 => new RotateTransform(270),
            _ => Transform.Identity
        };

        var tb = new TransformedBitmap(source, transform);
        tb.Freeze();
        return tb;
    }

    // ==================== INSPECTION & LOADING ====================

    public static Size InspectImagePixelSize(string filePath)
    {
        try
        {
            using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            var decoder = BitmapDecoder.Create(fs, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
            if (decoder.Frames.Count == 0) return Size.Empty;
            var frame = decoder.Frames[0];
            int w = frame.PixelWidth;
            int h = frame.PixelHeight;
            if (w <= 0 || h <= 0) return Size.Empty;

            ushort ori = ReadExifOrientation(frame);
            return (ori >= 5 && ori <= 8) ? new Size(h, w) : new Size(w, h);
        }
        catch
        {
            return Size.Empty;
        }
    }

    public static BitmapSource? LoadUprightBitmap(string filePath, out BitmapMetadata? originalMetadata)
    {
        originalMetadata = null;
        try
        {
            using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            var decoder = BitmapDecoder.Create(fs, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            if (decoder.Frames.Count == 0) return null;
            var frame = decoder.Frames[0];
            ushort ori = ReadExifOrientation(frame);
            if (frame.Metadata is BitmapMetadata meta)
            {
                try { originalMetadata = meta.Clone() as BitmapMetadata; } catch { }
            }
            BitmapSource upright = ApplyExifOrientation(frame, ori);
            if (upright.CanFreeze && !upright.IsFrozen) upright.Freeze();
            return upright;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>Must be called on an STA thread (or WPF dispatcher/STA worker).</summary>
    public static byte[]? GenerateThumbnailJpegBytes(string filePath, int maxPixelSize, int jpegQuality)
    {
        try
        {
            BitmapSource? upright = LoadUprightBitmap(filePath, out _);
            if (upright == null) return null;

            int w = upright.PixelWidth;
            int h = upright.PixelHeight;
            int longEdge = Math.Max(w, h);

            BitmapSource finalSrc = upright;
            if (longEdge > maxPixelSize && maxPixelSize > 0)
            {
                double scale = (double)maxPixelSize / longEdge;
                int tw = Math.Max(1, (int)Math.Round(w * scale));
                int th = Math.Max(1, (int)Math.Round(h * scale));

                var visual = new DrawingVisual();
                RenderOptions.SetBitmapScalingMode(visual, BitmapScalingMode.Fant);
                using (DrawingContext dc = visual.RenderOpen())
                {
                    dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, tw, th));
                    dc.DrawImage(upright, new Rect(0, 0, tw, th));
                }
                var rtb = new RenderTargetBitmap(tw, th, 96, 96, PixelFormats.Pbgra32);
                rtb.Render(visual);
                rtb.Freeze();
                finalSrc = rtb;
            }

            var encoder = new JpegBitmapEncoder { QualityLevel = Math.Clamp(jpegQuality, 10, 100) };
            encoder.Frames.Add(BitmapFrame.Create(finalSrc));
            using var ms = new MemoryStream();
            encoder.Save(ms);
            return ms.ToArray();
        }
        catch
        {
            return null;
        }
    }

    // ==================== MATH (EXACT PARITY WITH macOS ImageEngine.m & UI/app.js) ====================

    public static Size ComputeTargetExportSizeForMegapixels(Size originalSize, double maxMegapixels)
    {
        if (originalSize.Width <= 0 || originalSize.Height <= 0) return originalSize;
        double origW = Math.Round(originalSize.Width);
        double origH = Math.Round(originalSize.Height);
        if (maxMegapixels <= 0.0 || double.IsNaN(maxMegapixels) || double.IsInfinity(maxMegapixels))
        {
            return new Size(origW, origH);
        }

        double maxPixels = maxMegapixels * 1_000_000.0;
        double origPixels = origW * origH;
        // Never upscale photos already within the MP cap
        if (origPixels <= maxPixels)
        {
            return new Size(origW, origH);
        }

        double ratio = Math.Sqrt(maxPixels / origPixels);
        double newW = Math.Max(1.0, Math.Round(origW * ratio));
        double newH = Math.Max(1.0, Math.Round(origH * ratio));
        return new Size(newW, newH);
    }

    public static Rect ComputeWatermarkTopLeftRect(
        Size imageSize,
        Size watermarkSize,
        GlobalWatermarkSettings globalSettings,
        PlacementSpec overrideSpec,
        out double effectiveOpacity)
    {
        if (imageSize.Width <= 0 || imageSize.Height <= 0 ||
            watermarkSize.Width <= 0 || watermarkSize.Height <= 0)
        {
            effectiveOpacity = globalSettings.Opacity;
            return Rect.Empty;
        }

        double effScale = (overrideSpec.Scale > 0.0) ? overrideSpec.Scale : globalSettings.Scale;
        effScale = Clamp(effScale, 0.02, 1.5);

        effectiveOpacity = (overrideSpec.Opacity >= 0.0) ? overrideSpec.Opacity : globalSettings.Opacity;
        effectiveOpacity = Clamp(effectiveOpacity, 0.0, 1.0);

        double shortEdge = Math.Min(imageSize.Width, imageSize.Height);
        double wmW = Math.Max(1.0, shortEdge * effScale);
        double wmH = Math.Max(1.0, wmW * (watermarkSize.Height / watermarkSize.Width));

        double centerXNorm;
        double centerYNorm;

        if (overrideSpec.HasCustomPosition)
        {
            centerXNorm = overrideSpec.CenterXNorm;
            centerYNorm = overrideSpec.CenterYNorm;
        }
        else if (globalSettings.HasCustomCenter)
        {
            centerXNorm = globalSettings.CustomCenterXNorm;
            centerYNorm = globalSettings.CustomCenterYNorm;
        }
        else
        {
            double margin = shortEdge * Clamp(globalSettings.MarginRatio, 0.0, 0.35);
            double originX = globalSettings.AnchorCol switch
            {
                0 => margin,
                1 => (imageSize.Width - wmW) / 2.0,
                _ => imageSize.Width - margin - wmW
            };
            double originY = globalSettings.AnchorRow switch
            {
                0 => margin,
                1 => (imageSize.Height - wmH) / 2.0,
                _ => imageSize.Height - margin - wmH
            };

            centerXNorm = (originX + wmW / 2.0) / imageSize.Width;
            centerYNorm = (originY + wmH / 2.0) / imageSize.Height;
        }

        double cx = centerXNorm * imageSize.Width;
        double cy = centerYNorm * imageSize.Height;
        return new Rect(cx - wmW / 2.0, cy - wmH / 2.0, wmW, wmH);
    }

    public static string ResolveOutputFilePath(
        string sourcePath,
        string outputFolderPath,
        string filenameSuffix,
        QualityTier qualityTier,
        bool forceJpegOutput,
        bool overwriteExisting)
    {
        string baseName = Path.GetFileNameWithoutExtension(sourcePath);
        string suffix = filenameSuffix ?? "";
        string ext = FileExtensionForExport(qualityTier, forceJpegOutput);
        string initialPath = Path.Combine(outputFolderPath, $"{baseName}{suffix}{ext}");

        if (overwriteExisting || !File.Exists(initialPath))
        {
            return initialPath;
        }

        for (int i = 1; i < 10000; i++)
        {
            string candidate = Path.Combine(outputFolderPath, $"{baseName}{suffix}_{i}{ext}");
            if (!File.Exists(candidate))
            {
                return candidate;
            }
        }
        return initialPath;
    }

    // ==================== ENCODING (TARGET-MB BINARY SEARCH + SMART AUTO-MATCH) ====================

    private static BitmapMetadata? BuildCleanedJpegMetadata(BitmapMetadata? srcMeta)
    {
        if (srcMeta == null) return null;
        try
        {
            // Only copy compatible JPEG metadata and force upright Orientation = 1
            if (srcMeta.Format != "jpg") return null;
            var cloned = srcMeta.Clone() as BitmapMetadata;
            if (cloned == null) return null;
            try { cloned.SetQuery("/app1/ifd/{ushort=274}", (ushort)1); } catch { }
            return cloned;
        }
        catch
        {
            return null;
        }
    }

    private static byte[] EncodeJpegBytes(BitmapSource image, BitmapMetadata? jpegMeta, int quality)
    {
        int q = Math.Clamp(quality, 5, 100);
        var encoder = new JpegBitmapEncoder { QualityLevel = q };
        BitmapFrame frame = jpegMeta != null
            ? BitmapFrame.Create(image, null, jpegMeta, null)
            : BitmapFrame.Create(image);
        encoder.Frames.Add(frame);
        using var ms = new MemoryStream();
        encoder.Save(ms);
        return ms.ToArray();
    }

    private static byte[] EncodePngBytes(BitmapSource image)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(image));
        using var ms = new MemoryStream();
        encoder.Save(ms);
        return ms.ToArray();
    }

    private static byte[] EncodeJpegToTargetBytes(BitmapSource image, BitmapMetadata? jpegMeta, long targetBytes)
    {
        byte[] highData = EncodeJpegBytes(image, jpegMeta, 96);
        if (highData.Length <= targetBytes) return highData;

        int lo = 12;
        int hi = 96;
        byte[]? bestFit = null;

        while (lo <= hi)
        {
            int mid = (lo + hi) / 2;
            byte[] trial = EncodeJpegBytes(image, jpegMeta, mid);
            if (trial.Length <= targetBytes)
            {
                bestFit = trial;
                lo = mid + 1;
            }
            else
            {
                hi = mid - 1;
            }
        }

        if (bestFit != null) return bestFit;
        return EncodeJpegBytes(image, jpegMeta, 5);
    }

    private static byte[] EncodeJpegSmartAutoMatch(
        BitmapSource image,
        BitmapMetadata? jpegMeta,
        string sourcePath,
        Size origSize,
        Size targetSize)
    {
        string ext = Path.GetExtension(sourcePath).ToLowerInvariant();
        bool sourceIsJpeg = ext is ".jpg" or ".jpeg";
        if (!sourceIsJpeg)
        {
            return EncodeJpegBytes(image, jpegMeta, 90);
        }

        long origFileBytes = 0;
        try { origFileBytes = new FileInfo(sourcePath).Length; } catch { }
        if (origFileBytes <= 0)
        {
            return EncodeJpegBytes(image, jpegMeta, 90);
        }

        double origPixels = Math.Max(1.0, origSize.Width * origSize.Height);
        double targetPixels = Math.Max(1.0, targetSize.Width * targetSize.Height);
        double pixelRatio = Math.Min(1.0, targetPixels / origPixels);
        long smartBudget = (long)Math.Max(32768.0, Math.Round(origFileBytes * pixelRatio * 1.05));

        byte[] q90 = EncodeJpegBytes(image, jpegMeta, 90);
        if (q90.Length <= smartBudget)
        {
            if (q90.Length < smartBudget * 0.78)
            {
                byte[] q92 = EncodeJpegBytes(image, jpegMeta, 92);
                if (q92.Length <= smartBudget) return q92;
            }
            return q90;
        }

        // Binary search in [78, 90] to stay near original JPEG bitrate without losing visual quality
        int lo = 78;
        int hi = 90;
        byte[]? bestFit = null;
        while (lo <= hi)
        {
            int mid = (lo + hi) / 2;
            byte[] trial = EncodeJpegBytes(image, jpegMeta, mid);
            if (trial.Length <= smartBudget)
            {
                bestFit = trial;
                lo = mid + 1;
            }
            else
            {
                hi = mid - 1;
            }
        }

        return bestFit ?? EncodeJpegBytes(image, jpegMeta, 78);
    }

    // ==================== FULL-RES COMPOSITING & EXPORT (CALL ON STA THREAD) ====================

    public static bool RenderAndExport(
        string sourcePath,
        string destinationPath,
        BitmapSource watermarkBitmap,
        GlobalWatermarkSettings globalSettings,
        PlacementSpec overrideSpec,
        ExportOptions exportOptions,
        out long writtenBytes,
        out string? errorMessage)
    {
        writtenBytes = 0;
        errorMessage = null;

        try
        {
            BitmapSource? uprightBase = LoadUprightBitmap(sourcePath, out BitmapMetadata? srcMeta);
            if (uprightBase == null)
            {
                errorMessage = $"无法读取图片：{Path.GetFileName(sourcePath)}";
                return false;
            }

            var origSize = new Size(uprightBase.PixelWidth, uprightBase.PixelHeight);
            Size targetSize = ComputeTargetExportSizeForMegapixels(origSize, exportOptions.MaxMegapixels);
            int targetW = Math.Max(1, (int)targetSize.Width);
            int targetH = Math.Max(1, (int)targetSize.Height);

            bool isAutoMatch = exportOptions.AutoMatchOriginalSize;
            bool isTargetSize = !isAutoMatch && exportOptions.TargetFileSizeBytes > 0;
            bool isPng = !isAutoMatch && !isTargetSize && exportOptions.QualityTier == QualityTier.LosslessPng;

            var wmSize = new Size(watermarkBitmap.PixelWidth, watermarkBitmap.PixelHeight);
            Rect wmRect = ComputeWatermarkTopLeftRect(
                new Size(targetW, targetH),
                wmSize,
                globalSettings,
                overrideSpec,
                out double effOpacity);

            // WPF DrawingVisual coordinates are top-left origin — matches UI/app.js 1:1!
            var visual = new DrawingVisual();
            RenderOptions.SetBitmapScalingMode(visual, BitmapScalingMode.Fant);
            using (DrawingContext dc = visual.RenderOpen())
            {
                if (!isPng)
                {
                    dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, targetW, targetH));
                }
                dc.DrawImage(uprightBase, new Rect(0, 0, targetW, targetH));

                if (!wmRect.IsEmpty && effOpacity > 0)
                {
                    dc.PushOpacity(effOpacity);
                    dc.DrawImage(watermarkBitmap, wmRect);
                    dc.Pop();
                }
            }

            var rtb = new RenderTargetBitmap(targetW, targetH, 96, 96, PixelFormats.Pbgra32);
            rtb.Render(visual);
            rtb.Freeze();

            byte[] encoded;
            if (isPng)
            {
                encoded = EncodePngBytes(rtb);
            }
            else
            {
                BitmapMetadata? cleanMeta = BuildCleanedJpegMetadata(srcMeta);
                if (isAutoMatch)
                {
                    encoded = EncodeJpegSmartAutoMatch(rtb, cleanMeta, sourcePath, origSize, targetSize);
                }
                else if (isTargetSize)
                {
                    encoded = EncodeJpegToTargetBytes(rtb, cleanMeta, exportOptions.TargetFileSizeBytes);
                }
                else
                {
                    encoded = EncodeJpegBytes(rtb, cleanMeta, JpegQualityForTier(exportOptions.QualityTier));
                }
            }

            string? destDir = Path.GetDirectoryName(destinationPath);
            if (!string.IsNullOrEmpty(destDir))
            {
                Directory.CreateDirectory(destDir);
            }

            // Atomic-style write via temp file
            string tempPath = destinationPath + ".tmp";
            File.WriteAllBytes(tempPath, encoded);
            File.Move(tempPath, destinationPath, overwrite: true);

            writtenBytes = encoded.Length;
            return true;
        }
        catch (Exception ex)
        {
            errorMessage = $"{Path.GetFileName(sourcePath)}：{ex.Message}";
            return false;
        }
    }
}
