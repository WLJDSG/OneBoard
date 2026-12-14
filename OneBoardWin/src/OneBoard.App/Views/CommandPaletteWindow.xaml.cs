using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using OneBoard.App.Modules.Launcher;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class CommandPaletteWindow : AcrylicFloatingWindow
{
    private readonly LauncherCommandService _launcher;

    public CommandPaletteWindow(LauncherCommandService launcher)
    {
        InitializeComponent();
        _launcher = launcher;
        Loaded += (_, _) =>
        {
            RefreshResults(string.Empty);
            QueryInput.Focus();
        };
        Deactivated += (_, _) => Close();
    }

    private void RefreshResults(string query)
    {
        var hits = _launcher.Query(query, limit: 10);
        ResultsList.ItemsSource = hits;
        if (hits.Count > 0)
        {
            ResultsList.SelectedIndex = 0;
        }
    }

    private void QueryInput_TextChanged(object sender, TextChangedEventArgs e) =>
        RefreshResults(QueryInput.Text);

    private void QueryInput_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Down && ResultsList.Items.Count > 0)
        {
            ResultsList.SelectedIndex = Math.Min(ResultsList.Items.Count - 1, ResultsList.SelectedIndex + 1);
            e.Handled = true;
        }
        else if (e.Key == Key.Up && ResultsList.Items.Count > 0)
        {
            ResultsList.SelectedIndex = Math.Max(0, ResultsList.SelectedIndex - 1);
            e.Handled = true;
        }
        else if (e.Key == Key.Enter)
        {
            ExecuteSelected();
            e.Handled = true;
        }
    }

    private void ResultsList_MouseDoubleClick(object sender, MouseButtonEventArgs e) =>
        ExecuteSelected();

    private void ExecuteSelected()
    {
        if (ResultsList.SelectedItem is LauncherSearchResult hit)
        {
            Close();
            _launcher.Execute(hit.Command.Id);
        }
    }
}
