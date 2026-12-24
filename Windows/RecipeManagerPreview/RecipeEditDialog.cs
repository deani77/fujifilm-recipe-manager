using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace FujifilmRecipeManager.WindowsPreview;

internal sealed class RecipeEditDialog : Window
{
    private readonly TextBox name = new(), author = new(), notes = new();
    private readonly Dictionary<string,(TextBox Box,string Before)> settings = new();
    public string? RecipeName => name.Text;
    private readonly string originalAuthor, originalNotes;
    public string? Author => author.IsEnabled && author.Text != originalAuthor ? author.Text : null;
    public string? Notes => notes.IsEnabled && notes.Text != originalNotes ? notes.Text : null;
    public Dictionary<string,string> ChangedSettings => settings
        .Where(p=>p.Value.Box.IsEnabled && p.Value.Before!=p.Value.Box.Text)
        .ToDictionary(p=>p.Key,p=>p.Value.Box.Text);
    internal RecipeEditDialog(RecipeEntry? recipe)
    {
        Title=recipe is null?"Add recipe":"Edit recipe";Width=600;Height=720;MinWidth=420;MinHeight=400;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;
        Brush brush(string hex)=>(SolidColorBrush)new BrushConverter().ConvertFromString(hex)!;
        if(!SystemParameters.HighContrast){Background=brush(WindowsPalette.Canvas);Foreground=brush(WindowsPalette.Text);}
        var root=new DockPanel{Margin=new Thickness(16)};
        var buttons=new StackPanel{Orientation=Orientation.Horizontal,HorizontalAlignment=HorizontalAlignment.Right};
        var cancel=new Button{Content="Cancel",IsCancel=true,Padding=new Thickness(12,6,12,6)};
        var apply=new Button{Content="Apply to draft",IsDefault=true,Padding=new Thickness(12,6,12,6),Margin=new Thickness(8,0,0,0)};
        apply.Click+=(_,_)=>{if(string.IsNullOrWhiteSpace(name.Text)){MessageBox.Show(this,"Enter a recipe name.");return;}DialogResult=true;};
        if(!SystemParameters.HighContrast) {
            cancel.Background=brush(WindowsPalette.Light);cancel.Foreground=brush(WindowsPalette.Text);
            apply.Background=brush(WindowsPalette.Accent);apply.Foreground=brush(WindowsPalette.Dark);
        }
        buttons.Children.Add(cancel);buttons.Children.Add(apply);DockPanel.SetDock(buttons,Dock.Bottom);root.Children.Add(buttons);
        var fields=new StackPanel{Margin=new Thickness(0,0,12,12)};
        name.Text=recipe?.Name??"";
        Add("Recipe name",name);SetText("author",author);Add("Author",author);
        SetText("notes",notes);originalAuthor=author.Text;originalNotes=notes.Text;notes.AcceptsReturn=true;notes.MinHeight=60;notes.TextWrapping=TextWrapping.Wrap;Add("Notes",notes);
        fields.Children.Add(new TextBlock{Text="Camera settings (blank clears an edited value; unknown data is preserved).",TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,12,0,8)});
        foreach(var (key,label) in SharedPresentation.Parameters)
        {
            var box=new TextBox();
            if(recipe is not null && recipe.Parameters.TryGetProperty(key,out var v))
            {
                if(v.ValueKind==JsonValueKind.String)box.Text=v.GetString()??"";
                else if(v.ValueKind==JsonValueKind.Number)box.Text=v.GetRawText();
                else {box.Text="[Preserved JSON value]";box.IsEnabled=false;}
            }
            settings[key]=(box,box.Text);Add(label,box);
        }
        root.Children.Add(new ScrollViewer{Content=fields,VerticalScrollBarVisibility=ScrollBarVisibility.Auto});Content=root;
        void Add(string label,TextBox box)
        {
            fields.Children.Add(new TextBlock{Text=label,Margin=new Thickness(0,8,0,3)});
            box.Padding=new Thickness(6);
            if(!SystemParameters.HighContrast) {
                box.Background=brush(WindowsPalette.Surface);box.Foreground=brush(WindowsPalette.Text);
                box.CaretBrush=brush(WindowsPalette.Text);box.BorderBrush=brush(WindowsPalette.Border);
            }
            fields.Children.Add(box);
        }
        void SetText(string key,TextBox box)
        {
            if(recipe is null || !recipe.Raw.TryGetProperty(key,out var v))return;
            if(v.ValueKind==JsonValueKind.String)box.Text=v.GetString()??"";
            else {box.Text="[Preserved JSON value]";box.IsEnabled=false;}
        }
    }
}
