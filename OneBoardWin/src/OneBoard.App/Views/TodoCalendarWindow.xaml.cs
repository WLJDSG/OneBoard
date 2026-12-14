using System.Windows;
using OneBoard.App.Modules.TodoCalendar;
using OneBoard.DesignSystem.Controls;

namespace OneBoard.App.Views;

public partial class TodoCalendarWindow : AcrylicFloatingWindow
{
    private readonly TodoCalendarService _service;

    public TodoCalendarWindow(TodoCalendarService service)
    {
        InitializeComponent();
        _service = service;
        Loaded += async (_, _) =>
        {
            var today = DateTime.Today;
            var lunar = _service.GetLunarDate(today);
            DateHeaderText.Text = $"公历 {today:yyyy-MM-dd} | 农历 {lunar.LunarYear}年{lunar.LunarMonth}月{lunar.LunarDay}日";
            await RefreshAsync();
        };
    }

    private async Task RefreshAsync() => TodosList.ItemsSource = await _service.ListTodosAsync();

    private async void AddTodo_Click(object sender, RoutedEventArgs e)
    {
        var title = NewTodoBox.Text.Trim();
        if (string.IsNullOrEmpty(title)) return;
        await _service.AddTodoAsync(title);
        NewTodoBox.Clear();
        await RefreshAsync();
    }
}
