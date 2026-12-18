param(
    [Parameter(Mandatory)]
    [string]$GodotPath
)

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
$engine = (Resolve-Path -LiteralPath $GodotPath).ProviderPath
$stage = Join-Path $repo ("tmp/godot48-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $stage -ErrorAction Stop | Out-Null
Write-Host "Godot 4.8 smoke project: $stage"
$fixture = Join-Path $repo "tests/godot48_smoke"
$editor = Join-Path $stage "editor"
$runtime = Join-Path $stage "runtime"
New-Item -ItemType Directory -Path "$editor/addons/smoke", "$runtime/addons/smoke" | Out-Null
Copy-Item -LiteralPath "$fixture/editor.godot" -Destination "$editor/project.godot"
Copy-Item -LiteralPath "$fixture/addons/smoke/probe.gd", "$fixture/addons/smoke/plugin.cfg" -Destination "$editor/addons/smoke"
Copy-Item -LiteralPath "$fixture/addons/smoke/Smoke.cs" -Destination "$runtime/addons/smoke"
Copy-Item -LiteralPath "$fixture/project.godot", "$fixture/Smoke.tscn", "$fixture/global.json", "$fixture/Godot48Smoke.csproj" -Destination $runtime
$plugin = Join-Path $editor "addons/godot_dotnet_mcp"
New-Item -ItemType Directory -Path $plugin | Out-Null
Get-ChildItem -LiteralPath "$repo/addons/godot_dotnet_mcp" -Force |
    Where-Object { $_.Name -notin @(".dotnet_bridge", ".roslyn_source", "custom_tools") } |
    Copy-Item -Destination $plugin -Recurse

function Invoke-SmokeProbe([string]$Project, [string]$Marker, [string[]]$Options) {
    $output = & $engine --headless --path $Project --log-file "$Project/probe.log" @Options 2>&1 |
        ForEach-Object { $_.ToString() }
    $exitCode = $LASTEXITCODE
    $output | Select-Object -First 25 | Write-Host
    if ($exitCode -ne 0 -or -not ($output -match '^Godot Engine v4\.8\.') -or
        $output -match 'SCRIPT ERROR:|^ERROR:' -or $output -notcontains $Marker) {
        throw "Godot 4.8 probe failed (exit $exitCode, expected $Marker). See $Project/probe.log."
    }
}

Push-Location -LiteralPath $runtime
try {
    $sdk = & dotnet --version
    if ($LASTEXITCODE -ne 0 -or $sdk -notmatch '^10\.') {
        throw "Godot 4.8 smoke requires a stable .NET 10 SDK in the staged project."
    }
    & dotnet build Godot48Smoke.csproj -c Debug
    if ($LASTEXITCODE -ne 0) {
        throw "Godot 4.8 smoke fixture build failed."
    }

    Invoke-SmokeProbe $editor "MCP_GODOT48_ENTRY_OK" @("--import")
    Invoke-SmokeProbe $runtime "MCP_GODOT48_RUNTIME_OK" @("--quit-after", "60")
}
finally {
    Pop-Location
}
