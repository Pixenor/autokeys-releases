# AutoKeys setup window (WPF, runs on any Windows 10/11 PowerShell).
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.IO.Compression.FileSystem

# The name that the admin picked; the app saves it (src/picks.js).
$AppName = 'Pixenor AutoKeys'
try {
  $picked = (Get-Content (Join-Path $env:APPDATA 'Pixenor AutoKeys\app-picks.json') -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json).name
  if ($picked -match '^[\p{L}\p{N}][\p{L}\p{M}\p{N}\u200c\u200d .&()+!-]{0,29}$') { $AppName = $picked.Trim() }
} catch { }
$AppNameXml = [Security.SecurityElement]::Escape($AppName)
# Only one setup window at a time.
$created = $false
$script:setupMutex = New-Object System.Threading.Mutex($true, 'Local\PixenorAutoKeysSetup', [ref]$created)
if (-not $created) { exit }
$Version = '4.3.0'
$here    = Split-Path -Parent $MyInvocation.MyCommand.Path
$dest    = Join-Path $env:LOCALAPPDATA 'Programs\Pixenor AutoKeys'
$logo    = Join-Path $here 'logo.png'
# This window may be started by AutoKeys itself (Check for updates), and then begins inside the
# install folder; a process whose working folder is in there keeps that folder "in use".
try { Set-Location -LiteralPath $env:TEMP; [Environment]::CurrentDirectory = $env:TEMP } catch { }

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="$AppNameXml Setup" Width="560" Height="440"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI Variable Display, Segoe UI" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="#0075FF" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1A84FF"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#0062D6"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Ghost" TargetType="Button">
      <Setter Property="Foreground" Value="#353535"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="White" BorderBrush="#A1A2A2" BorderThickness="1" CornerRadius="6">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#F4F4F4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Close" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="Transparent" CornerRadius="4" Width="31" Height="26">
              <Path x:Name="p" Data="M0,0 L9,9 M9,0 L0,9" Stroke="#474747" StrokeThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="b" Property="Background" Value="#E81123"/>
                <Setter TargetName="p" Property="Stroke" Value="White"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Border Margin="16" CornerRadius="12" Background="White" BorderBrush="#D9D9D9" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="24" ShadowDepth="4" Opacity="0.22" Color="#000000"/></Border.Effect>
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="41"/>
        <RowDefinition Height="*"/>
      </Grid.RowDefinitions>

      <!-- title bar -->
      <Border x:Name="TitleBar" Grid.Row="0" Background="#F7F9FC" CornerRadius="12,12,0,0" BorderBrush="#EAEAEA" BorderThickness="0,0,0,1">
        <Grid Margin="16,0,7,0">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Image x:Name="SmallLogo" Width="18" Height="18" Margin="0,0,10,0"/>
            <TextBlock Text="$AppNameXml Setup" FontSize="13" Foreground="#323232" VerticalAlignment="Center"/>
          </StackPanel>
          <Button x:Name="BtnX" Style="{StaticResource Close}" HorizontalAlignment="Right" VerticalAlignment="Center"/>
        </Grid>
      </Border>

      <Grid Grid.Row="1" Margin="40,26,40,30">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <StackPanel Grid.Row="0" HorizontalAlignment="Center">
          <Grid Width="96" Height="96" HorizontalAlignment="Center">
            <Image x:Name="BigLogo" Width="96" Height="96"/>
            <Border x:Name="DoneBadge" Width="30" Height="30" CornerRadius="15" Background="#21B35B"
                    BorderBrush="White" BorderThickness="3" HorizontalAlignment="Right" VerticalAlignment="Bottom"
                    Margin="0,0,-6,-6" Visibility="Collapsed">
              <Path Data="M0,5 L4,9 L12,0" Stroke="White" StrokeThickness="2.2" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
          </Grid>
          <TextBlock x:Name="Heading" Text="$AppNameXml" FontSize="24" FontWeight="SemiBold" Foreground="#1B1B1B"
                     HorizontalAlignment="Center" Margin="0,18,0,4"/>
          <TextBlock x:Name="Sub" Text="Type less. Do more. Text shortcuts and hotkeys for Windows."
                     FontSize="13" Foreground="#777777" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"/>
        </StackPanel>

        <!-- options / progress -->
        <Grid Grid.Row="1" VerticalAlignment="Center" Margin="0,8,0,8">
          <StackPanel x:Name="Options">
            <Border Background="#F6F6F6" CornerRadius="8" Padding="14,10">
              <StackPanel>
                <TextBlock Text="Install location" FontSize="11" Foreground="#777777"/>
                <TextBlock x:Name="Location" FontSize="12" Foreground="#353535" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
              </StackPanel>
            </Border>
            <CheckBox x:Name="Desktop" IsChecked="True" Margin="2,12,0,0" FontSize="13" Foreground="#353535" VerticalContentAlignment="Center">
              Create a desktop shortcut
            </CheckBox>
          </StackPanel>

          <StackPanel x:Name="Progress" Visibility="Collapsed">
            <Grid Margin="0,0,0,8">
              <TextBlock x:Name="Status" Text="Preparing..." FontSize="13" Foreground="#353535"/>
              <TextBlock x:Name="Percent" Text="0%" FontSize="13" Foreground="#777777" HorizontalAlignment="Right"/>
            </Grid>
            <Border Height="6" CornerRadius="3" Background="#EAEAEA" ClipToBounds="True">
              <Border x:Name="Bar" HorizontalAlignment="Left" Width="0" CornerRadius="3">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                    <GradientStop Color="#75ACFC" Offset="0"/>
                    <GradientStop Color="#0075FF" Offset="1"/>
                  </LinearGradientBrush>
                </Border.Background>
              </Border>
            </Border>
          </StackPanel>

          <TextBlock x:Name="Error" Visibility="Collapsed" Foreground="#D93025" FontSize="12" TextWrapping="Wrap" TextAlignment="Center"/>
        </Grid>

        <Grid Grid.Row="2">
          <Button x:Name="BtnInstall" Style="{StaticResource Primary}" Height="44" Content="Install"/>
          <Grid x:Name="DoneButtons" Visibility="Collapsed">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="2*"/>
            </Grid.ColumnDefinitions>
            <Button x:Name="BtnClose" Grid.Column="0" Style="{StaticResource Ghost}" Height="44" Content="Close"/>
            <Button x:Name="BtnLaunch" Grid.Column="2" Style="{StaticResource Primary}" Height="44" Content="Open $AppNameXml"/>
          </Grid>
        </Grid>
      </Grid>
    </Grid>
  </Border>
</Window>
"@

$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
$ui = @{}
foreach ($n in 'TitleBar','SmallLogo','BigLogo','DoneBadge','Heading','Sub','Options','Location','Desktop','Progress','Status','Percent','Bar','Error','BtnInstall','DoneButtons','BtnClose','BtnLaunch','BtnX') {
  $ui[$n] = $win.FindName($n)
}
if (Test-Path $logo) {
  $img = New-Object System.Windows.Media.Imaging.BitmapImage
  $img.BeginInit(); $img.UriSource = New-Object Uri($logo); $img.CacheOption = 'OnLoad'; $img.EndInit()
  $ui.SmallLogo.Source = $img; $ui.BigLogo.Source = $img
}
$ui.Location.Text = $dest
$ui.TitleBar.Add_MouseLeftButtonDown({ $win.DragMove() })
$ui.BtnX.Add_Click({ if (-not $sync.Busy) { $win.Close() } })
$ui.BtnClose.Add_Click({ $win.Close() })
$ui.BtnLaunch.Add_Click({
  Start-Process (Join-Path $dest 'Pixenor Automate.exe')
  $win.Close()
})

# Shared state between the window and the background worker.
$sync = [hashtable]::Synchronized(@{ Pct = 0; Status = 'Preparing...'; Done = $false; Error = $null; Busy = $false })

$worker = {
  param($sync, $here, $dest, $desktop, $version, $appName)
  try {
    $sync.Status = 'Closing running copies...'
    Get-Process 'Pixenor AutoKeys', 'Pixenor Automate' -ErrorAction SilentlyContinue | Stop-Process -Force
    Get-Process AutoHotkey64, 'Pixenor AutoKeys Engine' -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dest*" } | Stop-Process -Force
    # Wait until they have really exited, so their files can be replaced.
    for ($w = 0; $w -lt 40; $w++) {
      $left = @(Get-Process 'Pixenor AutoKeys', 'Pixenor Automate', 'Pixenor AutoKeys Engine', AutoHotkey64 -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dest*" })
      if ($left.Count -eq 0) { break }
      $left | Stop-Process -Force -ErrorAction SilentlyContinue
      Start-Sleep -Milliseconds 250
    }
    # Helpers AutoKeys starts can outlive it and keep the install folder in use: the phone app's
    # tunnel (cloudflared in the data folder), PowerShell helpers, and anything run from the folder.
    $data = Join-Path $env:APPDATA 'Pixenor AutoKeys'
    $stopHelpers = {
      Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.ProcessId -ne $PID -and (
          ($_.ExecutablePath -and ($_.ExecutablePath -like "$dest\*" -or $_.ExecutablePath -like "$data\bin\*")) -or
          ($_.CommandLine -and ($_.CommandLine -like "*$data\*.ps1*" -or $_.CommandLine -like "*$dest\*")))
      } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }
    & $stopHelpers
    Start-Sleep -Milliseconds 400

    # 1) join the parts
    $parts = Get-ChildItem $here -Filter 'AutoKeys.zip.*' | Sort-Object Name
    if ($parts.Count -eq 0) { throw 'Setup files are missing (AutoKeys.zip.*). Keep the whole Installer folder together.' }
    $total = ($parts | Measure-Object Length -Sum).Sum
    # A new file name each time, so a failed earlier try can never block this one.
    $zip = Join-Path $env:TEMP ('PixenorAutoKeys-setup-' + [guid]::NewGuid().ToString('N') + '.zip')
    $out = [IO.File]::Create($zip)
    try {
      $done = 0
      $buf = New-Object byte[] (4MB)
      foreach ($p in $parts) {
        $in = [IO.File]::OpenRead($p.FullName)
        try {
          while (($r = $in.Read($buf, 0, $buf.Length)) -gt 0) {
            $out.Write($buf, 0, $r); $done += $r
            $sync.Pct = [int](25 * $done / $total)
            $sync.Status = 'Preparing files...'
          }
        } finally { $in.Dispose() }
      }
    } finally { $out.Dispose() }

    # 2) unpack
    # Files can stay locked for a moment after an app closes: retry a few times.
    for ($t = 0; (Test-Path $dest) -and $t -lt 10; $t++) {
      try { Remove-Item $dest -Recurse -Force -ErrorAction Stop }
      catch { if ($t -eq 9) { throw "Close $appName and try again. ($($_.Exception.Message))" }; & $stopHelpers; Start-Sleep -Milliseconds 700 }
    }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
    $entries = $archive.Entries
    $i = 0
    foreach ($e in $entries) {
      $i++
      $target = Join-Path $dest $e.FullName
      if ($e.FullName.EndsWith('/')) { New-Item -ItemType Directory -Path $target -Force | Out-Null; continue }
      $dir = Split-Path -Parent $target
      if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
      [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $target, $true)
      $sync.Pct = 25 + [int](68 * $i / $entries.Count)
      $sync.Status = "Installing $appName..."
    }
    } finally {
      $archive.Dispose()
      Remove-Item $zip -Force -ErrorAction SilentlyContinue
    }

    # 3) shortcuts, uninstaller, clean up old startup entries
    $sync.Status = 'Adding shortcuts...'
    $sync.Pct = 95
    $exe = Join-Path $dest 'Pixenor Automate.exe'
    Copy-Item (Join-Path $here 'uninstall.ps1') $dest -Force
    Copy-Item (Join-Path $here 'uninstall.vbs') $dest -Force
    Copy-Item (Join-Path $here 'logo.png') $dest -Force -ErrorAction SilentlyContinue
    $shell = New-Object -ComObject WScript.Shell
    $places = @([Environment]::GetFolderPath('Programs'))
    if ($desktop) { $places += [Environment]::GetFolderPath('Desktop') }
    # The app had other names before: remove old shortcuts.
    foreach ($old in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
      Remove-Item (Join-Path $old 'Pixenor AutoKeys.lnk') -Force -ErrorAction SilentlyContinue
      Remove-Item (Join-Path $old 'Pixenor Automate.lnk') -Force -ErrorAction SilentlyContinue
      Remove-Item (Join-Path $old 'AutoKeys.lnk') -Force -ErrorAction SilentlyContinue
    }
    foreach ($dir in $places) {
      $lnk = $shell.CreateShortcut((Join-Path $dir 'AutoKeys.lnk'))
      $lnk.TargetPath = $exe; $lnk.WorkingDirectory = $dest; $lnk.IconLocation = "$exe,0"
      $lnk.Description = 'Text shortcuts and hotkeys for Windows'
      $lnk.Save()
      # Windows can't save a shortcut under a name in another script (Bangla), so it gets its name afterwards.
      if ($appName -ne 'AutoKeys') { Move-Item (Join-Path $dir 'AutoKeys.lnk') (Join-Path $dir "$appName.lnk") -Force }
    }

    # Windows keeps showing the icon it remembers for this exe until it is told to look again.
    try { Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\ie4uinit.exe') -ArgumentList '-show' -WindowStyle Hidden } catch { }

    $run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    $props = Get-ItemProperty $run -ErrorAction SilentlyContinue
    if ($props) {
      foreach ($name in ($props.PSObject.Properties | Where-Object { $_.Value -is [string] -and $_.Value -like '*AutoKeys.ahk*' } | ForEach-Object Name)) {
        Remove-ItemProperty $run -Name $name -ErrorAction SilentlyContinue
      }
    }
    # Start the AutoKeys again right away, and at Windows login, without waiting for the app to open.
    $data = Join-Path $env:APPDATA 'Pixenor AutoKeys'
    $script = Join-Path $data 'AutoKeys.ahk'
    $engine = Join-Path $dest 'resources\ahk\Pixenor AutoKeys Engine.exe'
    if ((Test-Path $script) -and (Test-Path $engine)) {
      $startup = $true
      try { $cfg = Get-Content (Join-Path $data 'autokeys.json') -Raw | ConvertFrom-Json; if ($cfg.settings.startWithWindows -eq $false) { $startup = $false } } catch { }
      if ($startup) { Set-ItemProperty $run -Name 'Pixenor AutoKeys' -Value "`"$engine`" `"$script`"" }
      Start-Process -FilePath $engine -ArgumentList "`"$script`"" -WorkingDirectory $data
    }

    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\PixenorAutoKeys'
    New-Item $key -Force | Out-Null
    $size = [int]((Get-ChildItem $dest -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
    $uninst = "wscript.exe `"$dest\uninstall.vbs`""
    $vals = @{ DisplayName = $appName; DisplayVersion = $version; Publisher = 'Pixenor';
               DisplayIcon = "$exe,0"; InstallLocation = $dest; UninstallString = $uninst; QuietUninstallString = "$uninst /quiet" }
    foreach ($k in $vals.Keys) { Set-ItemProperty $key -Name $k -Value $vals[$k] }
    Set-ItemProperty $key -Name EstimatedSize -Value $size -Type DWord
    Set-ItemProperty $key -Name NoModify -Value 1 -Type DWord
    Set-ItemProperty $key -Name NoRepair -Value 1 -Type DWord

    $sync.Pct = 100
    $sync.Status = 'Done'
    $sync.Done = $true
  } catch {
    $sync.Error = $_.Exception.Message
  }
}

$ui.BtnInstall.Add_Click({
  $ui.BtnInstall.IsEnabled = $false
  $ui.BtnInstall.Content = 'Installing...'
  $ui.Options.Visibility = 'Collapsed'
  $ui.Progress.Visibility = 'Visible'
  $sync.Busy = $true
  $script:ps = [powershell]::Create()
  [void]$script:ps.AddScript($worker).AddArgument($sync).AddArgument($here).AddArgument($dest).AddArgument([bool]$ui.Desktop.IsChecked).AddArgument($Version).AddArgument($AppName)
  $script:handle = $script:ps.BeginInvoke()
  $timer.Start()
})

$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(80)
$shown = 0.0
$timer.Add_Tick({
  # ease the bar toward the real value so it moves smoothly
  $target = [double]$sync.Pct
  $script:shown = $script:shown + ($target - $script:shown) * 0.35
  $w = $ui.Bar.Parent.ActualWidth
  $ui.Bar.Width = [Math]::Max(0, $w * $script:shown / 100)
  $ui.Percent.Text = ('{0}%' -f [int][Math]::Round($script:shown))
  $ui.Status.Text = $sync.Status
  if ($sync.Error) {
    $timer.Stop(); $sync.Busy = $false
    $ui.Progress.Visibility = 'Collapsed'
    $ui.Error.Text = "Setup could not finish: $($sync.Error)"
    $ui.Error.Visibility = 'Visible'
    $ui.BtnInstall.Content = 'Try again'; $ui.BtnInstall.IsEnabled = $true
    $sync.Error = $null
  } elseif ($sync.Done -and $script:shown -gt 99) {
    $timer.Stop(); $sync.Busy = $false
    $ui.Progress.Visibility = 'Collapsed'
    $ui.BtnInstall.Visibility = 'Collapsed'
    $ui.DoneButtons.Visibility = 'Visible'
    $ui.DoneBadge.Visibility = 'Visible'
    $ui.Heading.Text = 'You are all set'
    $ui.Sub.Text = "$AppName is installed. Your AutoKeys start with Windows and keep working in the background."
  }
})

[void]$win.ShowDialog()
