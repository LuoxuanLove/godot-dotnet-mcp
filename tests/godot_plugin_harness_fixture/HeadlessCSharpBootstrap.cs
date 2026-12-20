using Godot;
using System;
using System.IO;
using System.Reflection;

[Tool]
public partial class HeadlessCSharpBootstrap : Node
{
    public bool VerifyFailedPublication(string projectPath)
    {
        var path = ProjectSettings.GlobalizePath(projectPath);
        // The standalone fixture also builds before an addon is staged.
        var type = GetType().Assembly.GetType("GodotDotnetMcp.Filesystem.ExclusiveTextFile");
        var publish = type?.GetMethod("Publish", BindingFlags.Static | BindingFlags.NonPublic);
        if (publish == null)
            throw new MissingMethodException("GodotDotnetMcp.Filesystem.ExclusiveTextFile", "Publish");
        Error Publish(Action<TextWriter> write) => (Error)publish.Invoke(null, new object[] { path, write })!;
        var result = Publish(writer =>
        {
            writer.Write("prefix");
            writer.Flush();
            throw new IOException("Simulated storage failure");
        });
        if (result != Error.FileCantWrite || File.Exists(path))
            return false;
        return Publish(writer => writer.Write("retry")) == Error.Ok
            && File.ReadAllText(path) == "retry";
    }

    public bool MatchesCreationMode(string projectPath)
    {
        if (OperatingSystem.IsWindows())
            return true;
        var path = ProjectSettings.GlobalizePath(projectPath);
        var control = path + ".control";
        using (File.Open(control, FileMode.CreateNew)) { }
        return File.GetUnixFileMode(control) == File.GetUnixFileMode(path);
    }
}
