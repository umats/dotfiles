# Linked on Windows to Documents\WindowsPowerShell\ (Windows PowerShell 5.1) by setup.sh.
if (Get-Command starship -ErrorAction SilentlyContinue) { Invoke-Expression (&starship init powershell) }
