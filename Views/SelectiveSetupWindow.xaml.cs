using System.Windows;
using System.Windows.Input;
using DesktopUI.Services;

namespace DesktopUI.Views;

public partial class SelectiveSetupWindow : Window
{
    public SelectiveSetupWindow()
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

    private void CancelButton_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = false;
        Close();
    }

    private void InstallButton_Click(object sender, RoutedEventArgs e)
    {
        DialogResult = true;
        Close();
    }
}
