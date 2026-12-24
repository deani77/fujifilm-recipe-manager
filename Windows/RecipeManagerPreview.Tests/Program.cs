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
if(Environment.GetEnvironmentVariable("RECIPE_BRIDGE_EXE") is string executable)
{
    var bridge = new RecipeCoreBridge(executable);
    var normalized=await bridge.Normalize(RecipeCoreBridge.ReadSource(v1));
    var parsed=RecipeLibrary.Parse(normalized);
    Check(parsed.Recipes.Count==1 && parsed.Recipes[0].Id==current.Recipes[0].Id, "Swift core normalizes v1");
    var migrated=RecipeLibrary.Parse(await bridge.Normalize(RecipeCoreBridge.ReadSource(v0)));
    Check(migrated.SchemaVersion==1 && migrated.Recipes[0].Parameters.GetProperty("highlight").GetDecimal()==0.5m,"shared v0 migration");
    var edit=await bridge.Edit(normalized, parsed.Recipes[0].Id,"Updated recipe",null,null,new(){["highlight"]="-0.5"});
    var edited=RecipeLibrary.Parse(edit).Recipes.Single();
    Check(edited.Name=="Updated recipe" && edited.Id==parsed.Recipes[0].Id &&
        edited.Parameters.GetProperty("highlight").GetDecimal()==-0.5m, "edit uses Swift parameter rules and preserves ID");
    Check(edited.Raw.GetProperty("futureMetadata").GetProperty("keep").GetString()=="unchanged" &&
        edited.Parameters.GetProperty("futureParameter").ValueKind==JsonValueKind.Object, "edit preserves unknown nested data");
    var dup=RecipeLibrary.Parse(await bridge.Edit(edit,edited.Id,null,null,null,null,true));
    Check(dup.Recipes.Count==2 && dup.Recipes.Select(r=>r.Id).Distinct().Count()==2,"duplicate new identity");
    var fresh=await bridge.Edit(edit,null,"Synthetic new",null,null,new(){["color"]="2"});
    Check(RecipeLibrary.Parse(fresh).Recipes.Count==2,"add recipe");
    async Task RejectCore(Func<Task> op,string label)
    {
        try { await op(); }
        catch(InvalidDataException) { Check(true,label);return; }
        throw new Exception("FAILED: "+label);
    }

    var fourBanks=Enumerable.Range(1,4).Select(n=>new{selector=n,name="Synthetic C"+n,rawWords=Enumerable.Range(0xd18e,23).ToDictionary(k=>k.ToString("x"), k=> (ushort)0)}).ToArray();
    byte[] Archive(bool restored=true,int count=4) => JsonSerializer.SerializeToUtf8Bytes(new {schema="fujifilm-four-bank-raw-v1",camera="X-M5",firmware="1.30",originalSelector=2,selectorRestored=restored,originalBankVerifiedUnchanged=true,banks=fourBanks.Take(count)});
    var capture=Archive();
    var cameraDoc=RecipeLibrary.Parse(await bridge.DecodeCameraArchive(capture));
    Check(cameraDoc.Recipes.Count==4&&cameraDoc.Recipes.Select(x=>x.Name).Distinct().Count()==4,"verified archive becomes four recipes");
    await RejectCore(()=>bridge.DecodeCameraArchive(Archive(false)),"unconfirmed selector rejected");
    await RejectCore(()=>bridge.DecodeCameraArchive(Archive(true,3)),"incomplete bank set rejected");
    var duplicate=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(capture).Replace("\"selector\":4","\"selector\":3"));
    await RejectCore(()=>bridge.DecodeCameraArchive(duplicate),"duplicate bank rejected");
    var badWord=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(capture).Replace("\"d18e\":0","\"d18e\":65536"));
    await RejectCore(()=>bridge.DecodeCameraArchive(badWord),"invalid raw word rejected");
    var malformed=Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(capture).Replace("\"d18e\":0","\"d1a5\":0"));
    await RejectCore(()=>bridge.DecodeCameraArchive(malformed),"unrecognized property rejected");
    var trace=Encoding.UTF8.GetBytes("diagnostic\nSNAPSHOT "+Encoding.UTF8.GetString(capture)+"\n");
    Check(CameraDownload.ExtractSnapshot(trace,0).SequenceEqual(capture),"helper output only accepts complete snapshot");
    try {CameraDownload.ExtractSnapshot(trace,76);throw new Exception("FAILED: close error accepted");}catch(InvalidDataException){Check(true,"failed closure rejects snapshot");}

    await RejectCore(()=>bridge.Edit(edit,edited.Id,null,null,null,new(){["highlight"]="0.3"}),"invalid half-step rejected");
    await RejectCore(()=>bridge.Edit(edit,edited.Id,null,null,null,new(){["futureParameter"]="remove"}),"unknown setting cannot be edited");
    await RejectCore(()=>bridge.Edit(fresh,null,"Updated recipe",null,null,null),"duplicate name rejected");
    await RejectCore(()=>bridge.Normalize(Encoding.UTF8.GetBytes("{\"schemaVersion\":1,\"recipes\":[],\"metadata\":{\"x\":1,\"x\":2}}")),"nested duplicate keys rejected at process boundary");
    await RejectCore(()=>bridge.Merge(normalized,edit),"conflicting merge rejected");
    var repeated=await bridge.Merge(edit,edit);
    Check(RecipeLibrary.Parse(repeated).Recipes.Count==1,"idempotent repeated merge");
    string folder=Path.Combine(Path.GetTempPath(),"FujifilmBridgeTests-"+Guid.NewGuid().ToString("N"));
    Directory.CreateDirectory(folder);
    try
    {
        string path=Path.Combine(folder,"新しい recipe.json");
        var saved=await bridge.SaveNew(edit,path);
        var sourceBytes=File.ReadAllBytes(path);
        Check(saved.SequenceEqual(sourceBytes)&&RecipeLibrary.Parse(sourceBytes).Recipes.Single().Name=="Updated recipe","new Unicode-path copy saved with exact bytes");
        await RejectCore(()=>bridge.SaveNew(fresh,path),"existing destination rejected in core");
        Check(sourceBytes.SequenceEqual(File.ReadAllBytes(path)),"existing copy unchanged after failed save");
        var restored=await bridge.Normalize(RecipeCoreBridge.ReadSource(path));
        Check(restored.SequenceEqual(sourceBytes),"saved copy opened for recovery");
        var localPath=Path.Combine(folder,"private-library","library.json");
        var baseline=await bridge.LoadLocal(localPath);
        Check(RecipeLibrary.Parse(baseline).Recipes.Count==0,"new managed local library starts empty");
        var first=await bridge.SaveLocal(edit,baseline,localPath);
        Check((await bridge.LoadLocal(localPath)).SequenceEqual(first),"managed local library reopens exact saved document");
        await RejectCore(()=>bridge.SaveLocal(fresh,baseline,localPath),"stale managed save rejected");
        Check((await bridge.LoadLocal(localPath)).SequenceEqual(first),"stale save leaves managed data unchanged");
        var second=await bridge.SaveLocal(fresh,first,localPath);
        Check(RecipeLibrary.Parse(second).Recipes.Count==2,"managed local update saves");
        var removed=await bridge.Delete(second,edited.Id);
        Check(RecipeLibrary.Parse(removed).Recipes.Single().Name=="Synthetic new","remove selected UUID in draft");
        Check((await bridge.LoadLocal(localPath)).SequenceEqual(second),"draft removal does not alter managed library");
        var backups=Directory.GetFiles(Path.Combine(folder,"private-library","backups","library-snapshots"),"*.json");
        Check(backups.Length==2 && backups.Any(b=>File.ReadAllBytes(b).SequenceEqual(first)),"immutable recovery copies retain previous state");
        await RejectCore(()=>bridge.LoadLocal(Path.Combine(folder,"ordinary.json")),"non-private existing directory rejected");
    }
    finally { Directory.Delete(folder,true); }
}
static double Lum(string hex)
{
    double linear(int offset) {
        var s=Convert.ToInt32(hex.Substring(offset,2),16)/255.0;
        return s<=0.04045?s/12.92:Math.Pow((s+0.055)/1.055,2.4);
    }
    return 0.2126*linear(1)+0.7152*linear(3)+0.0722*linear(5);
}
static double Contrast(string a,string b) {
    var x=Lum(a);var y=Lum(b);return (Math.Max(x,y)+0.05)/(Math.Min(x,y)+0.05);
}
Check(WindowsPalette.Main=="#193D49" && WindowsPalette.Accent=="#F2539C" &&
    WindowsPalette.Light=="#9BC2CF" && WindowsPalette.Dark=="#0A171C","approved Windows palette exact");
Check(Contrast(WindowsPalette.Text,WindowsPalette.Surface)>=4.5 &&
    Contrast(WindowsPalette.Main,WindowsPalette.Hero)>=4.5 &&
    Contrast(WindowsPalette.Muted,WindowsPalette.Canvas)>=4.5 &&
    Contrast(WindowsPalette.Error,WindowsPalette.Surface)>=4.5,
    "light surfaces, petrol text, and error labels meet 4.5:1 contrast");
Check(Contrast(WindowsPalette.Dark,WindowsPalette.Accent)>=4.5 &&
    Contrast(WindowsPalette.Dark,WindowsPalette.Light)>=4.5 &&
    Contrast(WindowsPalette.Text,WindowsPalette.Hover)>=4.5,
    "rose action and selected-recipe text meet 4.5:1 contrast");
Check(WindowsPalette.ButtonFill(false)==WindowsPalette.Light && WindowsPalette.ButtonFill(true)==WindowsPalette.Accent, "rose restricted to primary save buttons among the toolbar actions");
Check(WindowsPalette.Selection==WindowsPalette.Accent && Contrast(WindowsPalette.Dark,WindowsPalette.Selection)>=4.5, "selected recipe uses readable rose accent");
Console.WriteLine($"{passed} checks passed.");
