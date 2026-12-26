using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;

namespace FujifilmRecipeManager.WindowsPreview;

internal sealed class RecipeCoreBridge
{
    private readonly string executable;
    public RecipeCoreBridge(string? path = null) =>
        executable = path ?? Path.Combine(AppContext.BaseDirectory, "RecipeWindowsBridge.exe");

    public static byte[] ReadSource(string path)
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (file.Length is <= 0 or > RecipeLibrary.MaximumBytes)
            throw new InvalidDataException("Recipe document must be between 1 byte and 5 MiB.");
        var bytes = new byte[(int)file.Length]; file.ReadExactly(bytes);
        if (file.ReadByte() != -1) throw new InvalidDataException("Recipe document changed while reading.");
        ValidateJson(bytes);
        return bytes;
    }
    // JSONDecoder can accept repeated object keys. Check every level before sending
    // any source to the core, including metadata and unknown parameter objects.
    private static void ValidateJson(byte[] bytes)
    {
        if(bytes.Length is <= 0 or > RecipeLibrary.MaximumBytes) throw new InvalidDataException("Invalid recipe size.");
        using var json = JsonDocument.Parse(bytes, new JsonDocumentOptions { MaxDepth = 64 });
        Visit(json.RootElement);
        static void Visit(JsonElement node)
        {
            if (node.ValueKind == JsonValueKind.Object)
            {
                var keys = new HashSet<string>(StringComparer.Ordinal);
                foreach (var p in node.EnumerateObject())
                {
                    if(!keys.Add(p.Name)) throw new InvalidDataException("Duplicate JSON key.");
                    Visit(p.Value);
                }
            }
            else if(node.ValueKind == JsonValueKind.Array)
                foreach(var child in node.EnumerateArray()) Visit(child);
        }
    }

    public Task<byte[]> Normalize(byte[] document) { ValidateJson(document); return Run("normalize", document); }
    public Task<byte[]> Merge(byte[] document, byte[] incoming)
    {
        ValidateJson(document); ValidateJson(incoming);
        return Run("merge", JsonSerializer.SerializeToUtf8Bytes(new { document, incoming }));
    }
    public Task<byte[]> Edit(byte[] document, Guid? id, string? name, string? author,
        string? notes, Dictionary<string,string>? settings, bool duplicate = false)
    {
        ValidateJson(document);
        return Run(duplicate ? "duplicate" : "edit", JsonSerializer.SerializeToUtf8Bytes(
            new { document, id, name, author, notes, settings }));
    }
    public Task<byte[]> Delete(byte[] document, Guid id)
    {
        ValidateJson(document);
        return Run("delete", JsonSerializer.SerializeToUtf8Bytes(new { document, id }));
    }
    public Task<byte[]> SaveNew(byte[] document, string path)
    {
        ValidateJson(document);
        return Run("save-new", document, Path.GetFullPath(path));
    }

    public Task<byte[]> DecodeCameraArchive(byte[] raw)
    {
        ValidateJson(raw);
        return Run("camera-archive",raw);
    }
    public Task<byte[]> LoadLocal(string path) => Run("load-local", Array.Empty<byte>(), Path.GetFullPath(path));
    public Task<byte[]> SaveLocal(byte[] document, byte[] baseline, string path)
    {
        ValidateJson(document);ValidateJson(baseline);
        return Run("save-local", JsonSerializer.SerializeToUtf8Bytes(new {document, incoming=baseline}), Path.GetFullPath(path));
    }

    private async Task<byte[]> Run(string verb, byte[] input, string? output = null)
    {
        if (!File.Exists(executable)) throw new InvalidDataException("Shared RecipeCore bridge is missing. Rebuild the app.");
        var start = new ProcessStartInfo(executable) {
            UseShellExecute=false, CreateNoWindow=true, RedirectStandardInput=true,
            RedirectStandardOutput=true, RedirectStandardError=true,
            StandardErrorEncoding=Encoding.UTF8
        };
        start.ArgumentList.Add(verb);
        if(output != null) start.ArgumentList.Add(output);
        using var process = Process.Start(start) ?? throw new InvalidDataException("Could not start shared RecipeCore.");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        try
        {
            var stdout = BoundedRead(process.StandardOutput.BaseStream, RecipeLibrary.MaximumBytes, timeout.Token);
            var stderr = BoundedRead(process.StandardError.BaseStream, 8192, timeout.Token);
            var send = SendInput();
            await Task.WhenAll(stdout, stderr, send, process.WaitForExitAsync(timeout.Token));
            if (process.ExitCode != 0)
            {
                var reason = Encoding.UTF8.GetString(await stderr);
                throw new InvalidDataException(string.IsNullOrWhiteSpace(reason) ? "RecipeCore rejected the operation." : reason);
            }
            var result = await stdout; ValidateJson(result);
            return result;
        }
        catch (OperationCanceledException) { throw new InvalidDataException("RecipeCore operation timed out. Check the destination before retrying a save."); }
        finally
        {
            if(!process.HasExited) { try { process.Kill(); } catch(InvalidOperationException) {} }
        }
        async Task SendInput()
        {
            try { await process.StandardInput.BaseStream.WriteAsync(input, timeout.Token); }
            finally { process.StandardInput.Close(); }
        }
    }
    private static async Task<byte[]> BoundedRead(Stream stream, int limit, CancellationToken token)
    {
        using var buffer=new MemoryStream(); var chunk=new byte[65536];
        for(int n;(n=await stream.ReadAsync(chunk.AsMemory(), token)) != 0;)
        {
            if(buffer.Length+n>limit) throw new InvalidDataException("RecipeCore response exceeded its limit.");
            await buffer.WriteAsync(chunk.AsMemory(0,n), token);
        }
        return buffer.ToArray();
    }
}
