param(
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
Set-Location $repoRoot

$projectPath = Join-Path $repoRoot "addons\godot_dotnet_mcp\.dotnet_bridge\DotnetBridge.csproj"
$bridgeExe = Join-Path $repoRoot "addons\godot_dotnet_mcp\.dotnet_bridge\bin\$Configuration\net8.0\GodotDotnetMcp.PluginBridge.exe"

dotnet build $projectPath -c $Configuration | Out-Host
if ($LASTEXITCODE -ne 0) {
    throw "dotnet build failed for DotnetBridge with exit code $LASTEXITCODE."
}

if (-not (Test-Path -LiteralPath $bridgeExe)) {
    throw "DotnetBridge executable was not produced: $bridgeExe"
}

$tempRoot = Join-Path $repoRoot (".tmp\dotnet_bridge_runtime_cli_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempRoot | Out-Null
$previousProjectRoot = $env:GODOT_DOTNET_MCP_PROJECT_ROOT

try {
    [System.IO.File]::WriteAllText((Join-Path $tempRoot "project.godot"), "[application]`nconfig/name=`"BridgeRuntimeCliProbe`"`n", [System.Text.UTF8Encoding]::new($false))
    $env:GODOT_DOTNET_MCP_PROJECT_ROOT = $tempRoot

    $responsePath = Join-Path $tempRoot "bad-timeout-response.json"
    $badTimeoutOutput = & $bridgeExe --response-json-file $responsePath --timeout-ms not-a-number --capabilities
    if ($LASTEXITCODE -eq 0) {
        throw "DotnetBridge should reject non-integer --timeout-ms values."
    }
    if (-not (Test-Path -LiteralPath $responsePath)) {
        throw "DotnetBridge should write parse failures to --response-json-file when that option is present."
    }
    $badTimeoutJson = Get-Content -LiteralPath $responsePath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([bool]$badTimeoutJson.success) {
        throw "DotnetBridge bad-timeout response file should report success=false."
    }
    if ([string]$badTimeoutJson.error -notmatch "--timeout-ms") {
        throw "DotnetBridge bad-timeout response should explain the --timeout-ms parse failure."
    }
    if (-not [string]::IsNullOrWhiteSpace($badTimeoutOutput)) {
        throw "DotnetBridge should not write response-file payloads to stdout."
    }

    $callRequestPath = Join-Path $tempRoot "call-request.json"
    $scriptPath = Join-Path $tempRoot "RuntimeCliProbe.cs"
    [System.IO.File]::WriteAllText($scriptPath, "public partial class RuntimeCliProbe { public void Run() { } }", [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::WriteAllText($callRequestPath, (@{ path = $scriptPath } | ConvertTo-Json -Compress), [System.Text.UTF8Encoding]::new($false))

    $callOutput = & $bridgeExe --call-json-file cs_file_read $callRequestPath
    if ($LASTEXITCODE -ne 0) {
        throw "DotnetBridge legacy --call-json-file invocation failed with exit code $LASTEXITCODE. Output: $callOutput"
    }
    $callJson = $callOutput | ConvertFrom-Json
    if (-not [bool]$callJson.success) {
        throw "DotnetBridge legacy --call-json-file response should report success=true."
    }
    if ([string]$callJson.structuredContent.path -ne $scriptPath) {
        throw "DotnetBridge legacy --call-json-file response should preserve the requested script path."
    }

    $missingPath = Join-Path $tempRoot "private-request-name.json"
    $missingOutput = & $bridgeExe --call-json-file cs_file_read $missingPath
    if ($LASTEXITCODE -ne 1 -or ($missingOutput | ConvertFrom-Json).error -ne "request_file_unavailable" -or ($missingOutput | Out-String).Contains("private-request-name")) {
        throw "Request read errors must omit the private path."
    }
    $badRequest = Join-Path $tempRoot "invalid-request.json"
    [System.IO.File]::WriteAllText($badRequest, "{private-payload")
    $invalidOutput = & $bridgeExe --call-json-file cs_file_read $badRequest
    if ($LASTEXITCODE -ne 1 -or ($invalidOutput | ConvertFrom-Json).error -ne "invalid_request_json" -or ($invalidOutput | Out-String).Contains("private-payload")) {
        throw "Malformed request errors must omit payload content."
    }
    $inlineOutput = & $bridgeExe --call cs_file_read "{}"
    if ($LASTEXITCODE -ne 64 -or ($inlineOutput | ConvertFrom-Json).success) {
        throw "Inline JSON arguments must be rejected."
    }
    Write-Host "Dotnet bridge runtime CLI regression tests passed."
}
finally {
    $env:GODOT_DOTNET_MCP_PROJECT_ROOT = $previousProjectRoot
    if (Test-Path -LiteralPath $tempRoot) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force
    }
}

# The last negative probe returns 64. Report the suite result to the guardrail caller.
exit 0
