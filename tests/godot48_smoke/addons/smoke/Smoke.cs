using Godot;

public partial class Smoke : Node
{
    public override void _Ready()
    {
        if (System.Environment.Version.Major != 10)
        {
            GD.PushError($"Unexpected runtime: {System.Environment.Version}");
            GetTree().Quit(1);
            return;
        }

        GD.Print("MCP_GODOT48_RUNTIME_OK");
        GetTree().Quit();
    }
}
