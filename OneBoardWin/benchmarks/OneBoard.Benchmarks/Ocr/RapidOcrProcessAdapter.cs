using System.Diagnostics;

namespace OneBoard.Benchmarks.Ocr;

/// <summary>
/// 独立子进程 RapidOCR (PaddleOCR v4 ONNX) 基准适配器骨架。
/// 通过环境变量 ONEBOARD_RAPIDOCR_EXE 或 --rapidocr-exe 指定独立推理可执行文件，
/// 在 Phase 0 实测对比中同步采集子进程峰值工作集，退出即 100% 释放内存。
/// </summary>
public sealed class RapidOcrProcessAdapter : IOcrEngineAdapter
{
    private readonly string? _executablePath;
    private readonly TimeSpan _timeout;

    public RapidOcrProcessAdapter(string? executablePath, TimeSpan? timeout = null)
    {
        _executablePath = executablePath;
        _timeout = timeout ?? TimeSpan.FromSeconds(30);
    }

    public string EngineName => "RapidOCR-IsolatedProcess";

    public bool IsAvailable(out string? unavailableReason)
    {
        if (string.IsNullOrWhiteSpace(_executablePath) || !File.Exists(_executablePath))
        {
            unavailableReason =
                "RapidOCR worker executable not configured. Pass --rapidocr-exe <path> or set ONEBOARD_RAPIDOCR_EXE.";
            return false;
        }

        unavailableReason = null;
        return true;
    }

    public async Task<(string Text, long PeakWorkingSetBytes)> RecognizeAsync(
        string imagePath,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(_executablePath) || !File.Exists(_executablePath))
        {
            throw new FileNotFoundException("RapidOCR worker executable not found.", _executablePath);
        }

        var psi = new ProcessStartInfo
        {
            FileName = _executablePath,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        psi.ArgumentList.Add(Path.GetFullPath(imagePath));

        using var process = Process.Start(psi)
            ?? throw new InvalidOperationException("Failed to start RapidOCR worker process.");

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeoutCts.CancelAfter(_timeout);

        long peakWorkingSet = 0;
        var stdoutTask = process.StandardOutput.ReadToEndAsync(timeoutCts.Token);
        var stderrTask = process.StandardError.ReadToEndAsync(timeoutCts.Token);

        while (!process.HasExited)
        {
            try
            {
                process.Refresh();
                peakWorkingSet = Math.Max(peakWorkingSet, process.PeakWorkingSet64);
            }
            catch (InvalidOperationException)
            {
                break;
            }

            await Task.Delay(25, timeoutCts.Token);
        }

        await process.WaitForExitAsync(timeoutCts.Token);
        var stdout = await stdoutTask;
        var stderr = await stderrTask;

        if (process.ExitCode != 0)
        {
            throw new InvalidOperationException(
                $"RapidOCR worker exited with code {process.ExitCode}: {stderr.Trim()}");
        }

        return (stdout.Trim(), peakWorkingSet);
    }
}
