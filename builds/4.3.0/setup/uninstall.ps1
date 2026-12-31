param([switch]$Quiet)
# Removes AutoKeys. Your saved AutoKeys (in %APPDATA%\Pixenor AutoKeys) are kept.
Add-Type -AssemblyName PresentationFramework
$dest = Split-Path -Parent $MyInvocation.MyCommand.Path
# The name that the admin picked; the app saves it (src/picks.js).
$AppName = 'Pixenor AutoKeys'
try {
  $picked = (Get-Content (Join-Path $env:APPDATA 'Pixenor AutoKeys\app-picks.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).name
  if ($picked -match '^[\p{L}\p{N}][\p{L}\p{M}\p{N}\u200c\u200d .&()+!-]{0,29}$') { $AppName = $picked.Trim() }
} catch { }

if (-not $Quiet) {
  $r = [System.Windows.MessageBox]::Show("Remove $AppName from this PC? Your saved AutoKeys are kept.", $AppName, 'YesNo', 'Question')
  if ($r -ne 'Yes') { exit }
}

Get-Process 'Pixenor AutoKeys', 'Pixenor Automate' -ErrorAction SilentlyContinue | Stop-Process -Force
Get-Process AutoHotkey64, 'Pixenor AutoKeys Engine' -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dest*" } | Stop-Process -Force
Start-Sleep -Milliseconds 600

$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$props = Get-ItemProperty $run -ErrorAction SilentlyContinue
if ($props) {
  foreach ($name in ($props.PSObject.Properties | Where-Object { $_.Value -is [string] -and $_.Value -like '*AutoKeys.ahk*' } | ForEach-Object Name)) {
    Remove-ItemProperty $run -Name $name -ErrorAction SilentlyContinue
  }
}
foreach ($dir in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
  Remove-Item (Join-Path $dir 'Pixenor AutoKeys.lnk') -Force -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $dir 'AutoKeys.lnk') -Force -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $dir 'Pixenor Automate.lnk') -Force -ErrorAction SilentlyContinue
  Remove-Item (Join-Path $dir "$AppName.lnk") -Force -ErrorAction SilentlyContinue
}
# The lock screen helper (if it was turned on) runs with system rights: removing it needs administrator rights.
$helper = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Pixenor AutoKeys Helper\install.ps1'
if (Test-Path -LiteralPath $helper) {
  try { Start-Process (Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $helper + '" -Remove') } catch { }
}
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PixenorAutoKeys' -Recurse -Force -ErrorAction SilentlyContinue
Set-Location $env:TEMP
Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue

if (-not $Quiet) {
  [void][System.Windows.MessageBox]::Show("$AppName was removed.", $AppName, 'OK', 'Information')
}
