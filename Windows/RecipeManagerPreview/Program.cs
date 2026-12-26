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
        if (args.Length == 1) window.Loaded += async (_,_) => await window.LoadLibrary(args[0]);
        app.Run(window);
    }
}

internal sealed class PreviewWindow : Window
{
    private static SolidColorBrush ColorBrush(string value) =>
        (SolidColorBrush)new BrushConverter().ConvertFromString(value)!;
    private static Brush Canvas => SystemParameters.HighContrast ? SystemColors.WindowBrush : ColorBrush(WindowsPalette.Canvas);
    private static Brush Surface => SystemParameters.HighContrast ? SystemColors.WindowBrush : ColorBrush(WindowsPalette.Surface);
    private static Brush Ink => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(WindowsPalette.Text);
    private static Brush Muted => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(WindowsPalette.Muted);
    private static Brush Stroke => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(WindowsPalette.Border);
    private static Brush Teal => SystemParameters.HighContrast ? SystemColors.WindowTextBrush : ColorBrush(WindowsPalette.Main);
    private static Brush Aqua => SystemParameters.HighContrast ? SystemColors.WindowBrush : ColorBrush(WindowsPalette.Hero);
    private readonly TextBox search = new() { Padding = new Thickness(10, 8, 10, 8), FontSize = 13, MinHeight = 36 };
    private readonly ListBox results = new() { BorderThickness = new Thickness(0), Background = Brushes.Transparent, HorizontalContentAlignment = HorizontalAlignment.Stretch };
    private readonly TextBlock count = new();
    private readonly TextBlock status = new() { TextWrapping = TextWrapping.Wrap };
    private readonly TextBlock sample = new() { Text = "DEMO DATA", Visibility = Visibility.Collapsed };
    private readonly StackPanel detail = new();
    private readonly ScrollViewer detailScroll;
    private RecipeLibrary? library;
    private byte[]? draft;
    private readonly RecipeCoreBridge core = new();
    private bool busy, dirty;
    private byte[]? localBaseline;
    private static string LocalLibraryPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "FujifilmRecipeManager", "library.json");
    private Button? saveLocalButton, restoreButton;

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
    private static Button Action(string caption, bool primary=false)
    {
        var b = new Button { Content=caption, Padding=new Thickness(17, 9, 17, 9), FontSize=13, FontWeight=FontWeights.SemiBold, MinHeight=36 };
        if (!SystemParameters.HighContrast)
        {
            b.Background=ColorBrush(WindowsPalette.ButtonFill(primary));
            b.Foreground=ColorBrush(WindowsPalette.Dark);
            b.BorderBrush=ColorBrush(WindowsPalette.Dark);
            b.Template=(ControlTemplate)XamlReader.Parse(WindowsPalette.Apply("""
                <ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="Button">
                  <Border x:Name="body" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="body" Property="Background" Value="@hover@"/></Trigger>
                    <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="body" Property="BorderBrush" Value="@main@"/><Setter TargetName="body" Property="BorderThickness" Value="2"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="body" Property="Opacity" Value="0.8"/></Trigger>
                    <Trigger Property="IsEnabled" Value="False"><Setter TargetName="body" Property="Background" Value="@row@"/><Setter TargetName="body" Property="BorderBrush" Value="@border@"/><Setter Property="Foreground" Value="@main@"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
                """));
        }
        return b;
    }
    internal PreviewWindow()
    {
        Title = "Fujifilm Recipe Manager | Windows Petrol Blue Light - Minimal Rose";
        Icon = AppArtwork(); Width = 1160; Height = 800; MinWidth=1120; MinHeight=600;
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
        var mode=Card(Text("OFFLINE DRAFT",11,Teal,true),new Thickness(10,7,10,7),Canvas,8);
        mode.Margin=new Thickness(0,0,13,0);
        mode.Height=38;mode.VerticalAlignment=VerticalAlignment.Bottom;
        mode.Padding=new Thickness(10,0,10,0);
        if(mode.Child is TextBlock badge){badge.HorizontalAlignment=HorizontalAlignment.Center;badge.VerticalAlignment=VerticalAlignment.Center;badge.TextAlignment=TextAlignment.Center;}
        tools.Children.Add(mode);
        var fileActions=new StackPanel{Orientation=Orientation.Horizontal};
        var fileGroup=new StackPanel{Margin=new Thickness(0,0,18,0)};
        fileGroup.Children.Add(Text("RECIPE FILES",10,Muted,true));
        fileGroup.Children.Add(fileActions);tools.Children.Add(fileGroup);
        var libraryActions=new StackPanel{Orientation=Orientation.Horizontal};
        var libraryGroup=new StackPanel();
        libraryGroup.Children.Add(Text("MY LIBRARY",10,Muted,true));
        libraryGroup.Children.Add(libraryActions);tools.Children.Add(libraryGroup);
        var open=Action("_Open JSON");
        AutomationProperties.SetName(open,"Open recipe library");
                open.Click+=async (_,_)=>await Open();fileActions.Children.Add(open);
        var fresh=Action("_New");
        fresh.Click+=async (_,_)=>await NewDocument();fileActions.Children.Insert(0,fresh);
        var import=Action("_Import");
        import.Click+=async (_,_)=>await Import();fileActions.Children.Add(import);
        var save=Action("_Save copy",true);
                save.Click+=async (_,_)=>await SaveCopy();fileActions.Children.Add(save);
        var local=Action("Open library");
        local.Click+=async (_,_)=>await OpenLocal();libraryActions.Children.Add(local);
        saveLocalButton=Action("Save library",true);
        saveLocalButton.IsEnabled=false;saveLocalButton.Click+=async (_,_)=>await SaveLocal();libraryActions.Children.Add(saveLocalButton);
        open.ToolTip="Open an existing recipe JSON file.";
        fresh.ToolTip="Create a new empty recipe draft.";
        import.ToolTip="Add recipes from another JSON file to the current draft.";
        save.ToolTip="Export to a new JSON file without overwriting existing files.";
        local.ToolTip="Open your private local recipe library.";
        saveLocalButton.ToolTip="Save the current draft into your private library.";
        foreach(var group in new[]{fileActions,libraryActions})
            for(int index=0;index<group.Children.Count;index++)
                if(group.Children[index] is Button button)
                {
                    button.Margin=new Thickness(index==0?0:6,4,0,0);
                    button.Height=38;
                    button.Padding=new Thickness(17,0,17,0);
                    button.HorizontalContentAlignment=HorizontalAlignment.Center;
                    button.VerticalContentAlignment=VerticalAlignment.Center;
                }
        Grid.SetColumn(tools,2);header.Children.Add(tools);
        var top=new Border{Background=Surface,BorderBrush=Stroke,BorderThickness=new Thickness(0,0,0,1),Child=header};
        DockPanel.SetDock(top,Dock.Top);outer.Children.Add(top);
        status.Text="Open or create an offline draft. Save copy never overwrites existing files.";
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
        restoreButton=Action("Restore backup");restoreButton.IsEnabled=false;restoreButton.Click+=async (_,_)=>await RestoreBackup();sidebarHeader.Children.Add(restoreButton);
        var download=Action("Download C1–C4");
        download.Margin=new Thickness(0,8,0,0);
        download.Click+=async (_,_)=>await DownloadCamera();
        sidebarHeader.Children.Add(download);
        var hint=Text("Find by name, author or setting",12,Muted);hint.Margin=new Thickness(0,4,0,8);sidebarHeader.Children.Add(hint);
        search.Background=Canvas;search.Foreground=Ink;search.CaretBrush=Ink;search.BorderBrush=Stroke;
        AutomationProperties.SetName(search,"Search recipes");sidebarHeader.Children.Add(search);
        DockPanel.SetDock(sidebarHeader,Dock.Top);left.Children.Add(sidebarHeader);
        count.FontSize=12;count.Foreground=Muted;count.Margin=new Thickness(0,12,0,0);count.TextWrapping=TextWrapping.Wrap;
        DockPanel.SetDock(count,Dock.Bottom);left.Children.Add(count);
        AutomationProperties.SetName(results,"Recipe library");
        results.ItemTemplate=(DataTemplate)XamlReader.Parse(WindowsPalette.Apply("""
            <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
              <StackPanel Margin="4,4">
                <TextBlock Text="{Binding Name}" FontSize="15" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock Text="{Binding Simulation}" FontSize="12" Margin="0,5,0,0" TextTrimming="CharacterEllipsis"/>
              </StackPanel>
            </DataTemplate>
            """));
        if(!SystemParameters.HighContrast)
        {
            results.Foreground=Ink;
            results.ItemContainerStyle=(Style)XamlReader.Parse(WindowsPalette.Apply("""
              <Style xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" TargetType="ListBoxItem">
                <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                <Setter Property="Margin" Value="0,3,0,3"/>
                <Setter Property="Padding" Value="10,7"/>
                <Setter Property="Template">
                  <Setter.Value>
                    <ControlTemplate TargetType="ListBoxItem">
                      <Border x:Name="row" Background="@row@" BorderBrush="@border@" BorderThickness="1" CornerRadius="8" Padding="{TemplateBinding Padding}">
                        <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
                      </Border>
                      <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="row" Property="Background" Value="@hover@"/></Trigger>
                        <Trigger Property="IsSelected" Value="True"><Setter TargetName="row" Property="Background" Value="@selection@"/><Setter Property="Foreground" Value="@dark@"/><Setter TargetName="row" Property="BorderBrush" Value="@dark@"/></Trigger>
                        <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="row" Property="BorderBrush" Value="@main@"/><Setter TargetName="row" Property="BorderThickness" Value="2"/></Trigger>
                      </ControlTemplate.Triggers>
                    </ControlTemplate>
                  </Setter.Value>
                </Setter>
              </Style>
              """));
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
        PreviewKeyDown+=async (_,e)=>{
            if(Keyboard.Modifiers==ModifierKeys.Control && e.Key==Key.O){e.Handled=true;await Open();}
            if(Keyboard.Modifiers==ModifierKeys.Control && e.Key==Key.F){e.Handled=true;search.Focus();search.SelectAll();}
        };
        Refresh();
    }
    private bool CanDiscard() => !dirty || MessageBox.Show(this,
        "Discard unsaved draft changes?", "Fujifilm Recipe Manager",
        MessageBoxButton.YesNo, MessageBoxImage.Warning) == MessageBoxResult.Yes;

    protected override void OnClosing(System.ComponentModel.CancelEventArgs e)
    {
        if(busy || !CanDiscard()) { e.Cancel=true; return; }
        base.OnClosing(e);
    }
    private async Task RunDraft(Func<Task> operation)
    {
        if(busy) return;
        busy=true;
        try { await operation(); }
        catch(Exception e)
        {
            status.Foreground=SystemParameters.HighContrast?SystemColors.WindowTextBrush:ColorBrush(WindowsPalette.Error);
            status.Text="Operation failed; draft unchanged. "+(e is JsonException?"Malformed JSON.":e.Message);
        }
        finally { busy=false; }
    }
    private void Accept(byte[] bytes, bool changed, string message, bool resetSearch=false)
    {
        var next=RecipeLibrary.Parse(bytes);
        draft=bytes;library=next;dirty=changed;
        if(saveLocalButton is not null)saveLocalButton.IsEnabled=localBaseline is not null;
        if(restoreButton is not null)restoreButton.IsEnabled=localBaseline is not null;
        if(resetSearch)search.Text="";
        Refresh();
        status.Foreground=Muted;
        status.Text=message+(dirty?" | Unsaved draft":" | Saved or opened");
    }
    private async Task Open()
    {
        if(busy || !CanDiscard()) return;
        var picker=new OpenFileDialog{Filter="Recipe JSON (*.json)|*.json",Multiselect=false,CheckFileExists=true};
        if(picker.ShowDialog(this)==true)await LoadLibrary(picker.FileName);
    }
    internal Task LoadLibrary(string path) => RunDraft(async ()=>{
        var bytes=await core.Normalize(RecipeCoreBridge.ReadSource(path));
        localBaseline=null;
        sample.Visibility=Path.GetFileName(path).Equals("windows-preview-demo.json",StringComparison.OrdinalIgnoreCase)?Visibility.Visible:Visibility.Collapsed;
        Accept(bytes,false,"Opened "+Path.GetFileName(path),true);
        ShowRecipe(results.SelectedItem as RecipeEntry);
    });
    private Task NewDocument()
    {
        if(busy || !CanDiscard()) return Task.CompletedTask;
        return RunDraft(async ()=>{
            var bytes=await core.Normalize(System.Text.Encoding.UTF8.GetBytes("{\"schemaVersion\":1,\"recipes\":[]}"));
            localBaseline=null;
            localBaseline=null;sample.Visibility=Visibility.Collapsed;
            Accept(bytes,true,"New offline library",true);
        });
    }
    private async Task DownloadCamera()
    {
        if(busy || !CanDiscard())return;
        if(MessageBox.Show(this,"Confirm you have an untouched official camera settings backup, X-M5 firmware 1.30 is connected in USB RAW CONV./BACKUP RESTORE mode, and no other camera app is open. Download temporarily changes the edit selector, then verifies restoration. No recipe settings will be written. A successful result opens a new unsaved draft.",
            "Download C1–C4",MessageBoxButton.YesNo,MessageBoxImage.Warning)!=MessageBoxResult.Yes)return;
        await RunDraft(async ()=>{
            status.Text="Downloading four camera banks. Do not disconnect or operate the camera.";
            var raw=await new CameraDownload().Download();
            var bytes=await core.DecodeCameraArchive(raw);
            localBaseline=null;sample.Visibility=Visibility.Collapsed;
            Accept(bytes,true,"Downloaded C1–C4; selector restored. Save copy to keep the recipes.",true);
        });
    }

    private async Task Import()
    {
        if(busy || draft is null)return;
        var picker=new OpenFileDialog{Filter="Recipe JSON (*.json)|*.json",Multiselect=false,CheckFileExists=true};
        if(picker.ShowDialog(this)!=true)return;
        await RunDraft(async ()=>{
            var bytes=await core.Merge(draft, RecipeCoreBridge.ReadSource(picker.FileName));
            Accept(bytes,true,"Imported into draft; original files unchanged");
        });
    }
    private async Task SaveCopy()
    {
        if(busy || draft is null)return;
        var picker=new SaveFileDialog{Filter="Recipe JSON (*.json)|*.json",FileName="recipes-copy.json",AddExtension=true,DefaultExt=".json",OverwritePrompt=false};
        if(picker.ShowDialog(this)!=true)return;
        if(File.Exists(picker.FileName)){status.Text="Choose a new filename. Existing files are never overwritten.";return;}
        await RunDraft(async ()=>{
            var bytes=await core.SaveNew(draft,picker.FileName);
            Accept(bytes,localBaseline is not null && !bytes.SequenceEqual(localBaseline),"Saved new copy: "+Path.GetFileName(picker.FileName));
        });
    }
    private Task OpenLocal()
    {
        if(busy || !CanDiscard())return Task.CompletedTask;
        return RunDraft(async ()=>{
            byte[] bytes=await core.LoadLocal(LocalLibraryPath);
            localBaseline=bytes;sample.Visibility=Visibility.Collapsed;
            Accept(bytes,false,"Opened private Windows library",true);
        });
    }
    private Task SaveLocal()
    {
        if(draft is null || localBaseline is null || sample.Visibility==Visibility.Visible)
            return Task.CompletedTask;
        return RunDraft(async ()=>{
            byte[] bytes=await core.SaveLocal(draft,localBaseline,LocalLibraryPath);
            localBaseline=bytes;
            Accept(bytes,false,"Saved private Windows library; previous version backed up");
        });
    }
    private async Task RestoreBackup()
    {
        if(busy || localBaseline is null || !CanDiscard())return;
        var backupFolder=Path.Combine(Path.GetDirectoryName(LocalLibraryPath)!,"backups","library-snapshots");
        var picker=new OpenFileDialog{Filter="Recipe JSON (*.json)|*.json",CheckFileExists=true,InitialDirectory=backupFolder};
        if(picker.ShowDialog(this)!=true)return;
        if(MessageBox.Show(this,"Load the selected recovery copy into the draft? Saved library stays unchanged until you choose Save library.",
            "Restore draft",MessageBoxButton.YesNo,MessageBoxImage.Warning)!=MessageBoxResult.Yes)return;
        await RunDraft(async ()=>{
            var bytes=await core.Normalize(RecipeCoreBridge.ReadSource(picker.FileName));
            Accept(bytes,true,"Recovery copy loaded into draft; review before saving",true);
        });
    }

    private async Task EditRecipe(RecipeEntry? recipe)
    {
        if(busy || draft is null)return;
        var dialog=new RecipeEditDialog(recipe){Owner=this};
        if(dialog.ShowDialog()!=true)return;
        await RunDraft(async ()=>{
            var bytes=await core.Edit(draft,recipe?.Id,dialog.RecipeName,dialog.Author,dialog.Notes,dialog.ChangedSettings);
            Accept(bytes,true,"Recipe draft updated");
        });
    }
    private Task DeleteRecipe(RecipeEntry recipe)
    {
        if(busy || draft is null)return Task.CompletedTask;
        if(MessageBox.Show(this,"Remove this recipe from the draft? The saved library will not change until you save.",
            "Remove recipe",MessageBoxButton.YesNo,MessageBoxImage.Warning)!=MessageBoxResult.Yes)return Task.CompletedTask;
        return RunDraft(async ()=>{
            var bytes=await core.Delete(draft,recipe.Id);
            Accept(bytes,true,"Recipe removed from draft only");
        });
    }
    private Task DuplicateRecipe(RecipeEntry recipe)
    {
        if(draft is null)return Task.CompletedTask;
        return RunDraft(async ()=>{
            var bytes=await core.Edit(draft,recipe.Id,null,null,null,null,true);
            Accept(bytes,true,"Recipe duplicated in draft");
        });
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
            var button=Action(library is null?"Open recipe library":library.Recipes.Count==0?"Add recipe":"Clear search");
            button.HorizontalAlignment=HorizontalAlignment.Left;button.Click+=async (_,_)=>{if(library is null)await Open();else if(library.Recipes.Count==0)await EditRecipe(null);else search.Text="";};
            empty.Children.Add(button);detail.Children.Add(Card(empty,new Thickness(30)));return;
        }
        var lead=new StackPanel();
        var eyebrow=new StackPanel{Orientation=Orientation.Horizontal};
        eyebrow.Children.Add(new Ellipse{Width=7,Height=7,Fill=SystemParameters.HighContrast?SystemColors.WindowTextBrush:ColorBrush(WindowsPalette.Accent),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(0,0,8,0)});
        eyebrow.Children.Add(Text(sample.Visibility==Visibility.Visible?"SYNTHETIC DEMO RECIPE":"RECIPE LIBRARY",12,Teal,true));
        lead.Children.Add(eyebrow);
        var name=Text(recipe.Name,32,Teal,true);name.Margin=new Thickness(0,12,0,6);lead.Children.Add(name);
        lead.Children.Add(Text(recipe.Simulation,18,Teal));
        if(!string.IsNullOrWhiteSpace(recipe.Author)){var author=Text("Author · "+recipe.Author,13,Teal);author.Margin=new Thickness(0,12,0,0);lead.Children.Add(author);}
        var actions=new WrapPanel{Margin=new Thickness(0,16,0,0)};
        var edit=Action("Edit recipe");edit.Click+=async (_,_)=>await EditRecipe(recipe);actions.Children.Add(edit);
        var add=Action("Add recipe");add.Margin=new Thickness(8,0,0,0);add.Click+=async (_,_)=>await EditRecipe(null);actions.Children.Add(add);
        var duplicate=Action("Duplicate");duplicate.Margin=new Thickness(8,0,0,0);duplicate.Click+=async (_,_)=>await DuplicateRecipe(recipe);actions.Children.Add(duplicate);
        var remove=Action("Remove from draft");remove.Margin=new Thickness(8,0,0,0);remove.Click+=async (_,_)=>await DeleteRecipe(recipe);actions.Children.Add(remove);
        lead.Children.Add(actions);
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
        detail.Children.Add(Text("Camera download is available; upload remains disabled. Editing changes only the draft.",12,Muted));
    }
    private static void AddRow(Grid grid,string label,string value)
    {
        int row=grid.RowDefinitions.Count;grid.RowDefinitions.Add(new RowDefinition{Height=GridLength.Auto});
        var l=Text(label,14,Muted);l.Margin=new Thickness(0,9,12,9);
        var v=Text(value,14,Ink,true);v.Margin=new Thickness(0,9,0,9);
        Grid.SetRow(l,row);grid.Children.Add(l);Grid.SetColumn(v,1);Grid.SetRow(v,row);grid.Children.Add(v);
    }
}
