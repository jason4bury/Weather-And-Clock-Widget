<#
.SYNOPSIS
    Weather and Clock Widget - A small desktop panel with the time, the date and a free weather forecast.

.DESCRIPTION
    PowerShell/WPF tool for showing the time and a free Open-Meteo weather forecast on the desktop.

    A small panel with no frame that sits on the desktop: the time and date, the weather now (with
    what it feels like, the wind and humidity), the next six hours and the next five days. The forecast
    comes from Open-Meteo (https://open-meteo.com: free, no key, open data under CC BY 4.0) every
    15 minutes, in the background so the clock never stops. Drag it anywhere; right-click for the menu.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Weather and Clock Widget v<version>\" release folders, their zips and
                                        "Weather and Clock Widget.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Weather and Clock Widget

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Weather and Clock Widget v<version>".
$script:AppName     = 'Weather and Clock Widget'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for showing the time and a free Open-Meteo weather forecast on the desktop'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Weather-And-Clock-Widget'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Weather-And-Clock-Widget'   # taskbar ID; the shortcut made by New-WeatherAndClockWidgetShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Weather and Clock Widget v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own, so data kept there would be left behind by the next
       version). WCW_DATA_DIR overrides it (for tests). #>
    if ($env:WCW_DATA_DIR) { return $env:WCW_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:CachePath    = Join-Path $script:DataDir 'forecast.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look       = 'System'   # Light, Dark or System (the same as Windows)
        Place      = ''         # the place chosen in Settings, with its county or state, country and map position
        Area       = ''
        Country    = ''
        Latitude   = ''
        Longitude  = ''
        TempUnit   = 'C'        # C or F
        WindUnit   = 'mph'      # mph, kmh or ms
        Clock      = '24'       # 24 or 12
        Seconds    = 'False'
        Size       = 'Medium'   # Small, Medium, Large, Extra large
        Background = '100'      # how solid the background is, in %
        Compact    = 'False'    # True hides the next hours and days
        OnTop      = 'False'
        Taskbar    = 'False'
        Position   = ''         # where it was last: left,top
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  The light and dark shades are worked out from it. (WCW_PREVIEW_ACCENT is only for making colour previews.)
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no theme setting in the registry: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:AccentColour = '#7B4A2E'   # Chocolate, picked by Jason 2026-12-14
if ($env:WCW_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:WCW_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#858B9D'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('PocDwm' -as [type])) { Add-Type -Namespace '' -Name 'PocDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][PocDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Weather-And-Clock-Widget.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Accent}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0" TextWrapping="Wrap" Foreground="{Soft}">Weather data by <Hyperlink x:Name="AboutMeteo" Foreground="{Accent}" NavigateUri="https://open-meteo.com/">Open-Meteo.com</Hyperlink> (CC BY 4.0), free and with no key.</TextBlock>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Weather-And-Clock-Widget.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and the last forecast: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutMeteo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Weather and Clock Widget is a small panel on your desktop with the time, the date and the weather where you are: what it's like now, the next six hours and the next five days. The forecast comes free from Open-Meteo.com, with no account or key, and is fetched again every 15 minutes.
## Choosing your place
The first time it starts, Settings opens: type your town or city, press Find, pick the right one from the list (it shows the county or state and the country, so you can tell places with the same name apart) and press Save.
## Moving it and the menu
- Drag the widget anywhere with the mouse; it opens in the same place next time.
- A click without moving it opens Open-Meteo's page for your place in your web browser, with a chart of the temperature and the chance of rain for the days ahead.
- When the mouse is over it, three small buttons show at the bottom: get the forecast now, Settings, and more (Help, About and Close).
- Right-clicking it shows the same menu, and also lets you open that Open-Meteo page, hide or show the next hours and days, and keep it on top of other windows.
- F5 gets the forecast now and F1 opens this Help.

=== The weather
## The weather
- The big picture and number are the weather and temperature now, with what it feels like, the wind and the humidity; under the temperature are today's highest and lowest.
- Hold the mouse over the place name to see sunrise and sunset.
- The next hours row shows the chance of rain when it's 10% or more.
- The days row shows each day's highest and, under it, lowest.
- Hold the mouse over any hour or day for more.
## When the internet is down
If the internet is down, it keeps showing the last forecast and says how old it is, and tries again every 5 minutes.
If Open-Meteo doesn't answer within 15 seconds (getting the forecast or finding a place), the widget stops waiting and says so.

=== More
## Settings
- Your place.
- Celsius or Fahrenheit; mph, km/h or m/s for the wind.
- 24-hour (14:30) or 12-hour (2:30 pm) for the clock, with or without seconds, which is also used for the next hours and for sunrise and sunset.
- The size (Small to Extra large), and how see-through the background is.
- Whether to show the next hours and days; always on top; whether it has a button on the taskbar.
- Whether it starts when Windows starts (a shortcut in your Startup folder, nothing else is changed).
- The look (Light, Dark or the same as Windows, used from the next start).
Settings stays open after Save, so you can change something else; Close shuts it.
## Where your settings are kept
On this PC in %APPDATA%\Weather and Clock Widget: settings.json and forecast.json (the last forecast). About shows the full path. The only thing sent anywhere is your place's map position, to Open-Meteo, to get the forecast.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}


#region WEATHER
# ---------------------------------------------------------------------------
#  The forecast: Open-Meteo (free, no key, open data under CC BY 4.0).
#  https://open-meteo.com - weather codes are the WMO ones.
# ---------------------------------------------------------------------------
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:UK  = [Globalization.CultureInfo]::GetCultureInfo('en-GB')

$script:WmoText = @{
    0 = 'Clear sky'; 1 = 'Mainly clear'; 2 = 'Partly cloudy'; 3 = 'Cloudy'
    45 = 'Fog'; 48 = 'Freezing fog'
    51 = 'Light drizzle'; 53 = 'Drizzle'; 55 = 'Heavy drizzle'; 56 = 'Freezing drizzle'; 57 = 'Freezing drizzle'
    61 = 'Light rain'; 63 = 'Rain'; 65 = 'Heavy rain'; 66 = 'Freezing rain'; 67 = 'Heavy freezing rain'
    71 = 'Light snow'; 73 = 'Snow'; 75 = 'Heavy snow'; 77 = 'Snow grains'
    80 = 'Light showers'; 81 = 'Showers'; 82 = 'Heavy showers'; 85 = 'Snow showers'; 86 = 'Heavy snow showers'
    95 = 'Thunderstorm'; 96 = 'Thunderstorm with hail'; 99 = 'Thunderstorm with hail'
}

function Get-Now {
    <# The time now (WCW_NOW sets a made-up time, for tests and screenshots). #>
    if ($env:WCW_NOW) { $d = [datetime]::MinValue; if ([datetime]::TryParseExact($env:WCW_NOW, 'yyyy-MM-ddTHH:mm:ss', $script:Inv, 'None', [ref]$d)) { return $d } }
    return Get-Date
}

function Get-WeatherKind([int]$Code, [bool]$Day = $true) {
    <# Which picture a weather code gets. #>
    if ($Code -le 1) { if ($Day) { return 'sun' } else { return 'moon' } }
    if ($Code -eq 2) { if ($Day) { return 'partsun' } else { return 'partmoon' } }
    if ($Code -eq 3) { return 'cloud' }
    if ($Code -in 45, 48) { return 'fog' }
    if ($Code -in 51, 53, 55) { return 'drizzle' }
    if ($Code -in 56, 57, 66, 67) { return 'sleet' }
    if ($Code -in 61, 63, 65, 80, 81, 82) { return 'rain' }
    if ($Code -in 71, 73, 75, 77, 85, 86) { return 'snow' }
    if ($Code -ge 95) { return 'thunder' }
    return 'cloud'
}

# The weather pictures, drawn (not an icon font), on a 24 x 24 grid.
$script:IconInk = if ($script:Dark) {
    @{ Sun = '#F5B942'; Moon = '#DCE3EE'; Cloud = '#8C97AA'; CloudBack = '#5F6A7D'; Rain = '#5AA2FF'; Snow = '#E8F1FF'; Bolt = '#F5B942'; Fog = '#9AA2B1' }
} else {
    @{ Sun = '#F2A516'; Moon = '#7C8AA5'; Cloud = '#B5C0CF'; CloudBack = '#8E9AAD'; Rain = '#2F7BE8'; Snow = '#7FB2EA'; Bolt = '#E8A010'; Fog = '#8A93A3' }
}
$script:IconParts = @{
    Sun   = '<Ellipse Canvas.Left="7.2" Canvas.Top="7.2" Width="9.6" Height="9.6" Fill="{Sun}"/><Path Stroke="{Sun}" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M12,1.8 L12,4.6 M12,19.4 L12,22.2 M1.8,12 L4.6,12 M19.4,12 L22.2,12 M4.8,4.8 L6.8,6.8 M17.2,17.2 L19.2,19.2 M4.8,19.2 L6.8,17.2 M17.2,6.8 L19.2,4.8"/>'
    Moon  = '<Path Fill="{Moon}" Data="M14.5,3 A9,9 0 1 0 21,15.5 A7,7 0 0 1 14.5,3 Z"/>'
    Cloud = '<Path Fill="{Cloud}" Data="M7,19 H17.5 A4.5,4.5 0 0 0 17.5,10 A6,6 0 0 0 6,11.5 A3.75,3.75 0 0 0 7,19 Z"/>'
    Back  = '<Path Fill="{CloudBack}" Data="M7,19 H17.5 A4.5,4.5 0 0 0 17.5,10 A6,6 0 0 0 6,11.5 A3.75,3.75 0 0 0 7,19 Z"/>'
}
function Get-IconXaml([string]$Kind) {
    <# The XAML for one weather picture. #>
    $p = $script:IconParts
    $small = { param($inner, $x, $y, $s) "<Canvas><Canvas.RenderTransform><TransformGroup><ScaleTransform ScaleX=`"$s`" ScaleY=`"$s`"/><TranslateTransform X=`"$x`" Y=`"$y`"/></TransformGroup></Canvas.RenderTransform>$inner</Canvas>" }
    $up = { param($inner) "<Canvas><Canvas.RenderTransform><TranslateTransform Y=`"-3.2`"/></Canvas.RenderTransform>$inner</Canvas>" }
    $body = switch ($Kind) {
        'sun'      { $p.Sun }
        'moon'     { $p.Moon }
        'partsun'  { (& $small $p.Sun -1 -1 0.68) + (& $small $p.Cloud 3.2 3.6 0.86) }
        'partmoon' { (& $small $p.Moon 0 -1 0.68) + (& $small $p.Cloud 3.2 3.6 0.86) }
        'cloud'    { (& $small $p.Back -3 -3 0.8) + (& $small $p.Cloud 2.5 2 0.9) }
        'fog'      { (& $up $p.Cloud) + '<Path Stroke="{Fog}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M4,19.5 L20,19.5 M6,22.5 L18,22.5"/>' }
        'drizzle'  { (& $up $p.Cloud) + '<Path Stroke="{Rain}" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M8.5,19 L8,20.5 M12.5,20 L12,21.5 M16.5,19 L16,20.5"/>' }
        'rain'     { (& $up $p.Cloud) + '<Path Stroke="{Rain}" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M8.5,18.5 L7,22.5 M12.5,18.5 L11,22.5 M16.5,18.5 L15,22.5"/>' }
        'sleet'    { (& $up $p.Cloud) + '<Path Stroke="{Rain}" StrokeThickness="1.9" StrokeStartLineCap="Round" StrokeEndLineCap="Round" Data="M8.5,18.5 L7,22.5 M16.5,18.5 L15,22.5"/><Ellipse Canvas.Left="10.3" Canvas.Top="19" Width="3" Height="3" Fill="{Snow}"/>' }
        'snow'     { (& $up $p.Cloud) + '<Ellipse Canvas.Left="6.5" Canvas.Top="18.6" Width="3" Height="3" Fill="{Snow}"/><Ellipse Canvas.Left="10.5" Canvas.Top="20.4" Width="3" Height="3" Fill="{Snow}"/><Ellipse Canvas.Left="14.5" Canvas.Top="18.6" Width="3" Height="3" Fill="{Snow}"/>' }
        'thunder'  { (& $up $p.Cloud) + '<Path Fill="{Bolt}" Data="M12.6,14.5 L8.8,20 L11.6,20 L10.6,23.8 L15.2,17.6 L12.4,17.6 L13.6,14.5 Z"/>' }
        default    { $p.Cloud }
    }
    foreach ($k in $script:IconInk.Keys) { $body = $body.Replace("{$k}", $script:IconInk[$k]) }
    return "<Viewbox xmlns=`"http://schemas.microsoft.com/winfx/2006/xaml/presentation`" Stretch=`"Uniform`"><Canvas Width=`"24`" Height=`"24`">$body</Canvas></Viewbox>"
}
$script:IconCache = @{}
function New-WeatherIcon([string]$Kind, [double]$Size) {
    if (-not $script:IconCache.ContainsKey($Kind)) { $script:IconCache[$Kind] = Get-IconXaml $Kind }
    $v = [Windows.Markup.XamlReader]::Parse($script:IconCache[$Kind])
    $v.Width = $Size; $v.Height = $Size
    return $v
}

function Get-ForecastUrl {
    $s = $script:Settings
    $q = @(
        "latitude=$($s.Latitude)", "longitude=$($s.Longitude)",
        'current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,wind_speed_10m,is_day',
        'hourly=temperature_2m,weather_code,precipitation_probability,is_day',
        'daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset',
        'timezone=auto', 'forecast_days=6'
    )
    if ($s.TempUnit -eq 'F') { $q += 'temperature_unit=fahrenheit' }
    $q += $(switch ($s.WindUnit) { 'mph' { 'wind_speed_unit=mph' } 'ms' { 'wind_speed_unit=ms' } default { 'wind_speed_unit=kmh' } })
    return 'https://api.open-meteo.com/v1/forecast?' + ($q -join '&')
}

# Gets a web page as text, giving up after 15 seconds if the server doesn't answer (or stops sending).
# A script block so the background fetch can run the same code; a time-out throws a TimeoutException with a plain message.
$script:WebTimeoutSec = 15
$script:GetWebText = {
    param($Url, $Agent, $Seconds)
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $req = [Net.HttpWebRequest][Net.WebRequest]::Create($Url)
    $req.UserAgent = $Agent
    $req.Timeout = $Seconds * 1000            # waiting for the answer to start
    $req.ReadWriteTimeout = $Seconds * 1000   # waiting for each part of it
    try {
        $resp = $req.GetResponse()
        try {
            $reader = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
            try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $resp.Close() }
    } catch {
        $e = $_.Exception; while ($e.InnerException -and -not ($e -is [Net.WebException] -or $e -is [IO.IOException])) { $e = $e.InnerException }
        $timedOut = ($e -is [Net.WebException] -and $e.Status -eq [Net.WebExceptionStatus]::Timeout) -or ($e -is [IO.IOException] -and $e.InnerException -is [Net.Sockets.SocketException] -and $e.InnerException.SocketErrorCode -eq 'TimedOut')
        if ($timedOut) { throw (New-Object TimeoutException("Open-Meteo didn't answer within $Seconds seconds. Check your connection, then try again.", $_.Exception)) }
        throw
    }
}

$script:Fetch = $null
function Start-ForecastFetch {
    <# Asks Open-Meteo for the forecast in the background, so the clock never stops. Receive-ForecastFetch picks the answer up. #>
    if (-not (Test-HasPlace)) { return }
    if ($script:Fetch) { return }
    if ($env:WCW_FORECAST_FILE) {
        # Tests and screenshots: a saved answer instead of the internet.
        Complete-Forecast ([IO.File]::ReadAllText($env:WCW_FORECAST_FILE)) $null
        return
    }
    $ps = [powershell]::Create()
    [void]$ps.AddScript([string]$script:GetWebText).AddArgument((Get-ForecastUrl)).AddArgument("WeatherAndClockWidget/$script:AppVersion").AddArgument($script:WebTimeoutSec)
    $script:Fetch = @{ PS = $ps; Handle = $ps.BeginInvoke(); Started = Get-Date }
    Set-Updated 'Getting the forecast...'
}
function Receive-ForecastFetch {
    <# Called by the timer: takes the answer once it's in. The fetch gives up by itself after 15 seconds; this is a safety net in case it doesn't. #>
    $f = $script:Fetch
    if (-not $f) { return }
    if (-not $f.Handle.IsCompleted) {
        if (((Get-Date) - $f.Started).TotalSeconds -gt ($script:WebTimeoutSec + 10)) {
            $f.PS.Stop(); $f.PS.Dispose(); $script:Fetch = $null
            Complete-Forecast $null "Open-Meteo didn't answer within $($script:WebTimeoutSec) seconds. Check your connection, then try again."
        }
        return
    }
    $script:Fetch = $null
    try {
        $out = $f.PS.EndInvoke($f.Handle)
        $err = if ($f.PS.Streams.Error.Count) { $f.PS.Streams.Error[0].Exception.Message } else { $null }
        $text = if ($out.Count) { [string]$out[0] } else { $null }
        Complete-Forecast $text $err
    } catch {
        $m = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        $t = $_.Exception; while ($t -and -not ($t -is [TimeoutException])) { $t = $t.InnerException }
        if ($t) { Write-AppLog "Forecast: $(if ($t.InnerException) { $t.InnerException.Message })"; $m = $t.Message }
        Complete-Forecast $null $m
    } finally { $f.PS.Dispose() }
}
function Complete-Forecast([string]$Text, [string]$Problem) {
    if ($Text) {
        try {
            $j = $Text | ConvertFrom-Json
            if (-not $j.current) { throw 'the answer had no weather in it' }
            $script:Forecast = $j
            $script:ForecastAt = Get-Now
            $script:ForecastProblem = $null
            Save-ForecastCache $Text
        } catch { $Problem = "The forecast couldn't be read: $($_.Exception.Message)" }
    }
    if ($Problem) {
        $script:ForecastProblem = $Problem
        Write-AppLog "Forecast: $Problem"
    }
    Show-Weather
}

function Save-ForecastCache([string]$Text) {
    $c = [ordered]@{ At = $script:ForecastAt.ToString('yyyy-MM-ddTHH:mm:ss'); Place = $script:Settings.Place; Latitude = $script:Settings.Latitude; Longitude = $script:Settings.Longitude
        TempUnit = $script:Settings.TempUnit; WindUnit = $script:Settings.WindUnit; Answer = $Text }
    try { ConvertTo-Json -InputObject ([pscustomobject]$c) -Depth 3 | Set-Content -LiteralPath $script:CachePath -Encoding UTF8 }
    catch { Write-AppLog "forecast.json couldn't be saved: $($_.Exception.Message)" }
}
function Read-ForecastCache {
    <# The last forecast, so the widget has something to show straight away (and when the internet is down). #>
    $script:Forecast = $null
    if (-not (Test-Path -LiteralPath $script:CachePath)) { return }
    try {
        $c = Get-Content -LiteralPath $script:CachePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $s = $script:Settings
        if ($c.Latitude -ne $s.Latitude -or $c.Longitude -ne $s.Longitude -or $c.TempUnit -ne $s.TempUnit -or $c.WindUnit -ne $s.WindUnit) { return }
        $script:Forecast = $c.Answer | ConvertFrom-Json
        $script:ForecastAt = [datetime]::ParseExact($c.At, 'yyyy-MM-ddTHH:mm:ss', $script:Inv)
    } catch { Write-AppLog "forecast.json couldn't be read: $($_.Exception.Message)" }
}

function Test-HasPlace { return ($script:Settings.Latitude -and $script:Settings.Longitude) }
function Get-TempText($Value) {
    if ($null -eq $Value -or "$Value" -eq '') { return '-' }
    return "$([Math]::Round([double]$Value))$([char]0xB0)"
}
function Get-WindText($Value) {
    if ($null -eq $Value) { return '' }
    $unit = switch ($script:Settings.WindUnit) { 'mph' { 'mph' } 'ms' { 'm/s' } default { 'km/h' } }
    return "$([Math]::Round([double]$Value)) $unit"
}
function Get-ForecastTime([string]$Text) { return [datetime]::ParseExact($Text, 'yyyy-MM-ddTHH:mm', $script:Inv) }
#endregion WEATHER

#region PLACES
# ---------------------------------------------------------------------------
#  Finding a place: Open-Meteo's place search (also free, no key).
# ---------------------------------------------------------------------------
function Get-PlaceSearchUrl([string]$Name) {
    # WCW_GEOCODE_URL lets tests use a stand-in server instead of Open-Meteo.
    $base = if ($env:WCW_GEOCODE_URL) { $env:WCW_GEOCODE_URL } else { 'https://geocoding-api.open-meteo.com/v1/search' }
    return $base + '?count=10&language=en&format=json&name=' + [Uri]::EscapeDataString($Name)
}
function Find-Place([string]$Name) {
    <# Places that match a name, waiting for the answer (the Settings window uses Start-PlaceSearch instead, so it doesn't freeze). #>
    $json = if ($env:WCW_PLACES_FILE) { [IO.File]::ReadAllText($env:WCW_PLACES_FILE) } else {
        & $script:GetWebText (Get-PlaceSearchUrl $Name) "WeatherAndClockWidget/$script:AppVersion" $script:WebTimeoutSec
    }
    return @(ConvertFrom-PlaceAnswer $json)
}
function ConvertFrom-PlaceAnswer([string]$Json) {
    <# Places in Open-Meteo's answer: Name, Area (county or state), Country, Latitude, Longitude, Text. #>
    $j = $Json | ConvertFrom-Json
    return @(foreach ($r in @($j.results)) {
            if (-not $r -or $null -eq $r.latitude) { continue }
            $area = @($r.admin2, $r.admin1) | Where-Object { $_ -and $_ -ne $r.name } | Select-Object -First 1
            [pscustomobject]@{
                Name = [string]$r.name; Area = [string]$area; Country = [string]$r.country
                Latitude = ([double]$r.latitude).ToString('0.####', $script:Inv); Longitude = ([double]$r.longitude).ToString('0.####', $script:Inv)
                Text = (@($r.name, $area, $r.country) | Where-Object { $_ }) -join ', '
            }
        })
}

# Searches left running when Settings was closed: told to stop, then tidied by the widget's timer once they have.
$script:LeftSearches = New-Object System.Collections.ArrayList
function Start-PlaceSearch([string]$Name) {
    <# Starts the place look-up in the background, the same way as the forecast. Receive-PlaceSearch picks the answer up. #>
    $ps = [powershell]::Create()
    [void]$ps.AddScript([string]$script:GetWebText).AddArgument((Get-PlaceSearchUrl $Name)).AddArgument("WeatherAndClockWidget/$script:AppVersion").AddArgument($script:WebTimeoutSec)
    return @{ PS = $ps; Handle = $ps.BeginInvoke(); Started = Get-Date; Name = $Name }
}
function Receive-PlaceSearch($Search) {
    <# $null while still waiting; otherwise @{ Places; Problem } and the search is tidied away. Gives up 10 seconds after the 15-second limit as a safety net. #>
    if (-not $Search.Handle.IsCompleted) {
        if (((Get-Date) - $Search.Started).TotalSeconds -le ($script:WebTimeoutSec + 10)) { return $null }
        Stop-PlaceSearch $Search
        return @{ Places = @(); Problem = "Open-Meteo didn't answer within $($script:WebTimeoutSec) seconds. Check your connection, then try again." }
    }
    try {
        $out = $Search.PS.EndInvoke($Search.Handle)
        if ($Search.PS.Streams.Error.Count) { throw $Search.PS.Streams.Error[0].Exception }
        $text = if ($out.Count) { [string]$out[0] } else { '' }
        return @{ Places = @(ConvertFrom-PlaceAnswer $text); Problem = $null }
    } catch {
        $te = $_.Exception; while ($te -and -not ($te -is [TimeoutException])) { $te = $te.InnerException }
        if ($te) {
            Write-AppLog "Find place: $($te.Message) $(if ($te.InnerException) { $te.InnerException.Message })"
            return @{ Places = @(); Problem = $te.Message }
        }
        $m = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        Write-AppLog "Find place: $m"
        return @{ Places = @(); Problem = "Couldn't look it up: $m Is the internet on?" }
    } finally { $Search.PS.Dispose() }
}
function Stop-PlaceSearch($Search) {
    <# Tells a search to stop without waiting for it (a look-up can take up to 15 seconds to give up). #>
    try { [void]$Search.PS.BeginStop($null, $null); [void]$script:LeftSearches.Add($Search) }
    catch { Write-AppLog "Find place: couldn't stop the search: $($_.Exception.Message)" }
}
function Clear-LeftSearch {
    <# Called by the widget's timer: disposes stopped searches once they have finished. #>
    foreach ($s in @($script:LeftSearches)) {
        if (-not $s.Handle.IsCompleted) { continue }
        try { $s.PS.Dispose() } catch { Write-Verbose 'Search already tidied.' }   # best effort: it has stopped either way
        $script:LeftSearches.Remove($s)
    }
}
#endregion PLACES

#region STARTUP
# ---------------------------------------------------------------------------
#  Start with Windows: a shortcut in the Startup folder (no admin, nothing else changed).
# ---------------------------------------------------------------------------
function Get-StartupLink {
    $dir = if ($env:WCW_STARTUP_DIR) { $env:WCW_STARTUP_DIR } else { [Environment]::GetFolderPath('Startup') }
    return (Join-Path $dir "$script:AppName.lnk")
}
function Test-StartWithWindows { return (Test-Path -LiteralPath (Get-StartupLink)) }
function Set-StartWithWindows([bool]$On) {
    $link = Get-StartupLink
    if (-not $On) { if (Test-Path -LiteralPath $link) { Remove-Item -LiteralPath $link -Force }; return }
    $maker = Join-Path $script:ProgramDir 'New-WeatherAndClockWidgetShortcut.ps1'
    if (-not (Test-Path -LiteralPath $maker)) { throw "New-WeatherAndClockWidgetShortcut.ps1 isn't next to the app, so the shortcut can't be made." }
    & $maker -ScriptPath $PSCommandPath -ShortcutPath $link | Out-Null
}
#endregion STARTUP


#region SETTINGS
# ---------------------------------------------------------------------------
#  Settings: the place, units, the clock, size, see-through, on top, taskbar, start with Windows, look.
# ---------------------------------------------------------------------------
$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="860" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,6,22,16">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="26"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="Your place" Style="{StaticResource Section}"/>
        <TextBlock x:Name="StPlaceNow" TextWrapping="Wrap" Margin="0,0,0,8"/>
        <DockPanel>
          <Button x:Name="BtnFind" DockPanel.Dock="Right" Content="Find" Margin="6,0,0,0" MinWidth="70"/>
          <TextBox x:Name="StFind" Style="{StaticResource ClearBox}" ToolTip="A town, city or village, such as Bristol"/>
        </DockPanel>
        <ListBox x:Name="StPlaces" Style="{StaticResource MiniList}" Height="190" Margin="0,8,0,0" DisplayMemberPath="Text"/>
        <TextBlock x:Name="StFindNote" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,6,0,0"
                   Text="Type the name of a town or city and press Find, then pick the right one from the list."/>
        <TextBlock Text="Units" Style="{StaticResource Section}"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="120"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid.RowDefinitions><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
          <TextBlock Text="Temperature" VerticalAlignment="Center"/>
          <StackPanel Grid.Column="1" Orientation="Horizontal">
            <RadioButton x:Name="StC" Content="Celsius" GroupName="Temp" Margin="0,4,18,4"/>
            <RadioButton x:Name="StF" Content="Fahrenheit" GroupName="Temp" Margin="0,4,0,4"/>
          </StackPanel>
          <TextBlock Grid.Row="1" Text="Wind" VerticalAlignment="Center"/>
          <StackPanel Grid.Row="1" Grid.Column="1" Orientation="Horizontal">
            <RadioButton x:Name="StMph" Content="mph" GroupName="Wind" Margin="0,4,18,4"/>
            <RadioButton x:Name="StKmh" Content="km/h" GroupName="Wind" Margin="0,4,18,4"/>
            <RadioButton x:Name="StMs" Content="m/s" GroupName="Wind" Margin="0,4,0,4"/>
          </StackPanel>
        </Grid>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="The clock" Style="{StaticResource Section}"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="St24" Content="24-hour (14:30)" GroupName="Clock" Margin="0,4,18,4"/>
          <RadioButton x:Name="St12" Content="12-hour (2:30 pm)" GroupName="Clock" Margin="0,4,0,4"/>
        </StackPanel>
        <CheckBox x:Name="StSeconds" Content="Show the seconds" Margin="0,6,0,0"/>
        <TextBlock Text="The widget" Style="{StaticResource Section}"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="120"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Grid.RowDefinitions><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
          <TextBlock Text="Size" VerticalAlignment="Center"/>
          <ComboBox x:Name="StSize" Grid.Column="1" Margin="0,3"/>
          <TextBlock Grid.Row="1" Text="Background" VerticalAlignment="Center"/>
          <ComboBox x:Name="StSolid" Grid.Row="1" Grid.Column="1" Margin="0,3"/>
        </Grid>
        <CheckBox x:Name="StForecast" Content="Show the next hours and days" Margin="0,10,0,0"/>
        <CheckBox x:Name="StOnTop" Content="Always on top of other windows" Margin="0,8,0,0"/>
        <CheckBox x:Name="StTaskbar" Content="Show it on the taskbar" Margin="0,8,0,0"/>
        <CheckBox x:Name="StStartup" Content="Start it when Windows starts" Margin="0,8,0,0"/>
        <TextBlock Text="Look" Style="{StaticResource Section}"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,18,0"/>
          <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,18,0"/>
          <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
        </StackPanel>
        <TextBlock Text="The look is used the next time the widget starts." Foreground="{Soft}" FontSize="12" Margin="0,8,0,0"/>
      </StackPanel>
    </Grid>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

$script:Sizes = [ordered]@{ Small = 0.85; Medium = 1.0; Large = 1.2; 'Extra large' = 1.45 }
$script:Solids = [ordered]@{ 'Solid' = 100; 'A little see-through' = 88; 'See-through' = 74; 'Very see-through' = 58 }

function Get-PlaceText {
    $s = $script:Settings
    if (-not (Test-HasPlace)) { return 'Not chosen yet.' }
    return (@($s.Place, $s.Area, $s.Country) | Where-Object { $_ }) -join ', '
}

function Show-Settings {
    <# Settings: stays open after Save (house rule); Close shuts it. #>
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = "$script:AppName Settings"
    $f = @{}
    foreach ($n in 'StPlaceNow', 'BtnFind', 'StFind', 'StPlaces', 'StFindNote', 'StC', 'StF', 'StMph', 'StKmh', 'StMs', 'St24', 'St12', 'StSeconds', 'StSize', 'StSolid',
                   'StForecast', 'StOnTop', 'StTaskbar', 'StStartup', 'StLight', 'StDark', 'StSystem', 'StMessage', 'BtnSave', 'BtnClose') { $f[$n] = $w.FindName($n) }
    $s = $script:Settings
    $f.StPlaceNow.Text = "Now: $(Get-PlaceText)"
    if ($s.TempUnit -eq 'F') { $f.StF.IsChecked = $true } else { $f.StC.IsChecked = $true }
    switch ($s.WindUnit) { 'kmh' { $f.StKmh.IsChecked = $true } 'ms' { $f.StMs.IsChecked = $true } default { $f.StMph.IsChecked = $true } }
    if ($s.Clock -eq '12') { $f.St12.IsChecked = $true } else { $f.St24.IsChecked = $true }
    $f.StSeconds.IsChecked = ($s.Seconds -eq 'True')
    foreach ($k in $script:Sizes.Keys) { [void]$f.StSize.Items.Add($k) }
    $f.StSize.SelectedItem = if ($script:Sizes.Contains($s.Size)) { $s.Size } else { 'Medium' }
    foreach ($k in $script:Solids.Keys) { [void]$f.StSolid.Items.Add($k) }
    $f.StSolid.SelectedItem = @($script:Solids.Keys | Where-Object { "$($script:Solids[$_])" -eq $s.Background })[0]
    if (-not $f.StSolid.SelectedItem) { $f.StSolid.SelectedIndex = 0 }
    $f.StForecast.IsChecked = ($s.Compact -ne 'True')
    $f.StOnTop.IsChecked = ($s.OnTop -eq 'True')
    $f.StTaskbar.IsChecked = ($s.Taskbar -eq 'True')
    $f.StStartup.IsChecked = Test-StartWithWindows
    switch ($s.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'Light' { $f.StLight.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }
    $state = @{ Pick = $null; Search = $null }
    $showPlaces = {
        param($r, [string]$Problem, [string]$Name)
        $f.BtnFind.IsEnabled = $true
        if ($Problem) { $f.StFindNote.Text = $Problem; return }
        $f.StPlaces.ItemsSource = $r
        $f.StFindNote.Text = if ($r.Count) { "$($r.Count) found. Pick the right one, then press Save." } else { "Nothing called $Name was found. Check the spelling, or try a bigger town nearby." }
        if ($r.Count -eq 1) { $f.StPlaces.SelectedIndex = 0 }
    }
    # The look-up runs in the background; this timer checks for the answer, so Settings never freezes while it waits.
    $searchTimer = New-Object Windows.Threading.DispatcherTimer
    $searchTimer.Interval = [TimeSpan]::FromMilliseconds(200)
    $searchTimer.Add_Tick({
            Invoke-Safely {
                $sr = $state.Search
                if (-not $sr) { $searchTimer.Stop(); return }
                $res = Receive-PlaceSearch $sr
                if (-not $res) { return }
                $state.Search = $null; $searchTimer.Stop()
                & $showPlaces $res.Places $res.Problem $sr.Name
            }
        })
    $find = {
        if ($state.Search) { return }   # already searching
        $t = $f.StFind.Text.Trim()
        if (-not $t) { $f.StFindNote.Text = 'Type a town or city first.'; $f.StFind.Focus() | Out-Null; return }
        if ($env:WCW_PLACES_FILE) {
            # Tests and screenshots: a saved answer instead of the internet.
            & $showPlaces @(Find-Place $t) $null $t
            return
        }
        $f.BtnFind.IsEnabled = $false
        $f.StFindNote.Text = 'Searching...'
        $state.Search = Start-PlaceSearch $t
        $searchTimer.Start()
    }
    $f.BtnFind.Add_Click({ Invoke-Safely $find })
    $f.StFind.Add_KeyDown({ param($sd, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely $find } })
    $w.Add_Closed({
            Invoke-Safely {
                $searchTimer.Stop()
                if ($state.Search) { Stop-PlaceSearch $state.Search; $state.Search = $null }   # closed mid-search: let it stop by itself
            }
        })
    $f.StPlaces.Add_SelectionChanged({ $state.Pick = $f.StPlaces.SelectedItem; if ($state.Pick) { $f.StFindNote.Text = "Picked $($state.Pick.Text). Press Save to use it." } })
    $f.BtnClose.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            $msg = @()
            if ($state.Pick) {
                $s.Place = $state.Pick.Name; $s.Area = $state.Pick.Area; $s.Country = $state.Pick.Country
                $s.Latitude = $state.Pick.Latitude; $s.Longitude = $state.Pick.Longitude
                $f.StPlaceNow.Text = "Now: $(Get-PlaceText)"
                $state.Pick = $null; $f.StPlaces.ItemsSource = $null; $f.StFind.Text = ''
                $f.StFindNote.Text = 'Type the name of a town or city and press Find, then pick the right one from the list.'
            }
            $s.TempUnit = if ($f.StF.IsChecked) { 'F' } else { 'C' }
            $s.WindUnit = if ($f.StKmh.IsChecked) { 'kmh' } elseif ($f.StMs.IsChecked) { 'ms' } else { 'mph' }
            $s.Clock = if ($f.St12.IsChecked) { '12' } else { '24' }
            $s.Seconds = "$([bool]$f.StSeconds.IsChecked)"
            $s.Size = [string]$f.StSize.SelectedItem
            $s.Background = "$($script:Solids[[string]$f.StSolid.SelectedItem])"
            $s.Compact = "$(-not [bool]$f.StForecast.IsChecked)"
            $s.OnTop = "$([bool]$f.StOnTop.IsChecked)"
            $s.Taskbar = "$([bool]$f.StTaskbar.IsChecked)"
            $s.Look = if ($f.StDark.IsChecked) { 'Dark' } elseif ($f.StLight.IsChecked) { 'Light' } else { 'System' }
            try { if ([bool]$f.StStartup.IsChecked -ne (Test-StartWithWindows)) { Set-StartWithWindows ([bool]$f.StStartup.IsChecked) } }
            catch { $msg += "Start with Windows couldn't be changed: $($_.Exception.Message)" }
            Save-AppSetting
            Update-WidgetLook
            Read-ForecastCache
            Show-Weather
            $script:NextFetch = [datetime]::MinValue   # fetch now, with the new place or units
            $f.StMessage.Foreground = Get-Brush $(if ($msg.Count) { 'Bad' } else { 'Good' })
            $f.StMessage.Text = if ($msg.Count) { $msg -join ' ' } elseif ($s.Look -ne $script:StartLook) { 'Saved. The new look is used the next time the widget starts.' } else { 'Saved.' }
        })
    $w.Add_ContentRendered({ if (-not (Test-HasPlace)) { $f.StFind.Focus() | Out-Null } })
    [void]$w.ShowDialog()
}
#endregion SETTINGS

#region WIDGET
# ---------------------------------------------------------------------------
#  The widget: a small panel with no frame. Drag it anywhere; right-click for the menu.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" ResizeMode="NoResize" SizeToContent="WidthAndHeight"
        ShowInTaskbar="False" FontFamily="Segoe UI" FontSize="13" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="Tiny" TargetType="Button" BasedOn="{StaticResource Icon}">
      <Setter Property="Padding" Value="6,4"/><Setter Property="Margin" Value="4,0,0,0"/><Setter Property="FontSize" Value="11"/>
    </Style>
  </Window.Resources>
  <Border x:Name="Root" Margin="12" CornerRadius="14" BorderBrush="{Line}" BorderThickness="1" Padding="20,14,20,12">
    <Border.Effect><DropShadowEffect BlurRadius="16" ShadowDepth="2" Opacity="0.28"/></Border.Effect>
    <StackPanel Width="350">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" VerticalAlignment="Center" Margin="10,0,0,0">
          <TextBlock x:Name="TxtDay" FontSize="16" FontWeight="SemiBold" Foreground="{Accent}" HorizontalAlignment="Right"/>
          <TextBlock x:Name="TxtDate" FontSize="13" Foreground="{Soft}" HorizontalAlignment="Right"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <TextBlock x:Name="TxtTime" FontSize="52" FontWeight="Light"/>
          <TextBlock x:Name="TxtSec" FontSize="20" FontWeight="Light" Foreground="{Soft}" VerticalAlignment="Bottom" Margin="4,0,0,11"/>
          <TextBlock x:Name="TxtAmPm" FontSize="18" Foreground="{Soft}" VerticalAlignment="Bottom" Margin="6,0,0,12"/>
        </StackPanel>
      </DockPanel>
      <Border Height="2" CornerRadius="1" Background="{Accent}" Margin="0,6,0,12"/>
      <Grid x:Name="NowPanel">
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <ContentControl x:Name="IconNow" Width="62" Height="62" Margin="0,0,14,0" VerticalAlignment="Center"/>
        <StackPanel Grid.Column="1" VerticalAlignment="Center">
          <TextBlock x:Name="TxtCondition" FontSize="16" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
          <TextBlock x:Name="TxtDetails" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,2,0,0"/>
          <TextBlock x:Name="TxtPlace" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
        </StackPanel>
        <StackPanel Grid.Column="2" VerticalAlignment="Center" Margin="10,0,0,0">
          <TextBlock x:Name="TxtTemp" FontSize="42" FontWeight="Light" HorizontalAlignment="Right"/>
          <TextBlock x:Name="TxtHighLow" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Right" Margin="0,-4,0,0"/>
        </StackPanel>
      </Grid>
      <StackPanel x:Name="NoPlacePanel" Visibility="Collapsed">
        <TextBlock Text="Where are you? Pick your town or city for the weather." TextWrapping="Wrap" Foreground="{Soft}"/>
        <Button x:Name="BtnChoosePlace" Content="Choose your place..." Style="{StaticResource Accent}" HorizontalAlignment="Left" Margin="0,10,0,0"/>
      </StackPanel>
      <StackPanel x:Name="MorePanel">
        <UniformGrid x:Name="HoursGrid" Columns="6" Margin="0,14,0,0"/>
        <Border Height="1" Background="{Line}" Margin="0,10,0,10"/>
        <UniformGrid x:Name="DaysGrid" Columns="5"/>
      </StackPanel>
      <DockPanel Margin="0,10,0,0">
        <StackPanel x:Name="HoverBar" DockPanel.Dock="Right" Orientation="Horizontal" Visibility="Hidden">
          <Button x:Name="BtnRefresh" Style="{StaticResource Tiny}" Content="&#xE72C;" ToolTip="Get the forecast now"/>
          <Button x:Name="BtnSettings" Style="{StaticResource Tiny}" Content="&#xE713;" ToolTip="Settings"/>
          <Button x:Name="BtnMenu" Style="{StaticResource Tiny}" Content="&#xE712;" ToolTip="More: Help, About, Close"/>
        </StackPanel>
        <TextBlock x:Name="TxtUpdated" Foreground="{Soft}" FontSize="11" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </StackPanel>
  </Border>
</Window>
'@

function Update-Clock {
    $ui = $script:UI
    $n = Get-Now
    if ($script:Settings.Clock -eq '12') {
        $ui.TxtTime.Text = $n.ToString('h:mm', $script:Inv)
        $ui.TxtAmPm.Text = $n.ToString('tt', $script:Inv).ToLowerInvariant(); $ui.TxtAmPm.Visibility = 'Visible'
    } else { $ui.TxtTime.Text = $n.ToString('HH:mm', $script:Inv); $ui.TxtAmPm.Visibility = 'Collapsed' }
    $ui.TxtSec.Text = $n.ToString('ss', $script:Inv)
    $ui.TxtSec.Visibility = if ($script:Settings.Seconds -eq 'True') { 'Visible' } else { 'Collapsed' }
    $ui.TxtDay.Text = $n.ToString('dddd', $script:UK)
    $ui.TxtDate.Text = $n.ToString('d MMMM yyyy', $script:UK)
}

function Set-Updated([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtUpdated.Text = $Text
    $ui.TxtUpdated.Foreground = Get-Brush $Tone
}

function Get-HourText([datetime]$T) {
    if ($script:Settings.Clock -eq '12') { return $T.ToString('h tt', $script:Inv).ToLowerInvariant() }
    return $T.ToString('HH:mm', $script:Inv)
}

function New-Cell([string]$Top, [string]$Kind, [string]$Main, [string]$Under, [string]$UnderTone = 'Soft', [string]$Tip) {
    <# One column of the hours or days row: label, picture, temperature, and a small line under it. #>
    $sp = New-Object Windows.Controls.StackPanel
    $sp.HorizontalAlignment = 'Center'
    if ($Tip) { $sp.ToolTip = $Tip }
    $a = New-Object Windows.Controls.TextBlock; $a.Text = $Top; $a.FontSize = 12; $a.Foreground = Get-Brush 'Soft'; $a.HorizontalAlignment = 'Center'
    [void]$sp.Children.Add($a)
    $i = New-WeatherIcon $Kind 28; $i.Margin = '0,4,0,3'; [void]$sp.Children.Add($i)
    $b = New-Object Windows.Controls.TextBlock; $b.Text = $Main; $b.FontSize = 14; $b.FontWeight = 'SemiBold'; $b.HorizontalAlignment = 'Center'
    [void]$sp.Children.Add($b)
    if ($Under) { $c = New-Object Windows.Controls.TextBlock; $c.Text = $Under; $c.FontSize = 11; $c.Foreground = Get-Brush $UnderTone; $c.HorizontalAlignment = 'Center'; [void]$sp.Children.Add($c) }
    return $sp
}

function Show-Weather {
    <# Fills the panel from $script:Forecast (or says what's missing). #>
    $ui = $script:UI
    if (-not $ui) { return }
    $has = Test-HasPlace
    $ui.NoPlacePanel.Visibility = if ($has) { 'Collapsed' } else { 'Visible' }
    $fc = $script:Forecast
    $ui.NowPanel.Visibility = if ($has -and $fc) { 'Visible' } else { 'Collapsed' }
    $ui.MorePanel.Visibility = if ($has -and $fc -and $script:Settings.Compact -ne 'True') { 'Visible' } else { 'Collapsed' }
    if (-not $has) { Set-Updated 'Weather by Open-Meteo.com'; return }
    if (-not $fc) {
        if ($script:ForecastProblem) { Set-Updated "No forecast yet: $($script:ForecastProblem)" 'Bad' } elseif (-not $script:Fetch) { Set-Updated 'No forecast yet.' }
        return
    }
    $c = $fc.current
    $code = [int]$c.weather_code
    $ui.IconNow.Content = New-WeatherIcon (Get-WeatherKind $code ([int]$c.is_day -eq 1)) 62
    $ui.TxtCondition.Text = if ($script:WmoText.ContainsKey($code)) { $script:WmoText[$code] } else { 'Weather' }
    $ui.TxtTemp.Text = Get-TempText $c.temperature_2m
    $ui.TxtDetails.Text = "Feels like $(Get-TempText $c.apparent_temperature)  ·  Wind $(Get-WindText $c.wind_speed_10m)" +
        $(if ($null -ne $c.relative_humidity_2m) { "`nHumidity $([Math]::Round([double]$c.relative_humidity_2m))%" } else { '' })
    $ui.TxtPlace.Text = Get-PlaceText
    $d = $fc.daily
    if ($d -and @($d.time).Count) {
        $ui.TxtHighLow.Text = "$(Get-TempText $d.temperature_2m_max[0]) / $(Get-TempText $d.temperature_2m_min[0])"
        $ui.TxtHighLow.ToolTip = 'Highest and lowest today'
        $rise = Get-ForecastTime $d.sunrise[0]; $set = Get-ForecastTime $d.sunset[0]
        $ui.TxtPlace.ToolTip = "Sunrise $($rise.ToString($(if ($script:Settings.Clock -eq '12') { 'h:mm tt' } else { 'HH:mm' }), $script:Inv).ToLowerInvariant())  ·  sunset $($set.ToString($(if ($script:Settings.Clock -eq '12') { 'h:mm tt' } else { 'HH:mm' }), $script:Inv).ToLowerInvariant())"
    }
    # The next six hours (the forecast's own times, which are the place's local time)
    $ui.HoursGrid.Children.Clear()
    $h = $fc.hourly
    if ($h) {
        $now = Get-ForecastTime $c.time
        $count = 0
        for ($k = 0; $k -lt @($h.time).Count -and $count -lt 6; $k++) {
            $t = Get-ForecastTime $h.time[$k]
            if ($t -le $now) { continue }
            $rain = $h.precipitation_probability[$k]
            $under = if ($null -ne $rain -and [int]$rain -ge 10) { "$rain%" } else { ' ' }
            $hc = [int]$h.weather_code[$k]
            $tip = "$(Get-HourText $t): $(if ($script:WmoText.ContainsKey($hc)) { $script:WmoText[$hc] }), $(Get-TempText $h.temperature_2m[$k])$(if ($null -ne $rain) { ", $rain% chance of rain" })"
            [void]$ui.HoursGrid.Children.Add((New-Cell (Get-HourText $t) (Get-WeatherKind $hc ([int]$h.is_day[$k] -eq 1)) (Get-TempText $h.temperature_2m[$k]) $under 'Accent' $tip))
            $count++
        }
    }
    # Today and the next four days
    $ui.DaysGrid.Children.Clear()
    if ($d) {
        for ($k = 0; $k -lt [Math]::Min(5, @($d.time).Count); $k++) {
            $day = [datetime]::ParseExact($d.time[$k], 'yyyy-MM-dd', $script:Inv)
            $name = if ($k -eq 0) { 'Today' } else { $day.ToString('ddd', $script:UK) }
            $dc = [int]$d.weather_code[$k]
            $rain = $d.precipitation_probability_max[$k]
            $tip = "$($day.ToString('dddd d MMMM', $script:UK)): $(if ($script:WmoText.ContainsKey($dc)) { $script:WmoText[$dc] }), high $(Get-TempText $d.temperature_2m_max[$k]), low $(Get-TempText $d.temperature_2m_min[$k])$(if ($null -ne $rain) { ", $rain% chance of rain" })"
            [void]$ui.DaysGrid.Children.Add((New-Cell $name (Get-WeatherKind $dc) "$(Get-TempText $d.temperature_2m_max[$k])" "$(Get-TempText $d.temperature_2m_min[$k])" 'Soft' $tip))
        }
    }
    $when = $script:ForecastAt.ToString($(if ($script:Settings.Clock -eq '12') { 'h:mm tt' } else { 'HH:mm' }), $script:Inv).ToLowerInvariant()
    if ($script:ForecastAt.Date -ne (Get-Now).Date) { $when = $script:ForecastAt.ToString('d MMM', $script:UK) + ' ' + $when }
    if ($script:ForecastProblem) { Set-Updated "Forecast from $when (couldn't get a newer one just now)" 'Warn' }
    elseif (-not $script:Fetch) { Set-Updated "Updated $when  ·  Weather by Open-Meteo.com" }
}

function Update-WidgetLook {
    <# Size, see-through background, on top and taskbar, from Settings. #>
    $ui = $script:UI; $s = $script:Settings
    $scale = if ($script:Sizes.Contains($s.Size)) { $script:Sizes[$s.Size] } else { 1.0 }
    $ui.Root.LayoutTransform = New-Object Windows.Media.ScaleTransform $scale, $scale
    $op = 100; [void][int]::TryParse($s.Background, [ref]$op); $op = [Math]::Max(30, [Math]::Min(100, $op))
    $bg = Get-Brush 'Card'; $bg.Opacity = $op / 100.0
    $ui.Root.Background = $bg
    $script:Window.Topmost = ($s.OnTop -eq 'True')
    $script:Window.ShowInTaskbar = ($s.Taskbar -eq 'True')
    $ui.MorePanel.Visibility = if ((Test-HasPlace) -and $script:Forecast -and $s.Compact -ne 'True') { 'Visible' } else { 'Collapsed' }
    Update-Clock
}

function Save-Position {
    $w = $script:Window
    $script:Settings.Position = '{0},{1}' -f [int]$w.Left, [int]$w.Top
    Save-AppSetting
}

function Get-MeteoPage {
    <# Open-Meteo's page for this place: it draws the next days' temperature and chance of rain as a chart. #>
    if (-not (Test-HasPlace)) { return '' }
    $u = "https://open-meteo.com/en/docs?latitude=$($script:Settings.Latitude)&longitude=$($script:Settings.Longitude)&hourly=temperature_2m,precipitation_probability,precipitation&timezone=auto"
    if ($script:Settings.TempUnit -eq 'F') { $u += '&temperature_unit=fahrenheit' }
    return $u
}

function Open-MeteoPage {
    $u = Get-MeteoPage
    if ($u) { Start-Process $u } else { Invoke-Safely { Show-Settings } }
}

function Show-WidgetMenu([Windows.FrameworkElement]$Anchor) {
    <# The right-click menu (also the ... button). #>
    $menu = New-Object Windows.Controls.ContextMenu
    $rd = New-Object Windows.ResourceDictionary; $rd.MergedDictionaries.Add($script:Window.Resources); $menu.Resources = $rd
    $tick = [char]0x2713
    $items = @(
        @('Get the forecast now', { $script:NextFetch = [datetime]::MinValue }),
        @('Open this forecast on Open-Meteo.com', { Open-MeteoPage }),
        @($(if ($script:Settings.Compact -eq 'True') { 'Show the next hours and days' } else { 'Hide the next hours and days' }), { $script:Settings.Compact = "$($script:Settings.Compact -ne 'True')"; Save-AppSetting; Update-WidgetLook; Show-Weather }),
        @("$(if ($script:Settings.OnTop -eq 'True') { "$tick " })Always on top", { $script:Settings.OnTop = "$($script:Settings.OnTop -ne 'True')"; Save-AppSetting; Update-WidgetLook }),
        @('Settings...', { Invoke-Safely { Show-Settings } }),
        @('Help', { Show-Help }),
        @('About', { Show-About -Owner $script:Window }),
        @('Close the widget', { $script:Window.Close() })
    )
    foreach ($it in $items) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $it[0]; $mi.Tag = $it[1]
        $mi.Add_Click({ & $this.Tag })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Anchor
    $menu.IsOpen = $true
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}
#endregion WIDGET

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
$script:StartLook = $script:Settings.Look
$script:NextFetch = [datetime]::MinValue
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version (shown on the taskbar and in Alt+Tab)
    $ui = @{}
    foreach ($n in 'Root', 'TxtDay', 'TxtDate', 'TxtTime', 'TxtSec', 'TxtAmPm', 'NowPanel', 'IconNow', 'TxtCondition', 'TxtDetails', 'TxtPlace', 'TxtTemp', 'TxtHighLow',
                   'NoPlacePanel', 'BtnChoosePlace', 'MorePanel', 'HoursGrid', 'DaysGrid', 'HoverBar', 'BtnRefresh', 'BtnSettings', 'BtnMenu', 'TxtUpdated') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    Read-ForecastCache
    Update-WidgetLook
    Show-Weather

    # Where it was last left (if that's still on a screen), else the top right of the main screen.
    $pos = @("$($script:Settings.Position)" -split ',' | Where-Object { $_ -ne '' })
    $placed = $false
    if ($pos.Count -eq 2) {
        $l = [double]$pos[0]; $t = [double]$pos[1]
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        if ($l -ge $vl - 100 -and $t -ge $vt - 50 -and $l + 150 -le $vl + $vw -and $t + 100 -le $vt + $vh) { $window.Left = $l; $window.Top = $t; $placed = $true }
    }
    $window.WindowStartupLocation = 'Manual'
    if (-not $placed) { $window.Left = -10000; $window.Top = -10000 }

    # Drag anywhere to move it; right-click for the menu; the small buttons show while the mouse is over it.
    # Drag to move it; a click that doesn't move it opens this forecast on Open-Meteo.com.
    $ui.Root.Add_MouseLeftButtonDown({ param($s, $e)
            if ($e.OriginalSource -is [Windows.Controls.Primitives.ButtonBase]) { return }
            $l = $window.Left; $t = $window.Top
            try { $window.DragMove() } catch { Write-Verbose 'Not dragged.' }
            if ([Math]::Abs($window.Left - $l) -lt 3 -and [Math]::Abs($window.Top - $t) -lt 3) { if ($e.ClickCount -lt 2) { Open-MeteoPage } }
            else { Save-Position }
        })
    $ui.Root.Add_MouseRightButtonUp({ param($s, $e) $e.Handled = $true; Show-WidgetMenu $ui.Root })
    $ui.Root.Add_MouseEnter({ $ui.HoverBar.Visibility = 'Visible' })
    $ui.Root.Add_MouseLeave({ $ui.HoverBar.Visibility = 'Hidden' })
    $ui.BtnRefresh.Add_Click({ $script:NextFetch = [datetime]::MinValue })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnChoosePlace.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnMenu.Add_Click({ Show-WidgetMenu $ui.BtnMenu })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } elseif ($e.Key -eq 'F5') { $e.Handled = $true; $script:NextFetch = [datetime]::MinValue } })

    # One timer: the clock every half second, a new forecast every 15 minutes (and straight after the PC wakes up).
    $script:LastTick = Get-Date
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(500)
    $timer.Add_Tick({
            try {
                Update-Clock
                $now = Get-Date
                if (($now - $script:LastTick).TotalMinutes -gt 2) { $script:NextFetch = [datetime]::MinValue }   # woke from sleep
                $script:LastTick = $now
                Receive-ForecastFetch
                if ($script:LeftSearches.Count) { Clear-LeftSearch }
                if ($now -ge $script:NextFetch -and -not $script:Fetch) {
                    $script:NextFetch = $now.AddMinutes($(if ($script:ForecastProblem) { 5 } else { 15 }))
                    Start-ForecastFetch
                }
            } catch { Write-AppLog "Timer: $($_.Exception.Message)" }
        })
    $window.Add_ContentRendered({
            if ($window.Left -le -9000) {
                $area = [Windows.SystemParameters]::WorkArea
                $window.Left = $area.Right - $window.ActualWidth - 8; $window.Top = $area.Top + 8
            }
            $timer.Start()
            if (-not (Test-HasPlace) -and -not $env:WCW_TEST_HOOK) { Invoke-Safely { Show-Settings } }
            if ($env:WCW_TEST_HOOK) { Invoke-Safely { . $env:WCW_TEST_HOOK } }
        })
    $window.Add_Closing({ $timer.Stop(); if ($script:Fetch) { try { $script:Fetch.PS.Stop(); $script:Fetch.PS.Dispose() } catch { Write-Verbose 'Fetch already done.' } }; Save-AppSetting })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
