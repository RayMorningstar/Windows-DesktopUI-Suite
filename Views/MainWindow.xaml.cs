using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using DesktopUI.Services;

namespace DesktopUI.Views;

public partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        SourceInitialized += (_, _) => DwmWindowService.ApplyDarkRoundedChrome(this);
    }

    private void TitleBar_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ChangedButton == MouseButton.Left)
        {
            DragMove();
        }
    }

    private void MinimizeButton_Click(object sender, RoutedEventArgs e)
        => WindowState = WindowState.Minimized;

    private void CloseButton_Click(object sender, RoutedEventArgs e)
        => Close();

    private void LogBox_TextChanged(object sender, TextChangedEventArgs e)
        => LogBox.ScrollToEnd();
}
