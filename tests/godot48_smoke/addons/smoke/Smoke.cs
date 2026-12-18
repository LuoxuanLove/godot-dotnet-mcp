using Godot;

public partial class Smoke : Node
{
    public override void _Ready()
    {
        var framework = System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription;
        if (!framework.StartsWith(".NET 10.", System.StringComparison.Ordinal) || framework.Contains('-'))
        {
            GD.PushError($"Unexpected runtime: {framework}");
            GetTree().Quit(1);
            return;
        }

        GD.Print("MCP_GODOT48_RUNTIME_OK");
        GetTree().Quit();
    }
}
