# 从源码构建 WindowTopper.exe（仓库根目录即源码）
# 依赖：Windows 自带 .NET Framework 4.8 的 csc.exe + Windows PowerShell 5.1
# 无需安装 .NET SDK
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { throw "找不到 csc.exe: $csc" }

# 内嵌运行 PowerShell 脚本用的 SDK 程序集（Windows PowerShell 5.1 自带）
$sma = [System.Management.Automation.PowerShell].Assembly.Location

$out = Join-Path $root 'WindowTopper.exe'

& $csc /nologo /target:winexe /platform:x64 `
    "/win32icon:$root\whale.ico" `
    "/out:$out" `
    "/resource:$root\window-topper-script.ps1,PrototypeScript" `
    /r:System.dll /r:System.Core.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll `
    "/r:$sma" `
    "$root\Host.cs"

if ($LASTEXITCODE -ne 0) { throw "编译失败 ($LASTEXITCODE)" }
Write-Host "构建完成: $out"
