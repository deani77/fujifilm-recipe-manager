namespace FujifilmRecipeManager.WindowsPreview;

// Deen's Windows palette. SharedPresentation still owns the cross-platform
// camera parameter labels and records the Mac theme independently.
internal static class WindowsPalette
{
    internal const string Main="#193D49";
    internal const string Accent="#F2539C";
    internal const string Light="#9BC2CF";
    internal const string Dark="#0A171C";
    internal const string Canvas="#EAF3F6";
    internal const string Surface="#F9FCFD";
    internal const string Hero="#D8E8ED";
    internal const string Text="#0A171C";
    internal const string Muted="#365D69";
    internal const string Error="#9B1B54";
    internal const string Border="#6A919D";
    internal const string Row="#EFF6F8";
    internal const string Hover="#DBEAF0";

    internal const string Selection = Accent;
    internal static string ButtonFill(bool primary) => primary ? Accent : Light;

    internal static string Apply(string xaml) => xaml
        .Replace("@main@",Main).Replace("@accent@",Accent)
        .Replace("@selection@",Selection).Replace("@light@",Light).Replace("@dark@",Dark)
        .Replace("@text@",Text).Replace("@border@",Border)
        .Replace("@row@",Row).Replace("@hover@",Hover);
}
