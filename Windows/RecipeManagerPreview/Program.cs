using Microsoft.Win32;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace FujifilmRecipeManager.WindowsPreview;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        var app = new Application();
        var window = new PreviewWindow();
        if (args.Length == 1) window.LoadLibrary(args[0]);
        app.Run(window);
    }
}

internal sealed class PreviewWindow : Window
{
    private readonly TextBox search = new() { Margin = new Thickness(0, 6, 0, 12), Padding = new Thickness(8) };
    private readonly ListBox results = new() { DisplayMemberPath = "Name", BorderThickness = new Thickness(0), FontSize = 16 };
    private readonly TextBlock heading = new() { FontSize = 25, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
    private readonly TextBlock metadata = new() { FontSize = 14, TextWrapping = TextWrapping.Wrap };
    private readonly TextBox detail = new() { IsReadOnly = true, TextWrapping = TextWrapping.Wrap, AcceptsReturn = true, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, BorderThickness = new Thickness(0), Padding = new Thickness(9), FontSize = 15 };
    private readonly TextBlock status = new() { Text = "Open an exported Recipe Manager JSON file. Nothing is written.", TextWrapping = TextWrapping.Wrap, Foreground = Brushes.White };
    private RecipeLibrary? library;

    private static SolidColorBrush Brush(string hex) => (SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;

    internal PreviewWindow()
    {
        Title = "Fujifilm Recipe Manager — Windows preview";
        Width = 1024; Height = 700; MinWidth = 650; MinHeight = 450;
        Background = Brush("#F2F7F6");
        Foreground = Brush("#133C39");
        FontFamily = new FontFamily("Segoe UI");

        var outer = new DockPanel { LastChildFill = true };
        var header = new Border { Padding = new Thickness(20, 16, 20, 16), Background = Brush("#08E8DE") };
        var headerStack = new StackPanel();
        headerStack.Children.Add(new TextBlock { Text = "FUJIFILM RECIPE MANAGER", FontSize = 24, FontWeight = FontWeights.Bold, Foreground = Brush("#035955") });
        headerStack.Children.Add(new TextBlock { Text = "WINDOWS  •  OFFLINE, READ-ONLY PREVIEW", FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Brush("#035955") });
        header.Child = headerStack;
        DockPanel.SetDock(header, Dock.Top); outer.Children.Add(header);
        var foot = new Border { Background = Brush("#035955"), Padding = new Thickness(16, 10, 16, 10), Child = status };
        DockPanel.SetDock(foot, Dock.Bottom); outer.Children.Add(foot);
        var grid = new Grid { Margin = new Thickness(18) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star), MinWidth = 220 });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star), MinWidth = 320 });
        var left = new DockPanel { Margin = new Thickness(0, 0, 16, 0), LastChildFill = true };
        var tools = new StackPanel();
        var open = new Button { Content = "Open recipe library…", Padding = new Thickness(10), Background = Brush("#08E8DE"), Foreground = Brush("#035955"), FontWeight = FontWeights.SemiBold, HorizontalContentAlignment = HorizontalAlignment.Left };
        open.Click += (_, _) => {
            var picker = new OpenFileDialog { Filter = "Recipe JSON (*.json)|*.json", Multiselect = false, CheckFileExists = true };
            if (picker.ShowDialog(this) == true) LoadLibrary(picker.FileName);
        };
        tools.Children.Add(open);
        tools.Children.Add(new TextBlock { Text = "Search recipes", Margin = new Thickness(0, 14, 0, 0), Foreground = Brush("#49635F") });
        AutomationProperties.SetName(search, "Search recipes");
        tools.Children.Add(search);
        DockPanel.SetDock(tools, Dock.Top); left.Children.Add(tools);
        AutomationProperties.SetName(results, "Recipes");
        left.Children.Add(results);
        Grid.SetColumn(left, 0); grid.Children.Add(left);

        var right = new DockPanel { LastChildFill = true };
        var intro = new StackPanel { Margin = new Thickness(10, 8, 10, 12) };
        heading.Text = "Choose a recipe";
        metadata.Foreground = Brush("#49635F");
        intro.Children.Add(heading); intro.Children.Add(metadata);
        DockPanel.SetDock(intro, Dock.Top); right.Children.Add(intro);
        detail.Background = Brushes.White;
        detail.Foreground = Brush("#133C39");
        AutomationProperties.SetName(detail, "Recipe parameters and source fields");
        right.Children.Add(detail);
        var panel = new Border { Background = Brushes.White, BorderBrush = Brush("#BCD0CC"), BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8), Padding = new Thickness(11), Child = right };
        Grid.SetColumn(panel, 1); grid.Children.Add(panel);
        outer.Children.Add(grid); Content = outer;
        search.TextChanged += (_, _) => Refresh();
        results.SelectionChanged += (_, _) => ShowRecipe(results.SelectedItem as RecipeEntry);
    }

    internal void LoadLibrary(string path)
    {
        try {
            var next = RecipeLibrary.Read(path);
            library = next;
            search.Text = "";
            Refresh();
            status.Text = $"{Path.GetFileName(path)}  |  {next.Recipes.Count} recipes  |  schema {next.SchemaVersion}  |  read-only";
        }
        catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException or JsonException or ArgumentException)
        {
            status.Text = "Could not open document. Previous selection is unchanged. " + (e is JsonException ? "Malformed JSON." : e.Message);
        }
    }

    private void Refresh()
    {
        results.ItemsSource = library?.Search(search.Text).ToList();
        results.SelectedIndex = results.Items.Count > 0 ? 0 : -1;
        ShowRecipe(results.SelectedItem as RecipeEntry);
    }

    private void ShowRecipe(RecipeEntry? recipe)
    {
        heading.Text = recipe?.Name ?? "Choose a recipe";
        metadata.Text = recipe is null ? "" : (string.IsNullOrWhiteSpace(recipe.Author) ? "No author specified" : recipe.Author);
        if (recipe is null) { detail.Text = ""; return; }
        var sb = new StringBuilder();
        sb.AppendLine("CAMERA PARAMETERS");
        sb.AppendLine();
        foreach (var p in recipe.Parameters.EnumerateObject())
            sb.AppendLine(p.Name + ": " + (p.Value.ValueKind == JsonValueKind.String ? p.Value.GetString() : p.Value.GetRawText()));
        sb.AppendLine(); sb.AppendLine("SOURCE RECIPE  •  READ ONLY"); sb.AppendLine();
        sb.Append(recipe.Raw.GetRawText());
        detail.Text = sb.ToString();
    }
}
