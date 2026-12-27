<#
.SYNOPSIS
    VM Launcher - Your VirtualBox, VMware and Hyper-V virtual machines in one list: start, stop and snapshot them.

.DESCRIPTION
    PowerShell/WPF tool for starting and managing virtual machines.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "VM Launcher v<version>\" release folders, their zips and
                                        "VM Launcher.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\VM Launcher

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "VM Launcher v<version>".
$script:AppName     = 'VM Launcher'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for starting and managing virtual machines'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/VM-Launcher'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.VM-Launcher'   # taskbar ID; the shortcut made by New-VMLauncherShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\VM Launcher v<version>\ (or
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
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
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
        Look = 'Light'
        Folders = @()            # extra folders of VMware machines
        Window = ''              # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'Folders') { $s.Folders = @($p.Value | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    # Folders is always written as a list (one folder must not turn into a plain string).
    $o = [pscustomobject]@{ Look = $script:Settings.Look; Folders = [object[]]@($script:Settings.Folders | Where-Object { $_ }); Window = $script:Settings.Window }
    try { ConvertTo-Json -InputObject $o -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}
# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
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
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#182024'; Line = '#2A363C'; ScrollThumb = '#2A363C'; Ink = '#E4ECEF'; Soft = '#97A7AE'; Accent = '#3B8FD1'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Hover = '#202B30'; Select = '#1D3A52'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#151C1F' }
} else {
    @{ Page = '#F3F6F8'; Card = '#FFFFFF'; Line = '#D7DFE4'; ScrollThumb = '#7C8E99'; Ink = '#1A2329'; Soft = '#56656E'; Accent = '#1F68A8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF3F8'; Select = '#D6E6F4'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#E9EFF3' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('VmlDwm' -as [type])) { Add-Type -Namespace '' -Name 'VmlDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][VmlDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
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
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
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
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'VM-Launcher.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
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
VM Launcher shows your virtual machines from VirtualBox, VMware Workstation and Hyper-V in one list, so you can start and stop them, and take snapshots, without opening each program. It uses each program's own tools (VBoxManage, vmrun, Hyper-V's PowerShell commands), so the machines stay exactly as those programs keep them.
## The list
Every machine shows its name, which program it belongs to, its system (such as Windows 11, 64-bit), memory, processors, snapshots, and what it's doing now:
- Running (green).
- Paused (amber).
- Saved or Suspended (blue: it carries on from where it was when started).
- Off.
The list is kept up to date every few seconds; Look again asks the programs for their machines straight away (after adding a machine, say).
Each program has a tab of its own (VirtualBox, VMware, Hyper-V), with how many machines it has; All shows every machine under a heading for each program. Show picks All or Running only. Find shows only the machines with all the words you type; Clear empties it.

=== Using machines
## Starting and stopping
- Start opens the machine in its own window. Start in background runs it without a window (VirtualBox and VMware), handy for a server you reach over the network.
- Shut down asks the system inside to shut down properly, as if you'd pressed the power button.
- Turn off cuts the power straight away: anything unsaved inside is lost, so you're asked first.
- Pause freezes it where it is (Resume carries on).
- Save state puts it away with everything as it is (VMware calls this Suspend), so the next Start carries on from there.
## Snapshots
A snapshot keeps the machine exactly as it is now, so you can go back to it later (before trying an update, say). Pick a machine to see its snapshots on the right.
- Take snapshot... asks for a name.
- Go back to it returns the machine to the snapshot you pick; anything since is lost, so you're asked first. VirtualBox only goes back while the machine is off or saved.

=== More
## Finding machines
- VirtualBox machines are the ones VirtualBox has registered.
- VMware machines are the ones in VMware Workstation's library; Add folder... adds a folder whose VMware machines (.vmx files) aren't in it, and Remove folder takes it off the list again (the machines aren't touched).
- Hyper-V machines are listed when Hyper-V is turned on in Windows; managing them needs administrator rights, so start VM Launcher as administrator (or be in the Hyper-V Administrators group) to use them.
Open in VirtualBox (or VMware) opens the machine's own program, for settings VM Launcher doesn't change. Show folder opens the folder the machine's files are in.
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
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
'@.Replace('STYLES', $script:Styles)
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

#region CORE
# ---------------------------------------------------------------------------
#  A list row that updates itself when it changes (C#)
# ---------------------------------------------------------------------------
if (-not ('VmlCore.Machine' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;

namespace VmlCore {
public class Machine : INotifyPropertyChanged {
    public event PropertyChangedEventHandler PropertyChanged;
    public void Raise(string n) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(n)); }
    string state, info, name; object stateBrush;
    public string Platform { get; set; }
    public string Id { get; set; }
    public string Name { get { return name ?? ""; } set { name = value; Raise("Name"); } }
    public string Path { get; set; }
    public string Folder { get; set; }
    public string Os { get; set; }
    public int MemoryMB { get; set; }
    public int Cpus { get; set; }
    public int Snapshots { get; set; }
    /// <summary>Running, Paused, Saved (Suspended in VMware), Off, or something odd the program reported.</summary>
    public string State { get { return state ?? ""; } set { state = value; Raise("State"); Raise("IsRunning"); } }
    public bool IsRunning { get { return state == "Running" || state == "Paused"; } }
    public object StateBrush { get { return stateBrush; } set { stateBrush = value; Raise("StateBrush"); } }
    public object PlatformBrush { get; set; }
    public string Info { get { return info ?? ""; } set { info = value; Raise("Info"); } }
}
}
'@
}
#endregion CORE

#region PROVIDERS
# ---------------------------------------------------------------------------
#  Talking to VirtualBox, VMware and Hyper-V. Kept in one script block so it
#  can run in the background too (listing takes a moment).
# ---------------------------------------------------------------------------
$script:ProviderScript = {
    function Find-VBoxManage {
        if ($env:VM_LAUNCHER_VBOXMANAGE) { return $env:VM_LAUNCHER_VBOXMANAGE }
        foreach ($d in @($env:VBOX_MSI_INSTALL_PATH, "$env:ProgramFiles\Oracle\VirtualBox")) { if ($d -and (Test-Path -LiteralPath (Join-Path $d 'VBoxManage.exe'))) { return (Join-Path $d 'VBoxManage.exe') } }
        $c = Get-Command VBoxManage.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.Source } else { return $null }
    }
    function Find-Vmrun {
        if ($env:VM_LAUNCHER_VMRUN) { return $env:VM_LAUNCHER_VMRUN }
        foreach ($d in @("${env:ProgramFiles(x86)}\VMware\VMware Workstation", "$env:ProgramFiles\VMware\VMware Workstation", "${env:ProgramFiles(x86)}\VMware\VMware Player", "$env:ProgramFiles\VMware\VMware Player")) {
            if ($d -and (Test-Path -LiteralPath (Join-Path $d 'vmrun.exe'))) { return (Join-Path $d 'vmrun.exe') }
        }
        $c = Get-Command vmrun.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.Source } else { return $null }
    }
    function Invoke-Tool([string]$Exe, [string[]]$ToolArgs) {
        $out = & $Exe @ToolArgs 2>&1 | ForEach-Object { "$_" }
        return [pscustomobject]@{ Code = $LASTEXITCODE; Lines = @($out); Text = (@($out) -join "`n").Trim() }
    }
    function ConvertTo-OsName([string]$Os) {
        # "Windows11_64" or "windows11-64" -> "Windows 11 (64-bit)"
        if (-not $Os) { return '' }
        $bits = ''
        if ($Os -match '(?i)[_-]?64$') { $bits = ' (64-bit)'; $Os = $Os -replace '(?i)[_-]?64$', '' }
        # VMware's own names for some Windows versions.
        $Os = $Os -replace '(?i)^windows9srv', 'Windows Server 2016' -replace '(?i)^windows9', 'Windows 10' -replace '(?i)^winxppro|^winxphome', 'Windows XP' -replace '(?i)^windows7srv', 'Windows Server 2008 R2' -replace '(?i)^windows8', 'Windows 8'
        $Os = $Os -creplace '(?<=[a-z])(?=[A-Z0-9])', ' ' -replace '[_-]', ' '
        $Os = ($Os -replace '(?i)^windows', 'Windows' -replace '(?i)^ubuntu', 'Ubuntu' -replace '(?i)^debian', 'Debian' -replace '(?i)^other', 'Other' -replace '\s+', ' ').Trim()
        if ($Os.Length) { $Os = $Os.Substring(0, 1).ToUpperInvariant() + $Os.Substring(1) }
        return "$Os$bits"
    }

    # ---- VirtualBox ----
    function Get-VBoxMachines {
        $vb = Find-VBoxManage
        if (-not $vb) { return }
        $list = Invoke-Tool $vb @('list', 'vms')
        foreach ($l in $list.Lines) {
            if ($l -notmatch '^"(.*)"\s+\{([0-9a-fA-F-]+)\}') { continue }
            $id = $Matches[2]; $listName = $Matches[1]
            $info = @{}; $snaps = 0
            foreach ($k in (Invoke-Tool $vb @('showvminfo', $id, '--machinereadable')).Lines) {
                if ($k -match '^"?([^"=]+)"?="?(.*?)"?$') {
                    $key = $Matches[1]; $val = $Matches[2]
                    if ($key -like 'SnapshotName*') { $snaps++ } elseif (-not $info.ContainsKey($key)) { $info[$key] = $val }
                }
            }
            $state = switch ($info['VMState']) { 'running' { 'Running' } 'paused' { 'Paused' } 'saved' { 'Saved' } 'poweroff' { 'Off' } 'aborted' { 'Off' } default { (Get-Culture).TextInfo.ToTitleCase("$($info['VMState'])") } }
            $cfg = $info['CfgFile']
            [pscustomobject]@{ Platform = 'VirtualBox'; Id = $id; Name = $(if ($info['name']) { $info['name'] } else { $listName }); State = $state
                Os = (ConvertTo-OsName $info['ostype']); MemoryMB = [int]("0$($info['memory'])"); Cpus = [int]("0$($info['cpus'])"); Snapshots = $snaps
                Path = $cfg; Folder = $(if ($cfg) { Split-Path -Parent $cfg } else { '' }) }
        }
    }

    # ---- VMware ----
    function Read-Vmx([string]$Path) {
        $h = @{}
        try { foreach ($l in [IO.File]::ReadAllLines($Path)) { if ($l -match '^\s*([^=#\s]+)\s*=\s*"(.*)"\s*$') { $h[$Matches[1].ToLowerInvariant()] = $Matches[2] } } } catch { Write-Verbose "unreadable $Path" }
        return $h
    }
    function Get-VmwarePaths([string[]]$Folders) {
        $paths = New-Object Collections.Generic.List[string]
        $inv = if ($env:VM_LAUNCHER_VMWARE_INVENTORY) { $env:VM_LAUNCHER_VMWARE_INVENTORY } else { Join-Path $env:APPDATA 'VMware\inventory.vmls' }
        if (Test-Path -LiteralPath $inv) {
            foreach ($l in [IO.File]::ReadAllLines($inv)) { if ($l -match '^\s*vmlist\d+\.config\s*=\s*"(.+\.vmx)"') { if (-not $paths.Contains($Matches[1])) { $paths.Add($Matches[1]) } } }
        }
        foreach ($f in @($Folders)) {
            if (-not $f -or -not (Test-Path -LiteralPath $f)) { continue }
            foreach ($v in @(Get-ChildItem -LiteralPath $f -Filter '*.vmx' -Recurse -File -ErrorAction SilentlyContinue)) { if (-not $paths.Contains($v.FullName)) { $paths.Add($v.FullName) } }
        }
        return $paths
    }
    function Get-VmwareMachines([string[]]$Folders) {
        $vr = Find-Vmrun
        $paths = Get-VmwarePaths $Folders
        if (-not $paths.Count) { return }
        $running = @()
        if ($vr) { $running = @((Invoke-Tool $vr @('-T', 'ws', 'list')).Lines | Where-Object { $_ -match '\.vmx\s*$' } | ForEach-Object { $_.Trim() }) }
        foreach ($p in $paths) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            $h = Read-Vmx $p
            $dir = Split-Path -Parent $p
            $state = if ($running -contains $p) { 'Running' } elseif (@(Get-ChildItem -LiteralPath $dir -Filter '*.vmss' -File -ErrorAction SilentlyContinue).Count) { 'Suspended' } else { 'Off' }
            $snaps = 0
            $vmsd = [IO.Path]::ChangeExtension($p, '.vmsd')
            if (Test-Path -LiteralPath $vmsd) { $snaps = @(Select-String -LiteralPath $vmsd -Pattern '^snapshot\d+\.uid\s*=' -ErrorAction SilentlyContinue).Count }
            [pscustomobject]@{ Platform = 'VMware'; Id = $p; Name = $(if ($h['displayname']) { $h['displayname'] } else { [IO.Path]::GetFileNameWithoutExtension($p) }); State = $state
                Os = (ConvertTo-OsName $h['guestos']); MemoryMB = [int]("0$($h['memsize'])"); Cpus = [int]("0$(if ($h['numvcpus']) { $h['numvcpus'] } else { 1 })"); Snapshots = $snaps
                Path = $p; Folder = $dir }
        }
    }

    # ---- Hyper-V ----
    function Get-HyperVMachines {
        if (-not (Get-Command Get-VM -ErrorAction SilentlyContinue)) { return }
        try { $vms = @(Get-VM -ErrorAction Stop) } catch { [pscustomobject]@{ Platform = 'Hyper-V'; Error = $_.Exception.Message }; return }
        foreach ($v in $vms) {
            $state = switch ("$($v.State)") { 'Running' { 'Running' } 'Paused' { 'Paused' } 'Saved' { 'Saved' } 'Off' { 'Off' } default { "$($v.State)" } }
            $snaps = 0; try { $snaps = @(Get-VMSnapshot -VM $v -ErrorAction Stop).Count } catch { $snaps = 0 }
            [pscustomobject]@{ Platform = 'Hyper-V'; Id = "$($v.VMId)"; Name = $v.Name; State = $state; Os = "Generation $($v.Generation)"
                MemoryMB = [int]($v.MemoryStartup / 1MB); Cpus = [int]$v.ProcessorCount; Snapshots = $snaps; Path = "$($v.Path)"; Folder = "$($v.Path)" }
        }
    }

    # ---- Doing things ----
    function Invoke-MachineAction([string]$Platform, [string]$Id, [string]$Action, [string]$Arg) {
        <# Start / StartHidden / Shutdown / TurnOff / Pause / Resume / Save / Snapshot <name> / Restore <name>. Returns @{ Ok; Text }. #>
        switch ($Platform) {
            'VirtualBox' {
                $vb = Find-VBoxManage
                $a = switch ($Action) {
                    'Start' { @('startvm', $Id, '--type', 'gui') }
                    'StartHidden' { @('startvm', $Id, '--type', 'headless') }
                    'Shutdown' { @('controlvm', $Id, 'acpipowerbutton') }
                    'TurnOff' { @('controlvm', $Id, 'poweroff') }
                    'Pause' { @('controlvm', $Id, 'pause') }
                    'Resume' { @('controlvm', $Id, 'resume') }
                    'Save' { @('controlvm', $Id, 'savestate') }
                    'Snapshot' { @('snapshot', $Id, 'take', $Arg) }
                    'Restore' { @('snapshot', $Id, 'restore', $Arg) }
                }
                $r = Invoke-Tool $vb $a
                return [pscustomobject]@{ Ok = ($r.Code -eq 0); Text = $r.Text }
            }
            'VMware' {
                $vr = Find-Vmrun
                if (-not $vr) { return [pscustomobject]@{ Ok = $false; Text = 'vmrun (part of VMware Workstation) was not found.' } }
                $a = switch ($Action) {
                    'Start' { @('-T', 'ws', 'start', $Id, 'gui') }
                    'StartHidden' { @('-T', 'ws', 'start', $Id, 'nogui') }
                    'Shutdown' { @('-T', 'ws', 'stop', $Id, 'soft') }
                    'TurnOff' { @('-T', 'ws', 'stop', $Id, 'hard') }
                    'Pause' { @('-T', 'ws', 'pause', $Id) }
                    'Resume' { @('-T', 'ws', 'unpause', $Id) }
                    'Save' { @('-T', 'ws', 'suspend', $Id, 'soft') }
                    'Snapshot' { @('-T', 'ws', 'snapshot', $Id, $Arg) }
                    'Restore' { @('-T', 'ws', 'revertToSnapshot', $Id, $Arg) }
                }
                $r = Invoke-Tool $vr $a
                return [pscustomobject]@{ Ok = ($r.Code -eq 0 -and $r.Text -notmatch '^Error'); Text = $r.Text }
            }
            'Hyper-V' {
                try {
                    $v = Get-VM -Id $Id -ErrorAction Stop
                    switch ($Action) {
                        'Start' { Start-VM -VM $v -ErrorAction Stop; try { Start-Process vmconnect.exe -ArgumentList 'localhost', "`"$($v.Name)`"" } catch { Write-Verbose 'no vmconnect' } }
                        'StartHidden' { Start-VM -VM $v -ErrorAction Stop }
                        'Shutdown' { Stop-VM -VM $v -Force -ErrorAction Stop }
                        'TurnOff' { Stop-VM -VM $v -TurnOff -Force -ErrorAction Stop }
                        'Pause' { Suspend-VM -VM $v -ErrorAction Stop }
                        'Resume' { Resume-VM -VM $v -ErrorAction Stop }
                        'Save' { Save-VM -VM $v -ErrorAction Stop }
                        'Snapshot' { Checkpoint-VM -VM $v -SnapshotName $Arg -ErrorAction Stop }
                        'Restore' { Restore-VMSnapshot -VMName $v.Name -Name $Arg -Confirm:$false -ErrorAction Stop }
                    }
                    return [pscustomobject]@{ Ok = $true; Text = '' }
                } catch { return [pscustomobject]@{ Ok = $false; Text = $_.Exception.Message } }
            }
        }
    }

    function Get-SnapshotNames([string]$Platform, [string]$Id) {
        switch ($Platform) {
            'VirtualBox' {
                $vb = Find-VBoxManage
                $r = Invoke-Tool $vb @('snapshot', $Id, 'list', '--machinereadable')
                $cur = @($r.Lines | Where-Object { $_ -match '^CurrentSnapshotName="(.*)"' } | ForEach-Object { $Matches[1] })[0]
                foreach ($l in $r.Lines) { if ($l -match '^SnapshotName[-0-9]*="(.*)"') { [pscustomobject]@{ Name = $Matches[1]; Current = ($Matches[1] -eq $cur) } } }
            }
            'VMware' {
                $vr = Find-Vmrun
                if (-not $vr) { return }
                $r = Invoke-Tool $vr @('-T', 'ws', 'listSnapshots', $Id)
                foreach ($l in ($r.Lines | Select-Object -Skip 1)) { if ($l.Trim()) { [pscustomobject]@{ Name = $l.Trim(); Current = $false } } }
            }
            'Hyper-V' {
                try { foreach ($s in @(Get-VMSnapshot -VM (Get-VM -Id $Id) -ErrorAction Stop | Sort-Object CreationTime)) { [pscustomobject]@{ Name = $s.Name; Current = $false } } } catch { Write-Verbose 'no snapshots' }
            }
        }
    }
}
. ([scriptblock]::Create($script:ProviderScript.ToString()))
#endregion PROVIDERS

#region MACHINES
# ---------------------------------------------------------------------------
#  The list, kept up to date in the background
# ---------------------------------------------------------------------------
$script:Machines = New-Object 'System.Collections.ObjectModel.ObservableCollection[VmlCore.Machine]'
$script:Tab = ''   # the program tab showing ('' = All)
$script:PlatformColours = @{ 'VirtualBox' = '#2F7BD8'; 'VMware' = '#6C9A2F'; 'Hyper-V' = '#8A55C9' }

function Get-Folders { return @($script:Settings.Folders | Where-Object { $_ }) }

function Start-Listing([switch]$Quiet) {
    <# Asks each program for its machines in the background. -Quiet: the regular update (no "Looking..." panel). #>
    if ($script:ListJob) { return }
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript($script:ProviderScript.ToString()).AddScript({
        param($Folders)
        @(Get-VBoxMachines) + @(Get-VmwareMachines $Folders) + @(Get-HyperVMachines) | Where-Object { $_ }
        [pscustomobject]@{ Found = [pscustomobject]@{ VirtualBox = [bool](Find-VBoxManage); VMware = [bool](Find-Vmrun); HyperV = [bool](Get-Command Get-VM -ErrorAction SilentlyContinue) } }
    }).AddArgument([string[]](Get-Folders))
    $script:ListJob = @{ PS = $ps; Async = $ps.BeginInvoke(); Quiet = [bool]$Quiet }
    if (-not $Quiet) { $script:UI.WorkPanel.Visibility = 'Visible'; $script:UI.WorkLabel.Text = 'Looking for virtual machines...' }
    $script:ListTimer.Start()
}

function Update-Listing {
    $j = $script:ListJob
    if (-not $j -or -not $j.Async.IsCompleted) { return }
    $script:ListTimer.Stop()
    $script:ListJob = $null
    $found = @()
    try { $found = @($j.PS.EndInvoke($j.Async)) } catch { Write-AppLog "Listing: $($_.Exception.Message)" } finally { $j.PS.Dispose() }
    if (-not $script:ActionJob) { $script:UI.WorkPanel.Visibility = 'Collapsed' }
    $script:Found = @($found | Where-Object { $_.Found } | ForEach-Object { $_.Found })[0]
    $hvError = @($found | Where-Object { $_.Error })[0]
    $keep = $script:UI.LstMachines.SelectedItem
    # Update rows in place (so the list doesn't jump), add new ones, drop gone ones.
    $seen = @{}
    foreach ($f in @($found | Where-Object { $_.Id })) {
        $key = "$($f.Platform)|$($f.Id)"; $seen[$key] = $true
        $m = @($script:Machines | Where-Object { "$($_.Platform)|$($_.Id)" -eq $key })[0]
        if (-not $m) { $m = New-Object VmlCore.Machine; $m.Platform = $f.Platform; $m.Id = $f.Id; $m.PlatformBrush = $script:BrushConv.ConvertFromString($script:PlatformColours[$f.Platform]); $script:Machines.Add($m) }
        $m.Name = $f.Name; $m.Path = $f.Path; $m.Folder = $f.Folder; $m.Os = $f.Os; $m.MemoryMB = $f.MemoryMB; $m.Cpus = $f.Cpus; $m.Snapshots = $f.Snapshots
        $m.State = $f.State; $m.StateBrush = Get-Brush $(switch ($f.State) { 'Running' { 'Good' } 'Paused' { 'Warn' } 'Saved' { 'Accent' } 'Suspended' { 'Accent' } default { 'Soft' } })
        $parts = @(); if ($m.Os) { $parts += $m.Os }
        if ($m.MemoryMB) { $parts += $(if ($m.MemoryMB -ge 1024) { "$([Math]::Round($m.MemoryMB / 1024.0, 1)) GB" } else { "$($m.MemoryMB) MB" }) }
        if ($m.Cpus) { $parts += "$($m.Cpus) processor$(if ($m.Cpus -ne 1) { 's' })" }
        $parts += $(if ($m.Snapshots) { "$($m.Snapshots) snapshot$(if ($m.Snapshots -ne 1) { 's' })" } else { 'no snapshots' })
        $m.Info = $parts -join '  ·  '
    }
    foreach ($m in @($script:Machines)) { if (-not $seen["$($m.Platform)|$($m.Id)"]) { [void]$script:Machines.Remove($m) } }
    Show-Machines
    if ($keep -and $script:Machines.Contains($keep)) { $script:UI.LstMachines.SelectedItem = $keep }
    if ($hvError -and -not $script:HvWarned) { $script:HvWarned = $true; Set-Status 'Hyper-V machines need administrator rights to list: start VM Launcher as administrator to see them.' 'Warn' }
    elseif (-not $j.Quiet) { Set-Status "$($script:Machines.Count) virtual machine$(if ($script:Machines.Count -ne 1) { 's' }) found. The list keeps itself up to date." }
    Show-Detail -KeepSnapshots
}

function Update-Tabs {
    <# All, then a tab for each program that has machines (or is installed). #>
    $ui = $script:UI
    $f = $script:Found
    $tabs = @([pscustomobject]@{ Key = ''; Name = 'All'; Count = $script:Machines.Count; Brush = (Get-Brush 'Soft') })
    foreach ($p in 'VirtualBox', 'VMware', 'Hyper-V') {
        $n = @($script:Machines | Where-Object { $_.Platform -eq $p }).Count
        $installed = $f -and $(switch ($p) { 'VirtualBox' { $f.VirtualBox } 'VMware' { $f.VMware } default { $f.HyperV } })
        if ($n -or $installed) { $tabs += [pscustomobject]@{ Key = $p; Name = $p; Count = $n; Brush = $script:BrushConv.ConvertFromString($script:PlatformColours[$p]) } }
    }
    # Only rebuilt when something changed, so the tabs don't flicker every few seconds.
    $sig = ($tabs | ForEach-Object { "$($_.Key)=$($_.Count)" }) -join ';'
    if ($sig -eq $script:TabSig) { return }
    $script:TabSig = $sig
    $script:TabsLoading = $true
    $ui.LstTabs.ItemsSource = $tabs
    $again = @($tabs | Where-Object { $_.Key -eq $script:Tab })[0]
    if (-not $again) { $script:Tab = ''; $again = $tabs[0] }
    $ui.LstTabs.SelectedItem = $again
    $script:TabsLoading = $false
}

function Set-View {
    <# All: a heading for each program; a program's tab: just its machines. #>
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Machines)
    $view.GroupDescriptions.Clear(); $view.SortDescriptions.Clear()
    if (-not $script:Tab) {
        $view.GroupDescriptions.Add((New-Object Windows.Data.PropertyGroupDescription 'Platform'))
        $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Platform', 'Ascending'))
    }
    $view.SortDescriptions.Add((New-Object ComponentModel.SortDescription 'Name', 'Ascending'))
}

function Show-Machines {
    $ui = $script:UI
    Update-Tabs
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Machines)
    if (-not $view.SortDescriptions.Count) { Set-View }
    $view.Refresh()
    $all = @($script:Machines)
    $run = @($all | Where-Object { $_.IsRunning }).Count
    $parts = @("$($all.Count) machine$(if ($all.Count -ne 1) { 's' })", "$run running")
    foreach ($p in 'VirtualBox', 'VMware', 'Hyper-V') { $n = @($all | Where-Object { $_.Platform -eq $p }).Count; if ($n) { $parts += "$n $p" } }
    $ui.TxtSummary.Text = $parts -join '  ·  '
    $ui.TxtNoMachines.Visibility = if ($all.Count) { 'Collapsed' } else { 'Visible' }
    $f = $script:Found
    $ui.TxtNoMachines.Text = if ($f -and -not ($f.VirtualBox -or $f.VMware -or $f.HyperV)) { 'None of VirtualBox, VMware Workstation or Hyper-V was found on this PC.' } else { 'No virtual machines found. Make one in VirtualBox, VMware or Hyper-V, or Add folder... where VMware machines are kept.' }
    $ui.TxtPrograms.Text = if ($f) { 'Found here: ' + ((@(if ($f.VirtualBox) { 'VirtualBox' }; if ($f.VMware) { 'VMware' }; if ($f.HyperV) { 'Hyper-V' }) | Where-Object { $_ }) -join ', ') } else { '' }
}
#endregion MACHINES

#region ACTIONS
function Start-MachineAction([VmlCore.Machine]$M, [string]$Action, [string]$Arg, [string]$Doing) {
    <# Runs an action in the background (VirtualBox and VMware take a few seconds), then reads the list again. #>
    if ($script:ActionJob -or -not $M) { return }
    $ps = [PowerShell]::Create()
    [void]$ps.AddScript($script:ProviderScript.ToString()).AddScript({ param($P, $I, $A, $X) Invoke-MachineAction $P $I $A $X }).AddArgument($M.Platform).AddArgument($M.Id).AddArgument($Action).AddArgument($Arg)
    $script:ActionJob = @{ PS = $ps; Async = $ps.BeginInvoke(); Machine = $M; Action = $Action; Doing = $Doing; Arg = $Arg }
    $ui = $script:UI
    $ui.WorkPanel.Visibility = 'Visible'; $ui.WorkLabel.Text = "$Doing $($M.Name)..."
    Update-Buttons
    $script:ActionTimer.Start()
}

function Update-MachineAction {
    $j = $script:ActionJob
    if (-not $j -or -not $j.Async.IsCompleted) { return }
    $script:ActionTimer.Stop()
    $script:ActionJob = $null
    $r = $null
    try { $r = @($j.PS.EndInvoke($j.Async))[0] } catch { $r = [pscustomobject]@{ Ok = $false; Text = $_.Exception.Message } } finally { $j.PS.Dispose() }
    $script:UI.WorkPanel.Visibility = 'Collapsed'
    $m = $j.Machine
    Write-AppLog "$($j.Action) $($m.Platform) '$($m.Name)'$(if ($j.Arg) { " ($($j.Arg))" }): $(if ($r.Ok) { 'done' } else { "failed: $($r.Text)" })"
    if ($r -and $r.Ok) {
        $done = switch ($j.Action) { 'Start' { 'started' } 'StartHidden' { 'started in the background' } 'Shutdown' { 'asked to shut down' } 'TurnOff' { 'turned off' } 'Pause' { 'paused' } 'Resume' { 'carrying on' } 'Save' { 'saved' } 'Snapshot' { "snapshot ""$($j.Arg)"" taken" } 'Restore' { "back to ""$($j.Arg)""" } }
        Set-Status "$($m.Name): $done." 'Good'
    } else {
        $why = if ($r) { $r.Text } else { 'no answer' }
        [void](Show-AppMessage "$($m.Name) - that didn't work:`n`n$why")
        Set-Status "$($m.Name): it didn't work." 'Bad'
    }
    if ($j.Action -in 'Snapshot', 'Restore') { $script:SnapsFor = $null }
    Update-Buttons
    Start-Listing -Quiet
}

function Invoke-Action([string]$Action) {
    $m = $script:UI.LstMachines.SelectedItem
    if (-not $m) { return }
    switch ($Action) {
        'TurnOff' { if (-not (Show-AppMessage "Turn off $($m.Name) straight away? It's like pulling the plug: anything not saved inside it is lost.`n`nShut down is the gentle way." 'Turn off' 'Turn off' 'Cancel')) { return } }
    }
    $doing = switch ($Action) { 'Start' { 'Starting' } 'StartHidden' { 'Starting in the background' } 'Shutdown' { 'Shutting down' } 'TurnOff' { 'Turning off' } 'Pause' { 'Pausing' } 'Resume' { 'Resuming' } 'Save' { 'Saving the state of' } }
    Start-MachineAction $m $Action '' $doing
}

function New-Snapshot {
    $m = $script:UI.LstMachines.SelectedItem
    if (-not $m) { return }
    $name = Read-AppText "A name for the snapshot of $($m.Name) (what it's for, say):" 'Take snapshot' ("Snapshot {0}" -f (Get-Date).ToString('d MMM yyyy HH.mm')) 'Take snapshot'
    if (-not $name -or -not $name.Trim()) { return }
    Start-MachineAction $m 'Snapshot' $name.Trim() 'Taking a snapshot of'
}

function Restore-Snapshot {
    $m = $script:UI.LstMachines.SelectedItem
    $s = $script:UI.LstSnapshots.SelectedItem
    if (-not $m -or -not $s) { return }
    if ($m.Platform -eq 'VirtualBox' -and $m.IsRunning) { [void](Show-AppMessage "VirtualBox only goes back to a snapshot while the machine is off or saved. Shut down or Save state $($m.Name) first."); return }
    if (-not (Show-AppMessage "Take $($m.Name) back to the snapshot ""$($s.Name)""?`n`nEverything since that snapshot is lost (unless you take a snapshot of now first)." 'Go back to it' 'Go back to it' 'Cancel')) { return }
    Start-MachineAction $m 'Restore' $s.Name 'Going back to a snapshot of'
}

function Open-InProgram {
    $m = $script:UI.LstMachines.SelectedItem
    if (-not $m) { return }
    switch ($m.Platform) {
        'VirtualBox' { $vb = Find-VBoxManage; $gui = if ($vb) { Join-Path (Split-Path -Parent $vb) 'VirtualBox.exe' }; if ($gui -and (Test-Path -LiteralPath $gui)) { Start-Process $gui } else { Set-Status 'VirtualBox itself was not found.' 'Warn' } }
        'VMware' { $vr = Find-Vmrun; $gui = if ($vr) { Join-Path (Split-Path -Parent $vr) 'vmware.exe' }; if ($gui -and (Test-Path -LiteralPath $gui)) { Start-Process $gui -ArgumentList "`"$($m.Path)`"" } else { Set-Status 'VMware Workstation itself was not found.' 'Warn' } }
        'Hyper-V' { try { Start-Process virtmgmt.msc } catch { Set-Status 'Hyper-V Manager could not be opened.' 'Warn' } }
    }
}
#endregion ACTIONS

#region FOLDERS
function Show-Folders {
    $ui = $script:UI
    $items = @(Get-Folders | ForEach-Object {
        $there = Test-Path -LiteralPath $_
        [pscustomobject]@{ Path = $_; Name = $(if (Split-Path -Leaf $_) { Split-Path -Leaf $_ } else { $_ }); Info = $(if ($there) { $_ } else { "Not found: $_" }); InfoBrush = (Get-Brush $(if ($there) { 'Soft' } else { 'Warn' })) } })
    $ui.LstFolders.ItemsSource = $items
    $ui.TxtNoFolders.Visibility = if ($items.Count) { 'Collapsed' } else { 'Visible' }
    $ui.BtnRemoveFolder.IsEnabled = [bool]$ui.LstFolders.SelectedItem
}

function Add-Folder {
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Choose a folder with VMware virtual machines in it (.vmx files) that VMware''s library doesn''t list. Folders inside it are looked through too.'
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $f = $dlg.SelectedPath.TrimEnd('\'); if ($f.Length -eq 2) { $f += '\' }
    if (@(Get-Folders) -contains $f) { Set-Status 'That folder is on the list already.'; return }
    $script:Settings.Folders = @(Get-Folders) + $f
    Save-AppSetting; Show-Folders; Start-Listing
}

function Remove-Folder {
    $sel = $script:UI.LstFolders.SelectedItem
    if (-not $sel) { return }
    if (-not (Show-AppMessage "Take $($sel.Path) off the list? The machines in it aren't touched." 'Remove folder' 'Remove folder' 'Cancel')) { return }
    $script:Settings.Folders = @(Get-Folders | Where-Object { $_ -ne $sel.Path })
    Save-AppSetting; Show-Folders; Start-Listing
}
#endregion FOLDERS

#region DETAIL
function Show-Detail([switch]$KeepSnapshots) {
    $ui = $script:UI
    $m = $ui.LstMachines.SelectedItem
    $ui.DetailPanel.Visibility = if ($m) { 'Visible' } else { 'Collapsed' }
    $ui.TxtPick.Visibility = if ($m) { 'Collapsed' } else { 'Visible' }
    if (-not $m) { return }
    $ui.DetailPanel.DataContext = $null; $ui.DetailPanel.DataContext = $m
    $ui.TxtFacts.Text = "A $($m.Platform) machine`n$($m.Info)`n$($m.Folder)"
    $ui.BtnOpenProgram.Content = switch ($m.Platform) { 'VirtualBox' { 'Open in VirtualBox' } 'VMware' { 'Open in VMware' } default { 'Open Hyper-V Manager' } }
    Update-Buttons
    # Snapshots are read when a machine is picked (VMware asks vmrun), and again after one is taken or used.
    $key = "$($m.Platform)|$($m.Id)|$($m.Snapshots)"
    if ($KeepSnapshots -and $script:SnapsFor -eq $key) { return }
    $script:SnapsFor = $key
    $snaps = @(Get-SnapshotNames $m.Platform $m.Id)
    $ui.LstSnapshots.ItemsSource = $snaps
    $ui.TxtNoSnapshots.Visibility = if ($snaps.Count) { 'Collapsed' } else { 'Visible' }
    Update-Buttons
}

function Update-Buttons {
    $ui = $script:UI
    $m = $ui.LstMachines.SelectedItem
    $busy = [bool]$script:ActionJob
    $on = $m -and $m.IsRunning
    $ui.BtnStart.IsEnabled = $m -and -not $on -and -not $busy
    $ui.BtnStartHidden.IsEnabled = $m -and -not $on -and -not $busy -and $m.Platform -ne 'Hyper-V'
    $ui.BtnShutdown.IsEnabled = $m -and $m.State -eq 'Running' -and -not $busy
    $ui.BtnTurnOff.IsEnabled = $on -and -not $busy
    $ui.BtnPause.IsEnabled = $on -and -not $busy
    $ui.BtnPause.Content = if ($m -and $m.State -eq 'Paused') { 'Resume' } else { 'Pause' }
    $ui.BtnSave.IsEnabled = $on -and -not $busy
    $ui.BtnSave.Content = if ($m -and $m.Platform -eq 'VMware') { 'Suspend' } else { 'Save state' }
    $ui.BtnSnapshot.IsEnabled = $m -and -not $busy
    $ui.BtnRestore.IsEnabled = $m -and $ui.LstSnapshots.SelectedItem -and -not $busy
}
#endregion DETAIL

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="780" MinWidth="980" MinHeight="560" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock x:Name="TxtPrograms" Foreground="{Soft}" FontSize="12" VerticalAlignment="Center" Margin="0,0,14,0"/>
          <Button x:Name="BtnRefresh" Content="Look again" Margin="0" ToolTip="Ask the programs for their machines again"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="VM Launcher" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="400"/></Grid.ColumnDefinitions>

      <!-- Machines -->
      <DockPanel>
        <ListBox x:Name="LstTabs" DockPanel.Dock="Top" BorderThickness="0" Background="Transparent" Margin="0,0,0,8" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
              <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,4">
                  <StackPanel>
                    <ContentPresenter Margin="0,0,0,4"/>
                    <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
                  </StackPanel>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate></Setter.Value></Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal">
              <Ellipse Width="9" Height="9" Fill="{Binding Brush}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="{Binding Name}"/>
              <TextBlock Text="{Binding Count}" FontSize="12" FontWeight="Normal" Foreground="{Ink}" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="Show" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,8,0"/>
            <ComboBox x:Name="CmbShow" Width="140" Margin="0" SelectedIndex="0">
              <ComboBoxItem Content="All"/><ComboBoxItem Content="Running only"/>
            </ComboBox>
          </StackPanel>
          <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Empty the find box"/>
          <Grid>
            <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only machines with these words"/>
            <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="Find a machine" Foreground="{Soft}" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </DockPanel>
        <Border x:Name="WorkPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed">
          <StackPanel>
            <TextBlock x:Name="WorkLabel" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
            <ProgressBar IsIndeterminate="True" Height="6" Margin="0,8,0,0" Foreground="{Accent}" Background="{Band}" BorderThickness="0"/>
          </StackPanel>
        </Border>
        <Border DockPanel.Dock="Bottom" Style="{StaticResource Card}" Padding="12,10" Margin="0,10,0,0">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <Button x:Name="BtnAddFolder" Content="Add folder..." Style="{StaticResource Small}"/>
              <Button x:Name="BtnRemoveFolder" Content="Remove folder" Style="{StaticResource Small}" Margin="0"/>
            </StackPanel>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Text="Extra folders of VMware machines" FontWeight="SemiBold" FontSize="12.5"/>
              <TextBlock x:Name="TxtNoFolders" Text="None (VMware's own library is always read)." Foreground="{Soft}" FontSize="12"/>
              <ListBox x:Name="LstFolders" BorderThickness="0" Background="Transparent" MaxHeight="80" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
                <ListBox.ItemTemplate><DataTemplate>
                  <TextBlock Text="{Binding Info}" Foreground="{Binding InfoBrush}" FontSize="12" ToolTip="{Binding Path}"/>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </StackPanel>
          </DockPanel>
        </Border>
        <Border Style="{StaticResource Card}" Padding="6">
          <Grid>
            <TextBlock x:Name="TxtNoMachines" Foreground="{Soft}" TextWrapping="Wrap" Margin="10,8"/>
            <ListBox x:Name="LstMachines" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
              <ListBox.GroupStyle>
                <GroupStyle>
                  <GroupStyle.HeaderTemplate>
                    <DataTemplate>
                      <Border BorderBrush="{Line}" BorderThickness="0,0,0,1" Margin="4,12,4,6" Padding="2,0,0,6">
                        <StackPanel Orientation="Horizontal">
                          <TextBlock Text="{Binding Name}" Foreground="{Ink}" FontWeight="SemiBold" FontSize="15" VerticalAlignment="Center"/>
                          <TextBlock Text="{Binding ItemCount, StringFormat='({0})'}" Foreground="{Ink}" Opacity="0.7" FontSize="12" VerticalAlignment="Center" Margin="6,1,0,0"/>
                        </StackPanel>
                      </Border>
                    </DataTemplate>
                  </GroupStyle.HeaderTemplate>
                </GroupStyle>
              </ListBox.GroupStyle>
              <ListBox.ItemTemplate><DataTemplate>
                <DockPanel>
                  <Border DockPanel.Dock="Left" Background="{Binding PlatformBrush}" CornerRadius="6" Width="40" Height="40" Margin="2,0,12,0" VerticalAlignment="Center">
                    <TextBlock Text="&#xE7F4;" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  </Border>
                  <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="12,0,6,0">
                    <Ellipse Width="9" Height="9" Fill="{Binding StateBrush}" VerticalAlignment="Center" Margin="0,1,7,0"/>
                    <TextBlock Text="{Binding State}" Foreground="{Binding StateBrush}" FontWeight="SemiBold"/>
                  </StackPanel>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock FontWeight="SemiBold" TextTrimming="CharacterEllipsis"><Run Text="{Binding Name, Mode=OneWay}"/><Run Text="   "/><Run Text="{Binding Platform, Mode=OneWay}" FontWeight="Normal" FontSize="12" Foreground="{Binding PlatformBrush, Mode=OneWay}"/></TextBlock>
                    <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
          </Grid>
        </Border>
      </DockPanel>

      <!-- Details -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <Grid Margin="16,14">
          <TextBlock x:Name="TxtPick" Text="Pick a machine to start it, stop it or work with its snapshots." Foreground="{Soft}" TextWrapping="Wrap"/>
          <ScrollViewer x:Name="DetailPanel" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,0,6,0">
              <TextBlock Text="{Binding Name}" FontSize="17" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <StackPanel Orientation="Horizontal" Margin="0,6,0,0">
                <Ellipse Width="10" Height="10" Fill="{Binding StateBrush}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                <TextBlock Text="{Binding State}" Foreground="{Binding StateBrush}" FontWeight="SemiBold" FontSize="15"/>
              </StackPanel>
              <TextBlock x:Name="TxtFacts" Foreground="{Soft}" TextWrapping="Wrap" LineHeight="20" Margin="0,8,0,0"/>
              <WrapPanel Margin="0,14,0,0">
                <Button x:Name="BtnStart" Style="{StaticResource Accent}" Margin="0,0,6,6" ToolTip="Start it in its own window">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE768;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Start"/></StackPanel>
                </Button>
                <Button x:Name="BtnStartHidden" Content="Start in background" Margin="0,0,6,6" ToolTip="Run it without a window (VirtualBox and VMware)"/>
              </WrapPanel>
              <WrapPanel>
                <Button x:Name="BtnShutdown" Content="Shut down" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Asks the system inside to shut down properly"/>
                <Button x:Name="BtnTurnOff" Content="Turn off" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Cuts the power straight away"/>
                <Button x:Name="BtnPause" Content="Pause" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnSave" Content="Save state" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Puts it away as it is; the next Start carries on from there"/>
              </WrapPanel>
              <TextBlock Text="Snapshots" Style="{StaticResource Label}" Margin="0,16,0,4"/>
              <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" MinHeight="60">
                <Grid>
                  <TextBlock x:Name="TxtNoSnapshots" Text="No snapshots yet." Foreground="{Soft}" Margin="8,6"/>
                  <ListBox x:Name="LstSnapshots" BorderThickness="0" Background="Transparent" MaxHeight="220" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                    <ListBox.ItemTemplate><DataTemplate>
                      <StackPanel Orientation="Horizontal">
                        <TextBlock Text="&#xE722;" FontFamily="Segoe MDL2 Assets" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <TextBlock Text="{Binding Name}" TextWrapping="Wrap"/>
                      </StackPanel>
                    </DataTemplate></ListBox.ItemTemplate>
                  </ListBox>
                </Grid>
              </Border>
              <WrapPanel Margin="0,8,0,0">
                <Button x:Name="BtnSnapshot" Content="Take snapshot..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnRestore" Content="Go back to it" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Return the machine to the snapshot picked above"/>
              </WrapPanel>
              <WrapPanel Margin="0,12,0,0">
                <Button x:Name="BtnOpenProgram" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnShowFolder" Content="Show folder" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              </WrapPanel>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1280, $area.Width * 0.74))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(780, $area.Height * 0.8))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'VM-Launcher.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtSummary', 'TxtPrograms', 'BtnRefresh', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'CmbShow', 'LstTabs', 'BtnClearFind', 'TxtFind', 'TxtFindHint',
                   'WorkPanel', 'WorkLabel', 'BtnAddFolder', 'BtnRemoveFolder', 'TxtNoFolders', 'LstFolders', 'TxtNoMachines', 'LstMachines', 'TxtPick', 'DetailPanel', 'TxtFacts',
                   'BtnStart', 'BtnStartHidden', 'BtnShutdown', 'BtnTurnOff', 'BtnPause', 'BtnSave', 'TxtNoSnapshots', 'LstSnapshots', 'BtnSnapshot', 'BtnRestore',
                   'BtnOpenProgram', 'BtnShowFolder') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'VM-Launcher.png'

    $script:ListTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ListTimer.Interval = [TimeSpan]::FromMilliseconds(250); $script:ListTimer.Add_Tick({ Invoke-Safely { Update-Listing } })
    $script:ActionTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ActionTimer.Interval = [TimeSpan]::FromMilliseconds(300); $script:ActionTimer.Add_Tick({ Invoke-Safely { Update-MachineAction } })
    # Every few seconds the states are read again (even while another window is in front), so a machine stopped in VirtualBox or VMware, or shut down from inside, shows as Off.
    $script:PollTimer = New-Object Windows.Threading.DispatcherTimer
    $script:PollTimer.Interval = [TimeSpan]::FromSeconds(6); $script:PollTimer.Add_Tick({ if (-not $script:ActionJob -and $window.WindowState -ne 'Minimized') { Invoke-Safely { Start-Listing -Quiet } } })

    $ui.LstMachines.ItemsSource = $script:Machines
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Machines)
    $view.Filter = [Predicate[object]]{
        param($m)
        switch ($script:UI.CmbShow.SelectedIndex) {
            1 { if (-not $m.IsRunning) { return $false } }
        }
        if ($script:Tab -and $m.Platform -ne $script:Tab) { return $false }
        $q = $script:UI.TxtFind.Text.Trim().ToLowerInvariant()
        if (-not $q) { return $true }
        $all = "$($m.Name) $($m.Platform) $($m.Os) $($m.Folder)".ToLowerInvariant()
        foreach ($w in ($q -split '\s+')) { if (-not $all.Contains($w)) { return $false } }
        return $true
    }

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $ui.BtnRefresh.Add_Click({ Invoke-Safely { Start-Listing } })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Text = ''; $ui.TxtFind.Focus() | Out-Null })
    $ui.TxtFind.Add_TextChanged({ $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; [Windows.Data.CollectionViewSource]::GetDefaultView($script:Machines).Refresh() })
    $ui.CmbShow.Add_SelectionChanged({ if ($script:UI) { [Windows.Data.CollectionViewSource]::GetDefaultView($script:Machines).Refresh() } })
    $ui.LstTabs.Add_SelectionChanged({
        if ($script:TabsLoading -or -not $ui.LstTabs.SelectedItem) { return }
        $script:Tab = $ui.LstTabs.SelectedItem.Key
        Set-View; [Windows.Data.CollectionViewSource]::GetDefaultView($script:Machines).Refresh()
    })
    $ui.LstMachines.Add_SelectionChanged({ Invoke-Safely { Show-Detail } })
    $ui.LstMachines.Add_MouseDoubleClick({ Invoke-Safely { $m = $ui.LstMachines.SelectedItem; if ($m -and -not $m.IsRunning) { Invoke-Action 'Start' } } })
    $ui.LstSnapshots.Add_SelectionChanged({ Update-Buttons })
    $ui.BtnStart.Add_Click({ Invoke-Safely { Invoke-Action 'Start' } })
    $ui.BtnStartHidden.Add_Click({ Invoke-Safely { Invoke-Action 'StartHidden' } })
    $ui.BtnShutdown.Add_Click({ Invoke-Safely { Invoke-Action 'Shutdown' } })
    $ui.BtnTurnOff.Add_Click({ Invoke-Safely { Invoke-Action 'TurnOff' } })
    $ui.BtnPause.Add_Click({ Invoke-Safely { $m = $ui.LstMachines.SelectedItem; Invoke-Action $(if ($m -and $m.State -eq 'Paused') { 'Resume' } else { 'Pause' }) } })
    $ui.BtnSave.Add_Click({ Invoke-Safely { Invoke-Action 'Save' } })
    $ui.BtnSnapshot.Add_Click({ Invoke-Safely { New-Snapshot } })
    $ui.BtnRestore.Add_Click({ Invoke-Safely { Restore-Snapshot } })
    $ui.BtnOpenProgram.Add_Click({ Invoke-Safely { Open-InProgram } })
    $ui.BtnShowFolder.Add_Click({ $m = $ui.LstMachines.SelectedItem; if ($m -and $m.Folder -and (Test-Path -LiteralPath $m.Folder)) { Start-Process explorer.exe "`"$($m.Folder)`"" } })
    $ui.BtnAddFolder.Add_Click({ Invoke-Safely { Add-Folder } })
    $ui.BtnRemoveFolder.Add_Click({ Invoke-Safely { Remove-Folder } })
    $ui.LstFolders.Add_SelectionChanged({ $ui.BtnRemoveFolder.IsEnabled = [bool]$ui.LstFolders.SelectedItem })

    $window.Add_ContentRendered({ Invoke-Safely { Show-Folders; Update-Buttons; Start-Listing; $script:PollTimer.Start() } })
    # Coming back to the window (from VirtualBox, say): read the states straight away.
    $window.Add_Activated({ if ($script:UI -and -not $script:ActionJob) { Invoke-Safely { Start-Listing -Quiet } } })
    $window.Add_Closing({ param($s, $e)
        $script:PollTimer.Stop()
        $b = $window.RestoreBounds
        if ($b.Width -gt 0 -and $b.Height -gt 0) {
            $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            Save-AppSetting
        }
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
