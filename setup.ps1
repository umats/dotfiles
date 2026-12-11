# PowerShell entry point for setup.sh: runs it with Git for Windows' bash, same arguments.
#   .\setup.ps1 [pi|claude|home|all] [--check] [--deploy user@host[,...]]
#   .\setup.ps1 deps
# Needs Git for Windows (setup.sh itself is the one source of truth, see "Windows" in README.md).
$ErrorActionPreference = 'Stop'

# Not `bash` from PATH: C:\Windows\System32\bash.exe is the WSL launcher.
$roots = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, "$env:LOCALAPPDATA\Programs") | Where-Object { $_ }
$candidates = @($roots | ForEach-Object { Join-Path $_ 'Git\bin\bash.exe' })
$git = Get-Command git -ErrorAction SilentlyContinue
if ($git) { $candidates += Join-Path (Split-Path (Split-Path $git.Source)) 'bin\bash.exe' }
$bash = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $bash) {
  Write-Error 'setup.ps1: Git for Windows not found; run: winget install Git.Git, then rerun'
  exit 1
}

# An unquoted `a@h1,a@h2` reaches $args as an array; rejoin it or bash sees two arguments.
$argv = @($args | ForEach-Object { if ($_ -is [array]) { $_ -join ',' } else { "$_" } })
# -l: login shell, so /usr/bin (readlink, find) is on PATH.
& $bash -l (Join-Path $PSScriptRoot 'setup.sh').Replace('\', '/') @argv
exit $LASTEXITCODE
