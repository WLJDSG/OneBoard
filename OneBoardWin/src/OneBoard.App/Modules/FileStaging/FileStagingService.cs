using System.IO;

namespace OneBoard.App.Modules.FileStaging;

/// <summary>Windows 端文件暂存停靠边：严格仅允许屏幕左/右边缘磁吸抽屉，禁止顶部刘海灵动岛形态。</summary>
public enum DrawerDockEdge
{
    Left,
    Right
}

public sealed record StagedFileEntry(
    string FullPath,
    string FileName,
    long ByteSize,
    bool IsDirectory,
    DateTimeOffset StagedAtUtc);

/// <summary>文件暂存磁吸抽屉核心服务（`lazy` 级，关闭抽屉释放视图）。</summary>
public sealed class FileStagingService
{
    public const int MaxStagedItems = 128;

    private readonly object _sync = new();
    private readonly List<StagedFileEntry> _items = new();

    public DrawerDockEdge DockEdge { get; set; } = DrawerDockEdge.Right;

    public IReadOnlyList<StagedFileEntry> Items
    {
        get
        {
            lock (_sync)
            {
                return _items.ToArray();
            }
        }
    }

    public int AddPaths(IEnumerable<string> paths)
    {
        int added = 0;
        lock (_sync)
        {
            foreach (var raw in paths)
            {
                if (_items.Count >= MaxStagedItems || string.IsNullOrWhiteSpace(raw))
                {
                    continue;
                }

                var full = Path.GetFullPath(raw.Trim());
                if (_items.Any(i => string.Equals(i.FullPath, full, StringComparison.OrdinalIgnoreCase)))
                {
                    continue;
                }

                bool isDir = Directory.Exists(full);
                long size = 0;
                if (!isDir && File.Exists(full))
                {
                    size = new FileInfo(full).Length;
                }

                var name = Path.GetFileName(full);
                if (string.IsNullOrEmpty(name))
                {
                    name = full;
                }

                _items.Add(new StagedFileEntry(full, name, size, isDir, DateTimeOffset.UtcNow));
                added++;
            }
        }

        return added;
    }

    public bool RemovePath(string fullPath)
    {
        lock (_sync)
        {
            var idx = _items.FindIndex(i => string.Equals(i.FullPath, fullPath, StringComparison.OrdinalIgnoreCase));
            if (idx < 0)
            {
                return false;
            }

            _items.RemoveAt(idx);
            return true;
        }
    }

    public void Clear()
    {
        lock (_sync)
        {
            _items.Clear();
        }
    }

    /// <summary>将暂存的普通文件批量复制到目标目录（避免覆盖冲突时自动追加序号）。</summary>
    public int CollectFilesToDirectory(string targetDirectory)
    {
        Directory.CreateDirectory(targetDirectory);
        int copied = 0;
        foreach (var entry in Items)
        {
            if (entry.IsDirectory || !File.Exists(entry.FullPath))
            {
                continue;
            }

            var dest = Path.Combine(targetDirectory, entry.FileName);
            int suffix = 1;
            while (File.Exists(dest))
            {
                var stem = Path.GetFileNameWithoutExtension(entry.FileName);
                var ext = Path.GetExtension(entry.FileName);
                dest = Path.Combine(targetDirectory, $"{stem}_{suffix++}{ext}");
            }

            File.Copy(entry.FullPath, dest, overwrite: false);
            copied++;
        }

        return copied;
    }
}
