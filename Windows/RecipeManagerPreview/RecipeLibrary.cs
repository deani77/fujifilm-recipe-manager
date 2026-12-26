using System.IO;
using System.Text.Json;

namespace FujifilmRecipeManager.WindowsPreview;

// Read-only compatibility preview. RecipeCore remains authoritative for mutation.
internal sealed record RecipeEntry(Guid Id, string Name, string Author, JsonElement Parameters, JsonElement Raw)
{
    public string Simulation => Parameters.TryGetProperty("filmSimulation", out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() ?? "Film simulation unspecified" : "Film simulation unspecified";
    public override string ToString() => Name;
}

internal sealed record RecipeLibrary(int SchemaVersion, IReadOnlyList<RecipeEntry> Recipes)
{
    internal const int MaximumBytes = 5 * 1024 * 1024;

    internal static RecipeLibrary Read(string path)
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (file.Length > MaximumBytes) throw new InvalidDataException("Recipe document exceeds 5 MiB.");
        if (file.Length == 0) throw new InvalidDataException("Recipe document is empty.");
        var bytes = new byte[(int)file.Length];
        file.ReadExactly(bytes);
        if (file.ReadByte() != -1) throw new InvalidDataException("Recipe document changed while reading.");
        return Parse(bytes);
    }

    internal static RecipeLibrary Parse(ReadOnlyMemory<byte> bytes)
    {
        if (bytes.Length > MaximumBytes) throw new InvalidDataException("Recipe document exceeds 5 MiB.");
        using var doc = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 64 });
        var root = doc.RootElement;
        RequireObject(root, "Document");
        if (!root.TryGetProperty("schemaVersion", out var ver) || ver.ValueKind != JsonValueKind.Number ||
            !ver.TryGetInt32(out int version) || version is not (0 or 1))
            throw new InvalidDataException("Unsupported or missing schemaVersion (expected 0 or 1).");
        if (!root.TryGetProperty("recipes", out var recipes) || recipes.ValueKind != JsonValueKind.Array)
            throw new InvalidDataException("Missing recipes array.");
        var entries = new List<RecipeEntry>();
        var ids = new HashSet<Guid>();
        foreach (var item in recipes.EnumerateArray())
        {
            RequireObject(item, "Recipe");
            var idLabel = GetString(item, "id");
            if (!Guid.TryParseExact(idLabel, "D", out var id) || !ids.Add(id))
                throw new InvalidDataException("Invalid or duplicate recipe UUID.");
            string name = GetString(item, "name");
            if (string.IsNullOrWhiteSpace(name)) throw new InvalidDataException("Recipe name is missing or blank.");
            if (version == 0 && item.TryGetProperty("parameters", out _))
                throw new InvalidDataException("Legacy recipe must use settings, not parameters.");
            string field = version == 0 ? "settings" : "parameters";
            if (!item.TryGetProperty(field, out var parameters) || parameters.ValueKind != JsonValueKind.Object)
                throw new InvalidDataException("Recipe requires a " + field + " object.");
            RequireObject(parameters, field);
            entries.Add(new RecipeEntry(id, name, GetString(item, "author"), parameters.Clone(), item.Clone()));
        }
        return new RecipeLibrary(version, entries);
    }

    internal IEnumerable<RecipeEntry> Search(string query)
    {
        query = query.Trim();
        return Recipes.Where(r => r.Name.Contains(query, StringComparison.OrdinalIgnoreCase)
            || r.Author.Contains(query, StringComparison.OrdinalIgnoreCase)
            || r.Parameters.GetRawText().Contains(query, StringComparison.OrdinalIgnoreCase))
            .OrderBy(r => r.Name, StringComparer.OrdinalIgnoreCase);
    }

    private static string GetString(JsonElement val, string key) =>
        val.TryGetProperty(key, out var item) && item.ValueKind == JsonValueKind.String ? item.GetString()! : "";
    private static void RequireObject(JsonElement node, string label)
    {
        if (node.ValueKind != JsonValueKind.Object) throw new InvalidDataException(label + " must be an object.");
        var seen = new HashSet<string>(StringComparer.Ordinal);
        foreach (var property in node.EnumerateObject())
            if (!seen.Add(property.Name)) throw new InvalidDataException("Duplicate key in " + label + ".");
    }
}
