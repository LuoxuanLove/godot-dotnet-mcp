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
        var created = false;
        try
        {
            using var stream = new FileStream(path, FileMode.CreateNew, System.IO.FileAccess.Write, FileShare.None);
            created = true;
            using var writer = new StreamWriter(stream, new UTF8Encoding(false));
            writer.Write(content);
            return Error.Ok;
        }
        catch (IOException)
        {
            return !created && File.Exists(path) ? Error.AlreadyExists : Error.FileCantWrite;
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
