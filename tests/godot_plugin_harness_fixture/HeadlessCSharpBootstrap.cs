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
            return false;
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
}
