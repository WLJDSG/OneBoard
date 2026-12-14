using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using OneBoard.App.Modules.Clipboard;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class ClipboardHistoryWindow : AcrylicFloatingWindow
{
    private readonly ClipboardHistoryService _service;

    public ClipboardHistoryWindow(ClipboardHistoryService service)
    {
        InitializeComponent();
        _service = service;
        Loaded += async (_, _) =>
        {
            await LoadItemsAsync(string.Empty);
            SearchBox.Focus();
        };
    }

    private async Task LoadItemsAsync(string query)
    {
        if (string.IsNullOrWhiteSpace(query))
        {
            HistoryList.ItemsSource = await _service.GetRecentAsync(50);
            return;
        }

        var hits = await _service.SearchAsync(query, 30);
        HistoryList.ItemsSource = hits
            .Select(h => new ClipboardItemRecord(h.Id, "text", 0, h.PreviewText, null, h.PreviewText.Length, h.SourceApp, false, 0, 0))
            .ToArray();
    }

    private async void SearchBox_TextChanged(object sender, TextChangedEventArgs e) =>
        await LoadItemsAsync(SearchBox.Text);

    private async void HistoryList_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (HistoryList.SelectedItem is ClipboardItemRecord record)
        {
            var full = await _service.ResolveFullTextAsync(record);
            if (!string.IsNullOrEmpty(full))
            {
                System.Windows.Clipboard.SetText(full);
            }

            Close();
        }
    }
}
