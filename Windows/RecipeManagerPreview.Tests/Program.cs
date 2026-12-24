using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using FujifilmRecipeManager.WindowsPreview;

int passed = 0;
void Check(bool condition, string name) {
    if (!condition) throw new Exception("FAILED: " + name);
    Console.WriteLine("PASS: " + name); passed++;
}
void Reject(string json, string name) {
    try { RecipeLibrary.Parse(Encoding.UTF8.GetBytes(json)); }
    catch (Exception e) when (e is InvalidDataException or JsonException) { Check(true, name); return; }
    throw new Exception("FAILED: " + name);
}
var fixtures = Path.GetFullPath(args.Length == 1 ? args[0] : "Tests/RecipeCoreTests/Fixtures");
string v1 = Path.Combine(fixtures, "future-fields-v1.json");
string v0 = Path.Combine(fixtures, "legacy-v0.json");
var before = SHA256.HashData(File.ReadAllBytes(v1));
var current = RecipeLibrary.Read(v1);
var legacy = RecipeLibrary.Read(v0);
Check(current.SchemaVersion == 1 && current.Recipes.Count == 1, "v1 fixture opens");
Check(current.Recipes[0].Parameters.GetProperty("highlight").GetDecimal() == -1.5m
    && current.Recipes[0].Parameters.GetProperty("color").GetInt32() == 0, "half-step and zero preserved");
Check(current.Recipes[0].Raw.GetProperty("futureMetadata").GetProperty("keep").GetString() == "unchanged"
    && current.Recipes[0].Parameters.GetProperty("futureParameter").ValueKind == JsonValueKind.Object, "unknown nested fields retained in preview");
Check(legacy.SchemaVersion == 0 && legacy.Recipes[0].Parameters.GetProperty("highlight").GetDecimal() == 0.5m, "legacy v0 settings preview");
Check(current.Search("test author").Count() == 1 && current.Search("absent").Count() == 0 && current.Search("futureParameter").Count() == 1, "search case-insensitive across supported fields");
Check(before.SequenceEqual(SHA256.HashData(File.ReadAllBytes(v1))), "original fixture bytes unchanged");
const string item = "{\"id\":\"00000000-0000-0000-0000-000000000001\",\"name\":\"Recipe\",\"parameters\":{}}";
Reject("{", "malformed JSON");
Reject("{\"schemaVersion\":2,\"recipes\":[]}", "future schema");
Reject("{\"recipes\":[]}", "missing schema");
Reject("{\"schemaVersion\":1,\"recipes\":[" + item + "," + item + "]}", "duplicate UUID");
Reject("{\"schemaVersion\":0,\"recipes\":[" + item + "]}", "legacy conflicting fields rejected");
Reject("{\"schemaVersion\":1,\"recipes\":[{\"id\":\"not-a-guid\",\"name\":\"x\",\"parameters\":{}}]}", "invalid UUID");
Reject("{\"schemaVersion\":1,\"recipes\":[{\"id\":\"00000000-0000-0000-0000-000000000001\",\"name\":\" \",\"parameters\":{}}]}", "blank recipe name");
try { RecipeLibrary.Parse(new byte[RecipeLibrary.MaximumBytes + 1]); throw new Exception("FAILED: oversize"); }
catch (InvalidDataException) { Check(true, "oversize rejected before parsing"); }
Console.WriteLine($"{passed} checks passed.");
