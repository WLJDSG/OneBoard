using System.Diagnostics;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage;

namespace OneBoard.Benchmarks.Ocr;

/// <summary>
/// Windows 原生零下载兜底引擎（WinRT Windows.Media.Ocr）基准适配器。
/// </summary>
public sealed class WinRtOcrAdapter : IOcrEngineAdapter
{
    public string EngineName => "WinRT-OCR";

    public bool IsAvailable(out string? unavailableReason)
    {
        if (!OperatingSystem.IsWindows())
        {
            unavailableReason = "WinRT OCR requires Windows 10/11.";
            return false;
        }

        var engine = OcrEngine.TryCreateFromUserProfileLanguages();
        if (engine is null)
        {
            unavailableReason = "No Windows OCR language pack installed in user profile.";
            return false;
        }

        unavailableReason = null;
        return true;
    }

    public async Task<(string Text, long PeakWorkingSetBytes)> RecognizeAsync(
        string imagePath,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();

        var engine = OcrEngine.TryCreateFromUserProfileLanguages()
            ?? throw new InvalidOperationException("WinRT OcrEngine is unavailable.");

        var file = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(imagePath));
        using var stream = await file.OpenAsync(FileAccessMode.Read);
        var decoder = await BitmapDecoder.CreateAsync(stream);
        using var softwareBitmap = await decoder.GetSoftwareBitmapAsync();

        var result = await engine.RecognizeAsync(softwareBitmap);
        using var process = Process.GetCurrentProcess();
        process.Refresh();

        return (result.Text ?? string.Empty, process.PeakWorkingSet64);
    }
}
