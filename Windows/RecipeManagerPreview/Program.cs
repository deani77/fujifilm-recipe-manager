using Microsoft.Win32;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Ellipse = System.Windows.Shapes.Ellipse;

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
    private static SolidColorBrush ColorBrush(string value) =>
        (SolidColorBrush)new BrushConverter().ConvertFromString(value)!;
    private static Brush Canvas => SystemParameters.HighContrast ? SystemColors.WindowBrush : ColorBrush(SharedPresentation.canvas);
    private static Brush Surface => SystemParameters.HighContrast ? SystemColors.WindowBrush : ColorBrush(SharedPresentation.panel);
    private static Brush Ink => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(SharedPresentation.text);
    private static Brush Muted => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(SharedPresentation.muted);
    private static Brush Stroke => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(SharedPresentation.border);
    private static Brush Teal => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(SharedPresentation.teal);
    private static Brush Aqua => SystemParameters.HighContrast ? SystemColors.WindowBrush : ColorBrush(SharedPresentation.aqua);
    private readonly TextBox search = new() { Padding = new Thickness(10, 8, 10, 8), FontSize = 13, MinHeight = 36 };
    private readonly ListBox results = new() { BorderThickness = new Thickness(0), Background = Brushes.Transparent, HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly TextBlock count = new();
    private readonly TextBlock status = new() { TextWrapping = TextWrapping.Wrap };
    private readonly TextBlock sample = new() { Text = "DEMO DATA", Visibility = Visibility.Collapsed };
    private readonly StackPanel detail = new();
    private readonly ScrollViewer detailScroll;
    private RecipeLibrary? library;

    private static TextBlock Text(string text, double size=14, Brush? foreground=null, bool strong=false) => new()
    {
        Text = text, FontSize = size, Foreground = foreground ?? Ink,
        FontWeight = strong ? FontWeights.SemiBold : FontWeights.Normal, TextWrapping = TextWrapping.Wrap
    };
    private static Border Card(UIElement child, Thickness padding, Brush? bg=null, double radius=14) => new()
    {
        Child=child, Padding=padding, Background=bg ?? Surface, BorderBrush=Stroke,
        BorderThickness=new Thickness(1), CornerRadius=new CornerRadius(radius)
    };
    private static BitmapImage AppArtwork() => new(new Uri("pack://application:,,,/Assets/AppIcon.png"));
    private static Button Action(string caption)
    {
        var b = new Button { Content=caption, Padding=new Thickness(17, 9, 17, 9), FontSize=13, FontWeight=FontWeights.SemiBold, MinHeight=36 };
        if (!SystemParameters.HighContrast)
        {
            b.Background=ColorBrush(SharedPresentation.turquoise);
            b.Foreground=ColorBrush(SharedPresentation.teal);
            b.BorderBrush=ColorBrush(SharedPresentation.teal);
            b.Template=(ControlTemplate)XamlReader.Parse("""
                <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
                  <Border x:Name="body" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="body" Property="Background" Value="#82CFCB"/></Trigger>
                    <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="body" Property="BorderBrush" Value="#F208B8"/><Setter TargetName="body" Property="BorderThickness" Value="2"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="body" Property="Opacity" Value="0.8"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
                """);
        }
        return b;
    }
    internal PreviewWindow()
    {
        Title = "Fujifilm Recipe Manager · Windows preview";
        Icon = AppArtwork(); Width = 1160; Height = 800; MinWidth=890; MinHeight=600;
        Background=Canvas; Foreground=Ink; FontFamily = new FontFamily("Segoe UI");
        UseLayoutRounding=true; SnapsToDevicePixels=true; WindowStartupLocation=WindowStartupLocation.CenterScreen;
        var outer=new DockPanel();
        var header=new Grid { Margin=new Thickness(22,14,22,14) };
        header.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        header.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star)});
        header.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        var icon=new Image { Source=AppArtwork(), Width=44, Height=44, Margin=new Thickness(0,0,12,0) };
        header.Children.Add(icon);
        var brand=new StackPanel { VerticalAlignment=VerticalAlignment.Center };
        brand.Children.Add(Text("Fujifilm Recipe Manager",23,Ink,true));
        brand.Children.Add(Text("WINDOWS  /  OFFLINE RECIPE NOTEBOOK",11,Muted,true));
        Grid.SetColumn(brand,1);header.Children.Add(brand);
        var tools=new StackPanel{Orientation=Orientation.Horizontal,VerticalAlignment=VerticalAlignment.Center};
        var mode=Card(Text("READ-ONLY PREVIEW",11,Teal,true),new Thickness(10,7,10,7),Canvas,8);
        mode.Margin=new Thickness(0,0,13,0);tools.Children.Add(mode);
        var open=Action("_Open JSON");
        AutomationProperties.SetName(open,"Open recipe library");
        open.Click+=(_,_)=>Open();tools.Children.Add(open);
        Grid.SetColumn(tools,2);header.Children.Add(tools);
        var top=new Border{Background=Surface,BorderBrush=Stroke,BorderThickness=new Thickness(0,0,0,1),Child=header};
        DockPanel.SetDock(top,Dock.Top);outer.Children.Add(top);
        status.Text="Choose a Recipe Manager JSON export. Files are never modified.";
        status.Foreground=Muted;status.FontSize=12;
        var foot=new Border{Background=Surface,BorderBrush=Stroke,BorderThickness=new Thickness(0,1,0,0),Padding=new Thickness(22,10,22,10),Child=status};
        DockPanel.SetDock(foot,Dock.Bottom);outer.Children.Add(foot);
        var grid=new Grid{Margin=new Thickness(18,18,18,18)};
        grid.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(300),MinWidth=240});
        grid.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(14)});
        grid.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star),MinWidth=480});
        var left=new DockPanel{LastChildFill=true};
        var sidebarHeader=new StackPanel{Margin=new Thickness(0,0,0,10)};
        sidebarHeader.Children.Add(Text("Recipes",23,Ink,true));
        var hint=Text("Find by name, author or setting",12,Muted);hint.Margin=new Thickness(0,4,0,8);sidebarHeader.Children.Add(hint);
        search.Background=Surface;search.Foreground=Ink;search.BorderBrush=Stroke;
        AutomationProperties.SetName(search,"Search recipes");sidebarHeader.Children.Add(search);
        DockPanel.SetDock(sidebarHeader,Dock.Top);left.Children.Add(sidebarHeader);
        count.FontSize=12;count.Foreground=Muted;count.Margin=new Thickness(0,12,0,0);count.TextWrapping=TextWrapping.Wrap;
        DockPanel.SetDock(count,Dock.Bottom);left.Children.Add(count);
        AutomationProperties.SetName(results,"Recipe library");
        results.ItemTemplate=(DataTemplate)XamlReader.Parse("""
            <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
              <StackPanel Margin="4,4">
                <TextBlock Text="{Binding Name}" FontSize="15" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock Text="{Binding Simulation}" FontSize="12" Margin="0,5,0,0" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
            </DataTemplate>
            """);
        if(!SystemParameters.HighContrast)
        {
            results.Foreground=Ink;
            results.ItemContainerStyle=(Style)XamlReader.Parse("""
              <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ListBoxItem">
                <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                <Setter Property="Margin" Value="0,3,0,3"/>
                <Setter Property="Padding" Value="10,7"/>
                <Setter Property="Template">
                  <Setter.Value>
                    <ControlTemplate TargetType="ListBoxItem">
                      <Border x:Name="row" Background="#F2F7F6" BorderBrush="#BCD0CC" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
                        <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
                      </Border>
                      <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="row" Property="Background" Value="#DFE9E6"/></Trigger>
                        <Trigger Property="IsSelected" Value="True"><Setter TargetName="row" Property="Background" Value="#08E8DE"/><Setter Property="Foreground" Value="#035955"/><Setter TargetName="row" Property="BorderBrush" Value="#035955"/></Trigger>
                        <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="row" Property="BorderBrush" Value="#F208B8"/><Setter TargetName="row" Property="BorderThickness" Value="2"/></Trigger>
                      </ControlTemplate.Triggers>
                    </ControlTemplate>
                  </Setter.Value>
                </Setter>
              </Style>
              """);
        }
        ScrollViewer.SetHorizontalScrollBarVisibility(results,ScrollBarVisibility.Disabled);
        left.Children.Add(results);
        var sidebar=Card(left,new Thickness(17));
        grid.Children.Add(sidebar);
        var divider=new GridSplitter { Width=8, HorizontalAlignment=HorizontalAlignment.Center, VerticalAlignment=VerticalAlignment.Stretch, Background=Stroke, Opacity=0.55, ResizeBehavior=GridResizeBehavior.PreviousAndNext, ShowsPreview=true };
        Grid.SetColumn(divider,1);grid.Children.Add(divider);
        detailScroll=new ScrollViewer { Content=detail,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,Padding=new Thickness(0,0,7,0) };
        Grid.SetColumn(detailScroll,2);grid.Children.Add(detailScroll);
        outer.Children.Add(grid);Content=outer;
        search.TextChanged+=(_,_)=>Refresh();
        results.SelectionChanged+=(_,_)=>ShowRecipe(results.SelectedItem as RecipeEntry);
        PreviewKeyDown+=(_,e)=>{
            if(Keyboard.Modifiers==ModifierKeys.Control && e.Key==Key.O){e.Handled=true;Open();}
            if(Keyboard.Modifiers==ModifierKeys.Control && e.Key==Key.F){e.Handled=true;search.Focus();search.SelectAll();}
        };
        Refresh();
    }
    private void Open()
    {
        var picker=new OpenFileDialog{Filter="Recipe JSON (*.json)|*.json",Multiselect=false,CheckFileExists=true};
        if(picker.ShowDialog(this)==true)LoadLibrary(picker.FileName);
    }
    internal void LoadLibrary(string path)
    {
        try
        {
            var next=RecipeLibrary.Read(path);
            library=next;search.Text="";Refresh();
            sample.Visibility=Path.GetFileName(path).Equals("windows-preview-demo.json",StringComparison.OrdinalIgnoreCase) ? Visibility.Visible : Visibility.Collapsed;
            status.Foreground=Muted;
            status.Text=$"{(sample.Visibility==Visibility.Visible?"SYNTHETIC DEMO · ":"")}{Path.GetFileName(path)}   |   {next.Recipes.Count} recipes   |   schema {next.SchemaVersion}   |   local, read-only";
            ShowRecipe(results.SelectedItem as RecipeEntry);
        }
        catch(Exception e) when(e is IOException or InvalidDataException or UnauthorizedAccessException or JsonException or ArgumentException)
        {
            status.Foreground=SystemParameters.HighContrast?SystemColors.WindowTextBrush:ColorBrush(SharedPresentation.error);
            status.Text="Could not open document. Previous selection is unchanged. "+(e is JsonException?"Malformed JSON.":e.Message);
        }
    }
    private void Refresh()
    {
        var selected=(results.SelectedItem as RecipeEntry)?.Id;
        var matches=library?.Search(search.Text).ToList()??[];
        results.ItemsSource=matches;
        results.SelectedItem=matches.FirstOrDefault(r=>r.Id==selected)??matches.FirstOrDefault();
        count.Text=library is null?"No library open":$"{matches.Count} of {library.Recipes.Count} recipes · local";
        ShowRecipe(results.SelectedItem as RecipeEntry);
    }
    private static string Display(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.String=>value.GetString()??"",
        JsonValueKind.Number=>value.GetRawText(),
        _=>"[Preserved JSON value]"
    };
    private void ShowRecipe(RecipeEntry? recipe)
    {
        detail.Children.Clear();detailScroll.ScrollToTop();
        if(recipe is null)
        {
            var empty=new StackPanel { HorizontalAlignment=HorizontalAlignment.Stretch };
            empty.Children.Add(new Image{Source=AppArtwork(),Width=66,Height=66,HorizontalAlignment=HorizontalAlignment.Left,Margin=new Thickness(0,0,0,18)});
            empty.Children.Add(Text(library is null?"Your recipe notebook":"No matching recipes",29,Teal,true));
            var description=Text(library is null?"Open a Recipe Manager JSON export to explore its film simulations and camera settings. Everything stays on this PC.":"Try another search term. Your original recipe library is unchanged.",16,Muted);
            description.Margin=new Thickness(0,10,0,18);empty.Children.Add(description);
            var button=Action(library is null?"Open recipe library":"Clear search");
            button.HorizontalAlignment=HorizontalAlignment.Left;button.Click+=(_,_)=>{if(library is null)Open();else search.Text="";};
            empty.Children.Add(button);detail.Children.Add(Card(empty,new Thickness(30)));return;
        }
        var lead=new StackPanel();
        var eyebrow=new StackPanel{Orientation=Orientation.Horizontal};
        eyebrow.Children.Add(new Ellipse{Width=7,Height=7,Fill=SystemParameters.HighContrast?SystemColors.WindowTextBrush:ColorBrush(SharedPresentation.pink),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,8,0)});
        eyebrow.Children.Add(Text(sample.Visibility==Visibility.Visible?"SYNTHETIC DEMO RECIPE":"RECIPE LIBRARY",12,Teal,true));
        lead.Children.Add(eyebrow);
        var name=Text(recipe.Name,32,Teal,true);name.Margin=new Thickness(0,12,0,6);lead.Children.Add(name);
        lead.Children.Add(Text(recipe.Simulation,18,Teal));
        if(!string.IsNullOrWhiteSpace(recipe.Author)){var author=Text("Author · "+recipe.Author,13,Teal);author.Margin=new Thickness(0,12,0,0);lead.Children.Add(author);}
        detail.Children.Add(Card(lead,new Thickness(26),Aqua,16));
        var settings=new StackPanel();
        settings.Children.Add(Text("Camera settings",20,Ink,true));
        var sub=Text("X-M5 menu order · stored values only",12,Muted);sub.Margin=new Thickness(0,5,0,18);settings.Children.Add(sub);
        var rows=new Grid();
        rows.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star),MinWidth=150});
        rows.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1.05,GridUnitType.Star),MinWidth=120});
        var seen=new HashSet<string>();
        foreach(var (key,label) in SharedPresentation.Parameters)
        {
            if(!recipe.Parameters.TryGetProperty(key,out var p))continue;
            seen.Add(key);
            AddRow(rows,label,Display(p));
        }
        if(rows.RowDefinitions.Count==0)settings.Children.Add(Text("No recognised camera settings stored.",14,Muted));
        else settings.Children.Add(rows);
        var unknown=recipe.Parameters.EnumerateObject().Where(p=>!seen.Contains(p.Name)).ToList();
        if(unknown.Count>0)
        {
            var extra=Text($"Additional preserved fields: {unknown.Count}  ·  See source JSON below.",12,Muted);
            extra.Margin=new Thickness(0,16,0,0);settings.Children.Add(extra);
        }
        var settingsCard=Card(settings,new Thickness(24));settingsCard.Margin=new Thickness(0,18,0,0);detail.Children.Add(settingsCard);
        var source=new StackPanel();
        var note=recipe.Raw.TryGetProperty("notes",out var n)&&n.ValueKind==JsonValueKind.String?n.GetString():null;
        if(!string.IsNullOrWhiteSpace(note))
        {
            source.Children.Add(Text("Notes",17,Ink,true));
            var nt=Text(note,14,Muted);nt.Margin=new Thickness(0,6,0,16);source.Children.Add(nt);
        }
        var raw=new TextBox{Text=JsonSerializer.Serialize(recipe.Raw,new JsonSerializerOptions{WriteIndented=true}),IsReadOnly=true,FontFamily=new FontFamily("Consolas"),FontSize=12,Padding=new Thickness(12),TextWrapping=TextWrapping.Wrap,AcceptsReturn=true,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,MaxHeight=380,Background=Canvas,Foreground=Ink,BorderBrush=Stroke};
        AutomationProperties.SetName(raw,"Source recipe JSON, read-only");
        var expander=new Expander{Header="Source JSON · formatted for inspection",Content=raw,IsExpanded=false,Foreground=Ink,FontSize=14};
        source.Children.Add(expander);
        var sourceCard=Card(source,new Thickness(20));sourceCard.Margin=new Thickness(0,18,0,12);detail.Children.Add(sourceCard);
        detail.Children.Add(Text("Camera transfer and recipe editing are not enabled in this preview.",12,Muted));
    }
    private static void AddRow(Grid grid,string label,string value)
    {
        int row=grid.RowDefinitions.Count;grid.RowDefinitions.Add(new RowDefinition{Height=GridLength.Auto});
        var l=Text(label,14,Muted);l.Margin=new Thickness(0,9,12,9);
        var v=Text(value,14,Ink,true);v.Margin=new Thickness(0,9,0,9);
        Grid.SetRow(l,row);grid.Children.Add(l);Grid.SetColumn(v,1);Grid.SetRow(v,row);grid.Children.Add(v);
    }
}
