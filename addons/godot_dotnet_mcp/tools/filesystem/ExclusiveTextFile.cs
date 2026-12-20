#if TOOLS
using Godot;
using System;
using System.IO;
using System.Text;

namespace GodotDotnetMcp.Filesystem;

[Tool]
public partial class ExclusiveTextFile : RefCounted
{
    public Error CreateText(string projectPath, string content)
    {
        if (!projectPath.StartsWith("res://", StringComparison.Ordinal))
            return Error.InvalidParameter;

        var path = ProjectSettings.GlobalizePath(projectPath);
        return Publish(path, writer => writer.Write(content));
    }

    internal static Error Publish(string path, Action<TextWriter> write)
    {
        var staged = Path.Combine(Path.GetDirectoryName(path)!, $".{Guid.NewGuid():N}.tmp");
        var ownsStage = false;
        try
        {
            try
            {
                var options = new FileStreamOptions
                {
                    Mode = FileMode.CreateNew,
                    Access = System.IO.FileAccess.Write,
                    Share = FileShare.None
                };
                if (!OperatingSystem.IsWindows())
                    options.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;
                using (var stream = new FileStream(staged, options))
                {
                    ownsStage = true;
                    using var writer = new StreamWriter(stream, new UTF8Encoding(false));
                    write(writer);
                }
                File.Move(staged, path, overwrite: false);
                ownsStage = false;
            }
            finally
            {
                if (ownsStage)
                    File.Delete(staged);
            }
            return Error.Ok;
        }
        catch (IOException)
        {
            return File.Exists(path) ? Error.AlreadyExists : Error.FileCantWrite;
        }
        catch (UnauthorizedAccessException)
        {
            return Error.FileNoPermission;
        }
        catch (ArgumentException)
        {
            return Error.InvalidParameter;
        }
        catch (NotSupportedException)
        {
            return Error.InvalidParameter;
        }
    }
}
#endif
