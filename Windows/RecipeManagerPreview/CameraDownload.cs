using System.Diagnostics;
using System.IO;
using System.Text;

namespace FujifilmRecipeManager.WindowsPreview;

internal sealed class CameraDownload
{
    internal static byte[] ExtractSnapshot(byte[] stdout, int exitCode)
    {
        if(exitCode != 0)
            throw new InvalidDataException("Download stopped. Original selector restoration may be unconfirmed. Check the camera before retrying.");
        var text = new UTF8Encoding(false,true).GetString(stdout);
        var lines = text.Split('\n').Select(line=>line.TrimEnd('\r')).Where(line=>line.StartsWith("SNAPSHOT ",StringComparison.Ordinal)).ToArray();
        if(lines.Length != 1) throw new InvalidDataException("No unique verified camera snapshot was returned.");
        byte[] payload=Encoding.UTF8.GetBytes(lines[0][9..]);
        if(payload.Length is <=0 or >65536) throw new InvalidDataException("Camera snapshot size invalid.");
        return payload;
    }

    public async Task<byte[]> Download()
    {
        string exe=Path.Combine(AppContext.BaseDirectory,"WpdDownload.exe");
        if(!File.Exists(exe)) throw new InvalidDataException("Camera download helper is missing. Rebuild the app.");
        var start=new ProcessStartInfo(exe){UseShellExecute=false, CreateNoWindow=true, RedirectStandardOutput=true, RedirectStandardError=true};
        start.ArgumentList.Add("--download-c1-c4");
        using var process=Process.Start(start)??throw new InvalidDataException("Could not start camera download.");
        using var deadline=new CancellationTokenSource(TimeSpan.FromSeconds(120));
        try
        {
            var output=ReadBounded(process.StandardOutput.BaseStream,deadline.Token);
            var error=ReadBounded(process.StandardError.BaseStream,deadline.Token);
            await Task.WhenAll(output,error,process.WaitForExitAsync(deadline.Token));
            return ExtractSnapshot(await output,process.ExitCode);
        }
        catch(OperationCanceledException)
        {
            throw new InvalidDataException("Camera download timed out. Selector restoration is unconfirmed. Check the camera before retrying.");
        }
        finally
        {
            if(!process.HasExited){try{process.Kill();await process.WaitForExitAsync();}catch(InvalidOperationException){}}
        }
    }
    private static async Task<byte[]> ReadBounded(Stream stream,CancellationToken token)
    {
        using var buffer=new MemoryStream();var chunk=new byte[4096];
        for(int n;(n=await stream.ReadAsync(chunk.AsMemory(),token))!=0;)
        {
            if(buffer.Length+n>131072)throw new InvalidDataException("Camera helper response exceeded limit; selector restoration unconfirmed.");
            buffer.Write(chunk,0,n);
        }
        return buffer.ToArray();
    }
}
