using System.Windows;
using System.Windows.Input;
using OneBoard.App.Modules.FileStaging;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class FileStagingDrawerWindow : AcrylicFloatingWindow
{
    private readonly FileStagingService _service;

    public FileStagingDrawerWindow(FileStagingService service)
    {
        InitializeComponent();
        _service = service;
        Loaded += (_, _) =>
        {
            SnapToConfiguredEdge();
            RefreshItems();
        };
    }

    private void SnapToConfiguredEdge()
    {
        var workArea = SystemParameters.WorkArea;
        Top = workArea.Top + Math.Max(24, (workArea.Height - Height) / 2);
        Left = _service.DockEdge == DrawerDockEdge.Left
            ? workArea.Left + 8
            : workArea.Right - Width - 8;
    }

    private void RefreshItems() => FilesList.ItemsSource = _service.Items;

    private void Window_DragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop)
            ? DragDropEffects.Copy
            : DragDropEffects.None;
        e.Handled = true;
    }

    private void Window_Drop(object sender, DragEventArgs e)
    {
        if (e.Data.GetDataPresent(DataFormats.FileDrop) &&
            e.Data.GetData(DataFormats.FileDrop) is string[] files)
        {
            _service.AddPaths(files);
            RefreshItems();
        }
    }

    private void FilesList_PreviewMouseMove(object sender, MouseEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed || _service.Items.Count == 0)
        {
            return;
        }

        var paths = _service.Items.Select(i => i.FullPath).ToArray();
        var data = new DataObject(DataFormats.FileDrop, paths);
        DragDrop.DoDragDrop(FilesList, data, DragDropEffects.Copy);
    }

    private void ToggleEdge_Click(object sender, RoutedEventArgs e)
    {
        _service.DockEdge = _service.DockEdge == DrawerDockEdge.Right
            ? DrawerDockEdge.Left
            : DrawerDockEdge.Right;
        SnapToConfiguredEdge();
    }

    private void CopyPaths_Click(object sender, RoutedEventArgs e)
    {
        if (_service.Items.Count > 0)
        {
            System.Windows.Clipboard.SetText(string.Join(Environment.NewLine, _service.Items.Select(i => i.FullPath)));
        }
    }

    private void Clear_Click(object sender, RoutedEventArgs e)
    {
        _service.Clear();
        RefreshItems();
    }
}
