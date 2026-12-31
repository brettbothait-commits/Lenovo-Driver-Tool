param(
    [switch]$ConsoleMode,
    [switch]$PostDduMode
)

$ErrorActionPreference = "Stop"

try {
$scriptPath = $MyInvocation.MyCommand.Path
$scriptDir  = Split-Path -Parent $scriptPath
. (Join-Path $scriptDir "LegionGoDriverEngine.ps1")

# Resume only from V13 state. Recheck activation before offering another install.
$resumeState = Get-DduResumeState
if ($resumeState -and $resumeState.TargetVersion) {
    $active = Get-LegionGoHardwareInfo
    if ($active.GpuPnpDeviceId -eq $resumeState.PreCleanHardware.GpuPnpDeviceId -and
        $active.CurrentDriverVersion -eq $resumeState.TargetVersion -and
        $active.ConfigManagerErrorCode -eq 0 -and (Get-DisplaySnapshot).HasNative2560x1600) {
        Clear-DduResumeState
        $resumeState = $null
    }
}
$PostDduMode = ($null -ne $resumeState)

# ==============================================================================
# CONSOLE FALLBACK MODE (Works even in Windows Safe Mode)
# ==============================================================================
if ($ConsoleMode) {
    $script:ProgressCallback = { param($pct, $msg) if ($pct -ge 0) { Write-Host ("[{0}%] {1}" -f $pct, $msg) -ForegroundColor Yellow } else { Write-Host ("  -> " + $msg) -ForegroundColor Yellow } }
    $hw   = Get-LegionGoHardwareInfo
    $disp = Get-DisplaySnapshot
    $pkg  = $null

    while ($true) {
        Clear-Host
        $wu      = Get-WuPolicyState
        $amdSw   = Get-AmdControlSoftwareStatus
        $backups = @(Get-AvailableBackups)
        $latestB = if ($resumeState -and $resumeState.BackupId) { $backups | Where-Object BackupId -eq $resumeState.BackupId | Select-Object -First 1 } elseif ($backups.Count -gt 0) { $backups[0] } else { $null }
        $val     = Get-PreInstallValidation -Hardware $hw -Package $pkg -Backup $latestB

        Write-Host "==================================================================" -ForegroundColor Cyan
        if ($PostDduMode) {
            Write-Host "  LEGION GO DRIVER MANAGER - POST-CLEAN MODE (ASUS .EXE ONLY)" -ForegroundColor Yellow
        } else {
            Write-Host "  LEGION GO DRIVER MANAGER (Console Mode - Elevated Admin)" -ForegroundColor Cyan
        }
        Write-Host "==================================================================" -ForegroundColor Cyan
        Write-Host ("Device          : {0} {1}" -f $hw.SystemManufacturer, $hw.SystemModel)
        Write-Host ("Processor       : {0}" -f $hw.ProcessorName)
        Write-Host ("GPU             : {0} (ErrorCode: {1})" -f $hw.GpuName, $hw.ConfigManagerErrorCode)
        Write-Host ("Primary HWID    : {0}" -f $hw.PrimaryHardwareId)
        Write-Host ("Current Driver  : v{0} ({1}, {2})" -f $hw.CurrentDriverVersion, $hw.CurrentDriverDate, $hw.CurrentInfName)
        Write-Host ("Radeon Software : {0}" -f $amdSw.Summary)
        Write-Host ("Display         : {0} | Native 2560x1600 Rates: {1}" -f $disp.CurrentModeSummary, $disp.NativeRefreshSummary)
        Write-Host ("Auto-Driver Lock: {0}" -f $(if ($wu.IsFullLockActive) { "FULL LOCK (WU + Device Search Blocked)" } else { "NOT FULLY LOCKED" }))
        Write-Host ("Latest Backup   : {0}" -f $(if ($latestB) { $latestB.DisplayLabel } else { "NONE (Create Backup First)" }))
        Write-Host ("Driver Package  : {0}" -f $(if ($pkg) { "v$($pkg.DriverVersion) ($($pkg.InfFileName)) - $($pkg.CompatibilitySummary)" } else { "None selected" }))
        Write-Host "------------------------------------------------------------------"
        foreach ($c in $val.Checks) {
            $col = if ($c.Severity -eq "PASS") { "Green" } elseif ($c.Severity -eq "WARN") { "Yellow" } else { "Red" }
            Write-Host ("[{0}] {1}: {2}" -f $c.Severity, $c.Name, $c.Details) -ForegroundColor $col
        }
        Write-Host "------------------------------------------------------------------"
        if ($PostDduMode) {
            Write-Host "1) Select Latest ASUS ROG Ally Graphics Driver (.exe ONLY)"
            Write-Host "2) Install Verified ASUS Driver + Open Radeon Software Store Page"
            Write-Host "3) Emergency Rollback to Backed-Up Lenovo Driver"
            Write-Host "4) Exit Post-Clean Mode"
            Write-Host "Q) Quit"
        } else {
            Write-Host "1) Validate ASUS Installer + Clean Active AMD Driver + Reboot"
            Write-Host "2) Backup Current Lenovo Driver (+ Registry + Restore Point)"
            Write-Host "3) Select Driver Package (.exe / .zip / .inf / Folder)"
            Write-Host "4) Install Verified Driver + Open Radeon Software Store Page"
            Write-Host "5) Open AMD Radeon Software in Microsoft Store"
            Write-Host "6) Rollback to Backed-Up Lenovo Driver"
            Write-Host "7) Toggle Windows Auto-Driver Lock (WU + Device Search)"
            Write-Host "8) Restore Saved Driver-Update Settings"
            Write-Host "9) Rescan Hardware & Display"
            Write-Host "Q) Quit"
        }
        Write-Host ""
        $choice = Read-Host "Select option"

        try {
            if ($PostDduMode) {
                switch ($choice.ToUpperInvariant()) {
                    "1" {
                        $p = (Read-Host "Paste full path to official ASUS ROG Ally driver .exe").Trim('"')
                        $pkg = Load-AsusDriverPackage -InputPath $p -Hardware $hw -RequireExeOnly $true
                        Write-Host ("Inspected: " + $pkg.CompatibilitySummary) -ForegroundColor Cyan
                        Pause
                    }
                    "2" {
                        if (-not $val.AllCriticalPassed) { Write-Host "BLOCKED: All 7 safety checks must PASS." -ForegroundColor Red; Pause; break }
                        $baseDisp = if ($resumeState -and $resumeState.PreCleanDisplay) { $resumeState.PreCleanDisplay } else { $disp }
                        $yn = Read-Host "Install verified ASUS driver v$($pkg.DriverVersion) + Radeon Software? Type YES"
                        if ($yn -eq "YES") {
                            $out = Invoke-VerifiedDriverInstall -PreHardware $hw -PreDisplay $baseDisp -Package $pkg -Backup $latestB -EnsureWuLock $true -InstallControlSoftware $true -AutoRebootAfterInstall $true
                            Write-Host $out.Summary -ForegroundColor $(if ($out.Success) { "Green" } else { "Red" })
                            if ($out.Success -and -not (Get-DduResumeState)) { $PostDduMode = $false; $resumeState = $null }
                            $hw = Get-LegionGoHardwareInfo; $disp = Get-DisplaySnapshot
                            Pause
                        }
                    }
                    "3" {
                        if (-not $latestB) { Write-Host "No backup found." -ForegroundColor Red; Pause; break }
                        $rb = Invoke-RollbackToBackup -Backup $latestB
                        Write-Host $rb.Message -ForegroundColor $(if ($rb.Success) { "Green" } else { "Red" })
                        if ($rb.Success) { $PostDduMode = $false; $resumeState = $null }
                        $hw = Get-LegionGoHardwareInfo; $disp = Get-DisplaySnapshot
                        Pause
                    }
                    "4" { Clear-DduResumeState; $PostDduMode = $false; $resumeState = $null }
                    "Q" { return }
                }
            } else {
                switch ($choice.ToUpperInvariant()) {
                    "1" {
                        $yn = Read-Host "Backup current driver, lock Windows auto-drivers, uninstall old AMD driver & REBOOT? Type YES"
                        if ($yn -eq "YES") {
                            $driverExe = (Read-Host "Full path to the official ASUS graphics installer for mandatory preflight").Trim('"')
                            $r = Invoke-DduCleanUninstallAndReboot -Hardware $hw -Display $disp -DriverExePath $driverExe -RebootImmediately $true
                            Write-Host $r.Message -ForegroundColor Green
                            Start-Sleep -Seconds 6
                            return
                        }
                    }
                    "2" {
                        $b = New-LegionGoDriverBackup -Hardware $hw -Display $disp
                        Write-Host ("Backup created: " + $b.BackupId) -ForegroundColor Green
                        Pause
                    }
                    "3" {
                        $p = (Read-Host "Paste full path to driver .exe, .zip, .inf, or folder").Trim('"')
                        $pkg = Load-AsusDriverPackage -InputPath $p -Hardware $hw -RequireExeOnly $false
                        Write-Host ("Inspected: " + $pkg.CompatibilitySummary) -ForegroundColor Cyan
                        Pause
                    }
                    "4" {
                        if (-not $val.AllCriticalPassed) { Write-Host "BLOCKED: All 7 safety checks must PASS." -ForegroundColor Red; Pause; break }
                        $yn = Read-Host "Install verified driver v$($pkg.DriverVersion) + update Radeon Software? Type YES"
                        if ($yn -eq "YES") {
                            $out = Invoke-VerifiedDriverInstall -PreHardware $hw -PreDisplay $disp -Package $pkg -Backup $latestB -EnsureWuLock $wu.IsEnabled -InstallControlSoftware $true
                            Write-Host $out.Summary -ForegroundColor $(if ($out.Success) { "Green" } else { "Red" })
                            $hw = Get-LegionGoHardwareInfo; $disp = Get-DisplaySnapshot
                            Pause
                        }
                    }
                    "5" {
                        $dir = if ($pkg) { $pkg.ExtractedDirectory } else { "" }
                        $r = Install-RadeonControlSoftware -DriverPackageDir $dir -ForceMicrosoftStore $false
                        Write-Host $r.Message -ForegroundColor $(if ($r.Success) { "Green" } else { "Red" })
                        Pause
                    }
                    "6" {
                        if (-not $latestB) { Write-Host "No backup found." -ForegroundColor Red; Pause; break }
                        $rb = Invoke-RollbackToBackup -Backup $latestB
                        Write-Host $rb.Message -ForegroundColor $(if ($rb.Success) { "Green" } else { "Red" })
                        $hw = Get-LegionGoHardwareInfo; $disp = Get-DisplaySnapshot
                        Pause
                    }
                    "7" { Set-WuDriverExclusion -Enable (-not $wu.IsFullLockActive) }
                    "8" { Restore-WuPolicyDefaults; Write-Host "Windows Update defaults restored." -ForegroundColor Green; Pause }
                    "9" { $hw = Get-LegionGoHardwareInfo; $disp = Get-DisplaySnapshot }
                    "Q" { return }
                }
            }
        } catch {
            Write-Host ("ERROR: " + $_.Exception.Message) -ForegroundColor Red
            Pause
        }
    }
    return
}

# ==============================================================================
# WINDOWS 11 WPF GUI MODE (Clean Simple Setup + Full Advanced & Logs View)
# ==============================================================================
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Legion Go Driver Manager"
        Width="980"
        Height="820"
        MinWidth="860"
        MinHeight="640"
        WindowStartupLocation="CenterScreen"
        Background="#F3F5F8"
        FontFamily="Segoe UI">

    <Window.Resources>
        <Style x:Key="CardStyle" TargetType="Border">
            <Setter Property="Background" Value="#FFFFFF" />
            <Setter Property="BorderBrush" Value="#E2E6EC" />
            <Setter Property="BorderThickness" Value="1" />
            <Setter Property="CornerRadius" Value="10" />
            <Setter Property="Padding" Value="18" />
        </Style>
        <Style x:Key="MiniPillStyle" TargetType="Border">
            <Setter Property="Background" Value="#FFFFFF" />
            <Setter Property="BorderBrush" Value="#E2E6EC" />
            <Setter Property="BorderThickness" Value="1" />
            <Setter Property="CornerRadius" Value="8" />
            <Setter Property="Padding" Value="12,8" />
        </Style>
        <Style x:Key="SectionTitle" TargetType="TextBlock">
            <Setter Property="FontSize" Value="15" />
            <Setter Property="FontWeight" Value="SemiBold" />
            <Setter Property="Foreground" Value="#14181F" />
            <Setter Property="Margin" Value="0,0,0,8" />
        </Style>
        <Style x:Key="FieldLabel" TargetType="TextBlock">
            <Setter Property="FontSize" Value="12" />
            <Setter Property="Foreground" Value="#5C6675" />
            <Setter Property="VerticalAlignment" Value="Center" />
        </Style>
        <Style x:Key="FieldValue" TargetType="TextBlock">
            <Setter Property="FontSize" Value="13" />
            <Setter Property="FontWeight" Value="Medium" />
            <Setter Property="Foreground" Value="#14181F" />
            <Setter Property="TextWrapping" Value="Wrap" />
            <Setter Property="VerticalAlignment" Value="Center" />
        </Style>
        <Style x:Key="PrimaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#0067C0" />
            <Setter Property="Foreground" Value="White" />
            <Setter Property="FontWeight" Value="SemiBold" />
            <Setter Property="FontSize" Value="13.5" />
            <Setter Property="Padding" Value="18,10" />
            <Setter Property="BorderThickness" Value="0" />
            <Setter Property="Cursor" Value="Hand" />
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#0055A0" />
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45" />
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="WarnBtn" TargetType="Button">
            <Setter Property="Background" Value="#C25E00" />
            <Setter Property="Foreground" Value="White" />
            <Setter Property="FontWeight" Value="SemiBold" />
            <Setter Property="FontSize" Value="13.5" />
            <Setter Property="Padding" Value="18,10" />
            <Setter Property="BorderThickness" Value="0" />
            <Setter Property="Cursor" Value="Hand" />
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#A34F00" />
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45" />
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="DangerBtn" TargetType="Button">
            <Setter Property="Background" Value="#C50F1F" />
            <Setter Property="Foreground" Value="White" />
            <Setter Property="FontWeight" Value="SemiBold" />
            <Setter Property="FontSize" Value="13" />
            <Setter Property="Padding" Value="14,8" />
            <Setter Property="BorderThickness" Value="0" />
            <Setter Property="Cursor" Value="Hand" />
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#A50C1A" />
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45" />
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="SecondaryBtn" TargetType="Button">
            <Setter Property="Background" Value="#FFFFFF" />
            <Setter Property="Foreground" Value="#14181F" />
            <Setter Property="FontWeight" Value="Medium" />
            <Setter Property="FontSize" Value="12.5" />
            <Setter Property="Padding" Value="13,7" />
            <Setter Property="BorderBrush" Value="#CBD2DC" />
            <Setter Property="BorderThickness" Value="1" />
            <Setter Property="Cursor" Value="Hand" />
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="7" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#EFF2F6" />
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Bd" Property="Opacity" Value="0.45" />
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="NavTabActive" TargetType="Button">
            <Setter Property="Background" Value="#FFFFFF" />
            <Setter Property="Foreground" Value="#0067C0" />
            <Setter Property="FontWeight" Value="SemiBold" />
            <Setter Property="FontSize" Value="13" />
            <Setter Property="Padding" Value="16,7" />
            <Setter Property="BorderThickness" Value="0" />
            <Setter Property="Cursor" Value="Hand" />
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="NavTabInactive" TargetType="Button">
            <Setter Property="Background" Value="Transparent" />
            <Setter Property="Foreground" Value="#5C6675" />
            <Setter Property="FontWeight" Value="Medium" />
            <Setter Property="FontSize" Value="13" />
            <Setter Property="Padding" Value="16,7" />
            <Setter Property="BorderThickness" Value="0" />
            <Setter Property="Cursor" Value="Hand" />
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Bd" Property="Background" Value="#DDE3EC" />
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid Margin="20,16,20,16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto" />
            <RowDefinition Height="Auto" />
            <RowDefinition Height="*" />
            <RowDefinition Height="Auto" />
        </Grid.RowDefinitions>

        <!-- Clean Header: Custom Logo + Title + Segmented Mode Switcher -->
        <Grid Grid.Row="0" Margin="0,0,0,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto" />
                <ColumnDefinition Width="*" />
                <ColumnDefinition Width="Auto" />
            </Grid.ColumnDefinitions>

            <!-- Custom Legion Go Driver Manager Vector Logo (Crisp at 2560x1600 HiDPI) -->
            <Border Grid.Column="0" Width="48" Height="48" CornerRadius="12" Margin="0,0,14,0" VerticalAlignment="Center" BorderThickness="2">
                <Border.Background>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                        <GradientStop Color="#141822" Offset="0" />
                        <GradientStop Color="#222A3A" Offset="1" />
                    </LinearGradientBrush>
                </Border.Background>
                <Border.BorderBrush>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                        <GradientStop Color="#E11D48" Offset="0" />
                        <GradientStop Color="#0078D4" Offset="1" />
                    </LinearGradientBrush>
                </Border.BorderBrush>
                <Viewbox Margin="4">
                    <Canvas Width="64" Height="64">
                        <Rectangle Canvas.Left="2" Canvas.Top="14" Width="11" Height="36" RadiusX="4" RadiusY="4" Fill="#333D52" Stroke="#64748B" StrokeThickness="1.2" />
                        <Rectangle Canvas.Left="51" Canvas.Top="14" Width="11" Height="36" RadiusX="4" RadiusY="4" Fill="#333D52" Stroke="#64748B" StrokeThickness="1.2" />
                        <Ellipse Canvas.Left="4.5" Canvas.Top="19" Width="6" Height="6" Fill="#141822" Stroke="#E11D48" StrokeThickness="1.5" />
                        <Ellipse Canvas.Left="53.5" Canvas.Top="38" Width="6" Height="6" Fill="#141822" Stroke="#00A6FB" StrokeThickness="1.5" />
                        <Rectangle Canvas.Left="5.5" Canvas.Top="39.5" Width="4" Height="1.5" Fill="#94A3B8" />
                        <Rectangle Canvas.Left="6.75" Canvas.Top="38.25" Width="1.5" Height="4" Fill="#94A3B8" />
                        <Ellipse Canvas.Left="55.5" Canvas.Top="20" Width="2" Height="2" Fill="#94A3B8" />
                        <Ellipse Canvas.Left="55.5" Canvas.Top="25" Width="2" Height="2" Fill="#94A3B8" />
                        <Rectangle Canvas.Left="15" Canvas.Top="15" Width="34" Height="34" RadiusX="4" RadiusY="4" Fill="#0D111A" Stroke="#94A3B8" StrokeThickness="1.2" />
                        <Path Data="M 24,23 A 11,11 0 0 0 24,41" Stroke="#EF233C" StrokeThickness="2.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" />
                        <Path Data="M 40,23 A 11,11 0 0 1 40,41" Stroke="#00A6FB" StrokeThickness="2.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" />
                        <Polygon Points="32,24 37.5,31.5 34.2,31.5 34.2,38.5 29.8,38.5 29.8,31.5 26.5,31.5" Fill="#F8FAFC" />
                    </Canvas>
                </Viewbox>
            </Border>

            <StackPanel Grid.Column="1" VerticalAlignment="Center">
                <TextBlock Text="Legion Go Driver Manager" FontSize="21" FontWeight="SemiBold" Foreground="#14181F" />
                <TextBlock x:Name="TxtSubtitle" Text="Simple 3-step AMD graphics driver installer for Lenovo Legion Go (Z1 Extreme)"
                           FontSize="12.5" Foreground="#5C6675" Margin="0,2,0,0" />
            </StackPanel>

            <!-- Segmented Pill Switcher -->
            <Border Grid.Column="2" Background="#E5E9F0" CornerRadius="8" Padding="3" VerticalAlignment="Center">
                <StackPanel Orientation="Horizontal">
                    <Button x:Name="BtnNavSimple" Content="Simple Setup" Style="{StaticResource NavTabActive}" />
                    <Button x:Name="BtnNavAdvanced" Content="Advanced &amp; Logs" Style="{StaticResource NavTabInactive}" Margin="3,0,0,0" />
                </StackPanel>
            </Border>
        </Grid>

        <!-- Compact Status Banner -->
        <Border x:Name="BannerBorder" Grid.Row="1" Background="#FFF4E5" BorderBrush="#9D5D00" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="0,0,0,14">
            <TextBlock x:Name="TxtBanner" Text="Scanning your Legion Go..." Foreground="#9D5D00" FontWeight="SemiBold" FontSize="13" TextWrapping="Wrap" />
        </Border>

        <!-- ================================================================ -->
        <!-- VIEW 1: SIMPLE SETUP (Default End-User Interface)                -->
        <!-- ================================================================ -->
        <ScrollViewer x:Name="ViewSimple" Grid.Row="2" VerticalScrollBarVisibility="Auto">
            <StackPanel MaxWidth="760" HorizontalAlignment="Stretch">

                <!-- 1-Line System Health Summary Pills -->
                <Grid Margin="0,0,0,16">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*" />
                        <ColumnDefinition Width="10" />
                        <ColumnDefinition Width="*" />
                        <ColumnDefinition Width="10" />
                        <ColumnDefinition Width="*" />
                        <ColumnDefinition Width="10" />
                        <ColumnDefinition Width="*" />
                    </Grid.ColumnDefinitions>

                    <Border Grid.Column="0" Style="{StaticResource MiniPillStyle}">
                        <StackPanel>
                            <TextBlock Text="DEVICE" FontSize="10.5" FontWeight="Bold" Foreground="#7A8699" />
                            <TextBlock x:Name="TxtSimpleDevice" Text="Checking..." FontSize="12.5" FontWeight="SemiBold" Foreground="#14181F" Margin="0,2,0,0" TextTrimming="CharacterEllipsis" />
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="2" Style="{StaticResource MiniPillStyle}">
                        <StackPanel>
                            <TextBlock Text="CURRENT DRIVER" FontSize="10.5" FontWeight="Bold" Foreground="#7A8699" />
                            <TextBlock x:Name="TxtSimpleDriver" Text="Checking..." FontSize="12.5" FontWeight="SemiBold" Foreground="#14181F" Margin="0,2,0,0" TextTrimming="CharacterEllipsis" />
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="4" Style="{StaticResource MiniPillStyle}">
                        <StackPanel>
                            <TextBlock Text="DISPLAY" FontSize="10.5" FontWeight="Bold" Foreground="#7A8699" />
                            <TextBlock x:Name="TxtSimpleDisplay" Text="Checking..." FontSize="12.5" FontWeight="SemiBold" Foreground="#14181F" Margin="0,2,0,0" TextTrimming="CharacterEllipsis" />
                        </StackPanel>
                    </Border>

                    <Border Grid.Column="6" Style="{StaticResource MiniPillStyle}">
                        <StackPanel>
                            <TextBlock Text="AUTO-UPDATE LOCK" FontSize="10.5" FontWeight="Bold" Foreground="#7A8699" />
                            <TextBlock x:Name="TxtSimpleLock" Text="Checking..." FontSize="12.5" FontWeight="SemiBold" Foreground="#14181F" Margin="0,2,0,0" TextTrimming="CharacterEllipsis" />
                        </StackPanel>
                    </Border>
                </Grid>

                <!-- STEP 1 CARD: DOWNLOAD LATEST ASUS DRIVER -->
                <Border x:Name="SimpleStep0Card" Style="{StaticResource CardStyle}" Margin="0,0,0,12">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto" />
                            <ColumnDefinition Width="*" />
                            <ColumnDefinition Width="Auto" />
                        </Grid.ColumnDefinitions>

                        <Border x:Name="SimpleStep0Badge" Grid.Column="0" Width="40" Height="40" CornerRadius="20" Background="#EBF4FC" BorderBrush="#0067C0" BorderThickness="1.5" Margin="0,0,16,0" VerticalAlignment="Center">
                            <TextBlock x:Name="TxtStep0Badge" Text="1" FontSize="16" FontWeight="Bold" Foreground="#0067C0" HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>

                        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,16,0">
                            <TextBlock Text="Step 1: Download Latest ASUS ROG Ally Graphics Driver" FontSize="15.5" FontWeight="SemiBold" Foreground="#14181F" />
                            <TextBlock Text="Opens the official ASUS ROG Ally (2023 / RC71L) support page in your browser. Expand 'Graphics' and download the latest AMD Graphic Driver .exe before continuing."
                                       FontSize="12.5" Foreground="#5C6675" TextWrapping="Wrap" Margin="0,4,0,0" />
                        </StackPanel>

                        <Button x:Name="BtnSimpleDownloadAsus" Grid.Column="2" Content="Open ASUS Download Page" Style="{StaticResource SecondaryBtn}" VerticalAlignment="Center" MinWidth="175" Padding="14,9" FontWeight="SemiBold" />
                    </Grid>
                </Border>

                <!-- STEP 3 CARD -->
                <Border x:Name="SimpleStep1Card" Style="{StaticResource CardStyle}" Margin="0,0,0,14">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="Auto" />
                            <ColumnDefinition Width="*" />
                            <ColumnDefinition Width="Auto" />
                        </Grid.ColumnDefinitions>

                        <Border x:Name="SimpleStep1Badge" Grid.Column="0" Width="40" Height="40" CornerRadius="20" Background="#FFF4E5" BorderBrush="#D97706" BorderThickness="1.5" Margin="0,0,16,0" VerticalAlignment="Center">
                            <TextBlock x:Name="TxtStep1Badge" Text="2" FontSize="16" FontWeight="Bold" Foreground="#B45309" HorizontalAlignment="Center" VerticalAlignment="Center" />
                        </Border>

                        <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,16,0">
                            <TextBlock Text="Step 2: Clean Old Driver &amp; Reboot" FontSize="16" FontWeight="SemiBold" Foreground="#14181F" />
                            <TextBlock x:Name="TxtSimpleStep1Desc"
                                       Text="Choose the ASUS file for checks and backup. Cleanup changes driver settings for all devices. Reopen manually after reboot."
                                       FontSize="12.5" Foreground="#5C6675" TextWrapping="Wrap" Margin="0,4,0,0" />
                        </StackPanel>

                        <Button x:Name="BtnSimpleStep1" Grid.Column="2" Content="Clean &amp; Reboot" Style="{StaticResource WarnBtn}" VerticalAlignment="Center" MinWidth="175" />
                    </Grid>
                </Border>

                <!-- STEP 3 CARD -->
                <Border x:Name="SimpleStep2Card" Style="{StaticResource CardStyle}" Margin="0,0,0,14" BorderBrush="#0067C0" BorderThickness="1.5">
                    <StackPanel>
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="Auto" />
                                <ColumnDefinition Width="*" />
                                <ColumnDefinition Width="Auto" />
                            </Grid.ColumnDefinitions>

                            <Border x:Name="SimpleStep2Badge" Grid.Column="0" Width="40" Height="40" CornerRadius="20" Background="#EBF4FC" BorderBrush="#0067C0" BorderThickness="1.5" Margin="0,0,16,0" VerticalAlignment="Center">
                                <TextBlock x:Name="TxtStep2Badge" Text="3" FontSize="16" FontWeight="Bold" Foreground="#0067C0" HorizontalAlignment="Center" VerticalAlignment="Center" />
                            </Border>

                            <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,16,0">
                                <TextBlock Text="Step 3: Select ASUS Driver (.exe) &amp; Install" FontSize="16" FontWeight="SemiBold" Foreground="#14181F" />
                                <TextBlock Text="Pick the official ASUS ROG Ally graphics driver .exe. Checks catalog signature, checks native display modes, installs the driver and optionally opens Microsoft Store."
                                           FontSize="12.5" Foreground="#5C6675" TextWrapping="Wrap" Margin="0,4,0,0" />
                            </StackPanel>

                            <Button x:Name="BtnSimpleStep2" Grid.Column="2" Content="Select ASUS .exe" Style="{StaticResource PrimaryBtn}" VerticalAlignment="Center" MinWidth="175" />
                        </Grid>

                        <Border Background="#F7F9FC" CornerRadius="6" Padding="12,9" Margin="56,12,0,0">
                            <WrapPanel>
                                <CheckBox x:Name="ChkSimpleAutoSw" IsChecked="True" Content="Open Radeon Software in Microsoft Store" FontSize="12.5" FontWeight="Medium" Margin="0,0,22,0" />
                                <CheckBox x:Name="ChkSimpleAutoReboot" IsChecked="False" Content="Reboot automatically when finished" FontSize="12.5" FontWeight="Medium" />
                            </WrapPanel>
                        </Border>
                    </StackPanel>
                </Border>

                <!-- SAFETY NET FOOTER BAR -->
                <Border Style="{StaticResource CardStyle}" Padding="14,12">
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*" />
                            <ColumnDefinition Width="Auto" />
                        </Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,12,0">
                            <TextBlock Text="Safety Net &amp; Recovery" FontSize="13.5" FontWeight="SemiBold" Foreground="#14181F" />
                            <TextBlock x:Name="TxtSimpleBackupInfo" Text="Checking saved Lenovo driver backups..." FontSize="12" Foreground="#5C6675" Margin="0,2,0,0" />
                        </StackPanel>
                        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
                            <Button x:Name="BtnSimpleRestore" Content="Restore Lenovo Driver" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0" />
                            <Button x:Name="BtnSimpleOpenAdv" Content="Advanced &amp; Logs" Style="{StaticResource SecondaryBtn}" />
                        </StackPanel>
                    </Grid>
                </Border>
            </StackPanel>
        </ScrollViewer>

        <!-- ================================================================ -->
        <!-- VIEW 2: ADVANCED & LOGS (Full Power-User Controls & Diagnostics) -->
        <!-- ================================================================ -->
        <ScrollViewer x:Name="ViewAdvanced" Grid.Row="2" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="1.05*" />
                    <ColumnDefinition Width="14" />
                    <ColumnDefinition Width="1.15*" />
                </Grid.ColumnDefinitions>

                <!-- Left Column -->
                <StackPanel Grid.Column="0">
                    <!-- Hardware Dashboard -->
                    <Border Style="{StaticResource CardStyle}" Margin="0,0,0,12" Padding="15">
                        <StackPanel>
                            <Grid Margin="0,0,0,8">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*" />
                                    <ColumnDefinition Width="Auto" />
                                </Grid.ColumnDefinitions>
                                <TextBlock Text="Hardware &amp; Driver Details" Style="{StaticResource SectionTitle}" Margin="0" VerticalAlignment="Center" />
                                <StackPanel Grid.Column="1" Orientation="Horizontal">
                                    <Button x:Name="BtnExitPostDdu" Content="Exit Post-Clean" Style="{StaticResource SecondaryBtn}" Padding="10,4" FontSize="11.5" Margin="0,0,6,0" Visibility="Collapsed" />
                                    <Button x:Name="BtnRescan" Content="Rescan" Style="{StaticResource SecondaryBtn}" Padding="10,4" FontSize="11.5" />
                                </StackPanel>
                            </Grid>
                            <Grid>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="130" />
                                    <ColumnDefinition Width="*" />
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                </Grid.RowDefinitions>

                                <TextBlock Grid.Row="0" Grid.Column="0" Text="Device" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtDevice" Grid.Row="0" Grid.Column="1" Style="{StaticResource FieldValue}" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="1" Grid.Column="0" Text="Processor (APU)" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtCpu" Grid.Row="1" Grid.Column="1" Style="{StaticResource FieldValue}" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="2" Grid.Column="0" Text="Graphics Adapter" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtGpu" Grid.Row="2" Grid.Column="1" Style="{StaticResource FieldValue}" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="3" Grid.Column="0" Text="Primary PCI HWID" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtHwid" Grid.Row="3" Grid.Column="1" Style="{StaticResource FieldValue}" FontFamily="Consolas" FontSize="11.5" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="4" Grid.Column="0" Text="Current Driver" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtDriver" Grid.Row="4" Grid.Column="1" Style="{StaticResource FieldValue}" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="5" Grid.Column="0" Text="Device Status" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtStatus" Grid.Row="5" Grid.Column="1" Style="{StaticResource FieldValue}" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="6" Grid.Column="0" Text="Legion Go Display" Style="{StaticResource FieldLabel}" />
                                <TextBlock x:Name="TxtDisplay" Grid.Row="6" Grid.Column="1" Style="{StaticResource FieldValue}" />
                            </Grid>
                        </StackPanel>
                    </Border>

                    <!-- AMD Radeon Control Software -->
                    <Border Style="{StaticResource CardStyle}" Margin="0,0,0,12" Padding="15">
                        <StackPanel>
                            <TextBlock Text="AMD Radeon Control Software (Adrenalin)" Style="{StaticResource SectionTitle}" />
                            <Grid Margin="0,0,0,8">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="115" />
                                    <ColumnDefinition Width="*" />
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                </Grid.RowDefinitions>

                                <TextBlock Grid.Row="0" Grid.Column="0" Text="Installed App" Style="{StaticResource FieldLabel}" Margin="0,0,0,4" />
                                <TextBlock x:Name="TxtAmdSwStatus" Grid.Row="0" Grid.Column="1" Text="Checking..." Style="{StaticResource FieldValue}" Margin="0,0,0,4" />

                                <TextBlock Grid.Row="1" Grid.Column="0" Text="Install Source" Style="{StaticResource FieldLabel}" />
                                <TextBlock x:Name="TxtAmdSwSource" Grid.Row="1" Grid.Column="1" Text="Microsoft Store (9NZ1BJQN6BHL)" Style="{StaticResource FieldLabel}" TextWrapping="Wrap" />
                            </Grid>

                            <WrapPanel>
                                <Button x:Name="BtnReinstallAmdSw" Content="Reinstall Matching/Latest" Style="{StaticResource PrimaryBtn}" Padding="12,7" FontSize="12" Margin="0,0,6,6" />
                                <Button x:Name="BtnFetchMsStore" Content="Fetch from MS Store" Style="{StaticResource SecondaryBtn}" Margin="0,0,6,6" />
                                <Button x:Name="BtnUninstallAmdSw" Content="Uninstall Only" Style="{StaticResource SecondaryBtn}" Margin="0,0,0,6" />
                            </WrapPanel>
                        </StackPanel>
                    </Border>

                    <!-- Backup & Recovery -->
                    <Border Style="{StaticResource CardStyle}" Margin="0,0,0,12" Padding="15">
                        <StackPanel>
                            <TextBlock Text="Backup &amp; Rollback Manager" Style="{StaticResource SectionTitle}" />
                            <ComboBox x:Name="CmbBackups" DisplayMemberPath="DisplayLabel" Margin="0,0,0,10" Padding="8,6" />
                            <WrapPanel>
                                <Button x:Name="BtnBackup" Content="Backup Current Driver" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0" />
                                <Button x:Name="BtnRollback" Content="Rollback Selected" Style="{StaticResource DangerBtn}" />
                            </WrapPanel>
                        </StackPanel>
                    </Border>

                    <!-- Windows Auto-Driver Lock -->
                    <Border Style="{StaticResource CardStyle}" Padding="15">
                        <StackPanel>
                            <TextBlock Text="Windows Auto-Driver Block (Reversible)" Style="{StaticResource SectionTitle}" />
                            <CheckBox x:Name="ChkWuLock"
                                      Content="Limit Windows automatic driver installs (all devices)"
                                      FontWeight="SemiBold"
                                      Margin="0,0,0,6" />
                            <TextBlock x:Name="TxtWuStatus" Style="{StaticResource FieldLabel}" TextWrapping="Wrap" Margin="0,0,0,10" />
                            <Button x:Name="BtnRestoreWu" Content="Restore Saved Driver-Update Settings" Style="{StaticResource SecondaryBtn}" HorizontalAlignment="Left" />
                        </StackPanel>
                    </Border>
                </StackPanel>

                <!-- Right Column -->
                <StackPanel Grid.Column="2">
                    <!-- Manual Package Inspection -->
                    <Border Style="{StaticResource CardStyle}" Margin="0,0,0,12" Padding="15">
                        <StackPanel>
                            <TextBlock Text="Manual Package Inspection" Style="{StaticResource SectionTitle}" />
                            <WrapPanel Margin="0,0,0,10">
                                <Button x:Name="BtnSelectFile" Content="Inspect File (.exe / .zip / .inf)" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0" />
                                <Button x:Name="BtnSelectFolder" Content="Inspect Extracted Folder" Style="{StaticResource SecondaryBtn}" />
                            </WrapPanel>

                            <Grid Margin="0,0,0,10">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="115" />
                                    <ColumnDefinition Width="*" />
                                </Grid.ColumnDefinitions>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto" />
                                    <RowDefinition Height="Auto" />
                                </Grid.RowDefinitions>
                                <TextBlock Grid.Row="0" Grid.Column="0" Text="Loaded Package" Style="{StaticResource FieldLabel}" Margin="0,0,0,5" />
                                <TextBlock x:Name="TxtPackageVer" Grid.Row="0" Grid.Column="1" Text="No package loaded" Style="{StaticResource FieldValue}" Margin="0,0,0,5" />

                                <TextBlock Grid.Row="1" Grid.Column="0" Text="Compatibility" Style="{StaticResource FieldLabel}" />
                                <TextBlock x:Name="TxtCompat" Grid.Row="1" Grid.Column="1" Text="Awaiting driver package" FontWeight="SemiBold" Foreground="#9D5D00" TextWrapping="Wrap" />
                            </Grid>

                            <Button x:Name="BtnInstall" Content="Install Inspected Driver" Style="{StaticResource PrimaryBtn}" Padding="14,7" FontSize="12.5" HorizontalAlignment="Left" IsEnabled="False" />
                        </StackPanel>
                    </Border>

                    <!-- 7-Gate Validation Checklist -->
                    <Border Style="{StaticResource CardStyle}" Margin="0,0,0,12" Padding="15">
                        <StackPanel>
                            <TextBlock x:Name="TxtChecklistHeader" Text="Safety &amp; Compatibility Gates (7 Checks)" Style="{StaticResource SectionTitle}" />
                            <StackPanel x:Name="PnlChecks" />
                        </StackPanel>
                    </Border>

                    <!-- Detailed Log Viewer -->
                    <Border Style="{StaticResource CardStyle}" Padding="15">
                        <StackPanel>
                            <Grid Margin="0,0,0,8">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*" />
                                    <ColumnDefinition Width="Auto" />
                                </Grid.ColumnDefinitions>
                                <TextBlock Text="Detailed Installation Log" Style="{StaticResource SectionTitle}" Margin="0" VerticalAlignment="Center" />
                                <Button x:Name="BtnExportLog" Grid.Column="1" Content="Export Log" Style="{StaticResource SecondaryBtn}" Padding="10,4" FontSize="12" />
                            </Grid>
                            <ListBox x:Name="LstLog" Height="195" FontFamily="Consolas" FontSize="11.5" Background="#FAFBFD" BorderBrush="#E2E6EC" ScrollViewer.HorizontalScrollBarVisibility="Auto" />
                        </StackPanel>
                    </Border>
                </StackPanel>
            </Grid>
        </ScrollViewer>

        <!-- Progress Footer -->
        <Grid Grid.Row="3" Margin="0,12,0,0">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto" />
                <RowDefinition Height="Auto" />
            </Grid.RowDefinitions>
            <TextBlock x:Name="TxtProgress" Grid.Row="0" Text="Ready." FontSize="12" Foreground="#5C6675" Margin="0,0,0,4" />
            <ProgressBar x:Name="PrgBar" Grid.Row="1" Minimum="0" Maximum="100" Value="0" Height="7" Foreground="#0067C0" Background="#DCE2EB" BorderThickness="0" />
        </Grid>
    </Grid>
</Window>
'@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

# Apply custom logo to window titlebar and Windows 11 taskbar icon
$logoPath = Join-Path $scriptDir "logo.png"
if (Test-Path -LiteralPath $logoPath) {
    try {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.UriSource = New-Object System.Uri($logoPath, [System.UriKind]::Absolute)
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.EndInit()
        $bmp.Freeze()
        $window.Icon = $bmp
    } catch { }
}

# Wire controls
$TxtSubtitle         = $window.FindName("TxtSubtitle")
$BtnNavSimple        = $window.FindName("BtnNavSimple")
$BtnNavAdvanced      = $window.FindName("BtnNavAdvanced")
$BannerBorder        = $window.FindName("BannerBorder")
$TxtBanner           = $window.FindName("TxtBanner")

# Simple View controls
$ViewSimple          = $window.FindName("ViewSimple")
$TxtSimpleDevice     = $window.FindName("TxtSimpleDevice")
$TxtSimpleDriver     = $window.FindName("TxtSimpleDriver")
$TxtSimpleDisplay    = $window.FindName("TxtSimpleDisplay")
$TxtSimpleLock       = $window.FindName("TxtSimpleLock")
$SimpleStep0Card     = $window.FindName("SimpleStep0Card")
$SimpleStep0Badge    = $window.FindName("SimpleStep0Badge")
$TxtStep0Badge       = $window.FindName("TxtStep0Badge")
$BtnSimpleDownloadAsus = $window.FindName("BtnSimpleDownloadAsus")
$SimpleStep1Card     = $window.FindName("SimpleStep1Card")
$SimpleStep1Badge    = $window.FindName("SimpleStep1Badge")
$TxtStep1Badge       = $window.FindName("TxtStep1Badge")
$TxtSimpleStep1Desc  = $window.FindName("TxtSimpleStep1Desc")
$BtnSimpleStep1      = $window.FindName("BtnSimpleStep1")
$SimpleStep2Card     = $window.FindName("SimpleStep2Card")
$SimpleStep2Badge    = $window.FindName("SimpleStep2Badge")
$TxtStep2Badge       = $window.FindName("TxtStep2Badge")
$BtnSimpleStep2      = $window.FindName("BtnSimpleStep2")
$ChkSimpleAutoSw     = $window.FindName("ChkSimpleAutoSw")
$ChkSimpleAutoReboot = $window.FindName("ChkSimpleAutoReboot")
$TxtSimpleBackupInfo = $window.FindName("TxtSimpleBackupInfo")
$BtnSimpleRestore    = $window.FindName("BtnSimpleRestore")
$BtnSimpleOpenAdv    = $window.FindName("BtnSimpleOpenAdv")

# Advanced View controls
$ViewAdvanced        = $window.FindName("ViewAdvanced")
$BtnExitPostDdu      = $window.FindName("BtnExitPostDdu")
$BtnRescan           = $window.FindName("BtnRescan")
$TxtDevice           = $window.FindName("TxtDevice")
$TxtCpu              = $window.FindName("TxtCpu")
$TxtGpu              = $window.FindName("TxtGpu")
$TxtHwid             = $window.FindName("TxtHwid")
$TxtDriver           = $window.FindName("TxtDriver")
$TxtStatus           = $window.FindName("TxtStatus")
$TxtDisplay          = $window.FindName("TxtDisplay")
$TxtAmdSwStatus      = $window.FindName("TxtAmdSwStatus")
$TxtAmdSwSource      = $window.FindName("TxtAmdSwSource")
$BtnReinstallAmdSw   = $window.FindName("BtnReinstallAmdSw")
$BtnFetchMsStore     = $window.FindName("BtnFetchMsStore")
$BtnUninstallAmdSw   = $window.FindName("BtnUninstallAmdSw")
$CmbBackups          = $window.FindName("CmbBackups")
$BtnBackup           = $window.FindName("BtnBackup")
$BtnRollback         = $window.FindName("BtnRollback")
$ChkWuLock           = $window.FindName("ChkWuLock")
$TxtWuStatus         = $window.FindName("TxtWuStatus")
$BtnRestoreWu        = $window.FindName("BtnRestoreWu")
$BtnSelectFile       = $window.FindName("BtnSelectFile")
$BtnSelectFolder     = $window.FindName("BtnSelectFolder")
$TxtPackageVer       = $window.FindName("TxtPackageVer")
$TxtCompat           = $window.FindName("TxtCompat")
$BtnInstall          = $window.FindName("BtnInstall")
$TxtChecklistHdr     = $window.FindName("TxtChecklistHeader")
$PnlChecks           = $window.FindName("PnlChecks")
$BtnExportLog        = $window.FindName("BtnExportLog")
$LstLog              = $window.FindName("LstLog")
$TxtProgress         = $window.FindName("TxtProgress")
$PrgBar              = $window.FindName("PrgBar")

# UI State
$script:UiState = [PSCustomObject]@{
    Hardware             = $null
    Display              = $null
    Package              = $null
    Validation           = $null
    IsPostDduMode        = [bool]$PostDduMode
    ResumeState          = $resumeState
    SuppressWuEvents     = $false
    SuppressBackupEvents = $false
    IsPumpingUi          = $false
    CurrentView          = "Simple"
}

function Invoke-UiPump {
    if ($script:UiState.IsPumpingUi) { return }
    $script:UiState.IsPumpingUi = $true
    try {
        $frame = New-Object System.Windows.Threading.DispatcherFrame
        [System.Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::Background,
            [System.Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue = $false; $null },
            $frame
        ) | Out-Null
        [System.Windows.Threading.Dispatcher]::PushFrame($frame)
    } catch { } finally {
        $script:UiState.IsPumpingUi = $false
    }
}

$script:UiPumpCallback = { Invoke-UiPump }
$script:ProgressCallback = {
    param($pct, $msg)
    if ($pct -ge 0) {
        Set-Progress $pct $msg
    } else {
        Set-Progress ([int]$PrgBar.Value) $msg
    }
}
$script:LogCallback = {
    param($line)
    [void]$LstLog.Items.Add($line)
    $LstLog.ScrollIntoView($line)
    Invoke-UiPump
}

function New-Brush([string]$Hex) {
    return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($Hex)
}

function Switch-ActiveView([string]$ViewName) {
    $script:UiState.CurrentView = $ViewName
    if ($ViewName -eq "Advanced") {
        $ViewSimple.Visibility   = [System.Windows.Visibility]::Collapsed
        $ViewAdvanced.Visibility = [System.Windows.Visibility]::Visible
        $BtnNavSimple.Style      = $window.Resources["NavTabInactive"]
        $BtnNavAdvanced.Style    = $window.Resources["NavTabActive"]
    } else {
        $ViewSimple.Visibility   = [System.Windows.Visibility]::Visible
        $ViewAdvanced.Visibility = [System.Windows.Visibility]::Collapsed
        $BtnNavSimple.Style      = $window.Resources["NavTabActive"]
        $BtnNavAdvanced.Style    = $window.Resources["NavTabInactive"]
    }
    Invoke-UiPump
}

function Set-Banner([string]$Message, [string]$Level) {
    $bg = "#FFF4E5"; $fg = "#9D5D00"
    if ($Level -eq "PASS") { $bg = "#EBF7EB"; $fg = "#107C10" }
    elseif ($Level -eq "FAIL") { $bg = "#FDECEC"; $fg = "#C50F1F" }
    $BannerBorder.Background = New-Brush $bg
    $BannerBorder.BorderBrush = New-Brush $fg
    $TxtBanner.Foreground = New-Brush $fg
    $TxtBanner.Text = $Message
    Invoke-UiPump
}

function Set-Progress([int]$Percent, [string]$Text) {
    $PrgBar.Value = $Percent
    $TxtProgress.Text = $Text
    Invoke-UiPump
}

function Apply-PostDduUiLayout {
    if ($script:UiState.IsPostDduMode) {
        $window.Title = "Legion Go Driver Manager - Step 3: Select ASUS Driver (.exe)"
        $TxtSubtitle.Text = "Clean reboot complete - select the latest ASUS ROG Ally driver .exe below"
        $BtnExitPostDdu.Visibility = [System.Windows.Visibility]::Visible

        # Step 1 (Download) & Step 2 (Clean) show as completed
        $SimpleStep0Card.Opacity = 0.65
        $SimpleStep0Card.BorderBrush = New-Brush "#A7F3D0"
        $SimpleStep0Badge.Background = New-Brush "#EBF7EB"
        $SimpleStep0Badge.BorderBrush = New-Brush "#107C10"
        $TxtStep0Badge.Text = "OK"
        $TxtStep0Badge.FontSize = 12
        $TxtStep0Badge.Foreground = New-Brush "#107C10"

        $SimpleStep1Card.Opacity = 0.65
        $SimpleStep1Card.BorderBrush = New-Brush "#A7F3D0"
        $SimpleStep1Badge.Background = New-Brush "#EBF7EB"
        $SimpleStep1Badge.BorderBrush = New-Brush "#107C10"
        $TxtStep1Badge.Text = "OK"
        $TxtStep1Badge.FontSize = 12
        $TxtStep1Badge.Foreground = New-Brush "#107C10"
        $TxtSimpleStep1Desc.Text = "Recovery session saved. Check logs before continuing."
        $BtnSimpleStep1.Content = "Done"

        # Step 2 highlighted as primary action
        $SimpleStep2Card.BorderBrush = New-Brush "#0067C0"
        $SimpleStep2Card.BorderThickness = New-Object System.Windows.Thickness(2)
        $SimpleStep2Badge.Background = New-Brush "#0067C0"
        $TxtStep2Badge.Foreground = New-Brush "#FFFFFF"
    } else {
        $window.Title = "Legion Go Driver Manager"
        $TxtSubtitle.Text = "Simple 3-step AMD graphics driver installer for Lenovo Legion Go (Z1 Extreme)"
        $BtnExitPostDdu.Visibility = [System.Windows.Visibility]::Collapsed

        $SimpleStep0Card.Opacity = 1.0
        $SimpleStep0Card.BorderBrush = New-Brush "#E2E6EC"
        $SimpleStep0Badge.Background = New-Brush "#EBF4FC"
        $SimpleStep0Badge.BorderBrush = New-Brush "#0067C0"
        $TxtStep0Badge.Text = "1"
        $TxtStep0Badge.FontSize = 16
        $TxtStep0Badge.Foreground = New-Brush "#0067C0"

        $SimpleStep1Card.Opacity = 1.0
        $SimpleStep1Card.BorderBrush = New-Brush "#E2E6EC"
        $SimpleStep1Badge.Background = New-Brush "#FFF4E5"
        $SimpleStep1Badge.BorderBrush = New-Brush "#D97706"
        $TxtStep1Badge.Text = "2"
        $TxtStep1Badge.FontSize = 16
        $TxtStep1Badge.Foreground = New-Brush "#B45309"
        $TxtSimpleStep1Desc.Text = "Choose the ASUS file for checks and backup. Cleanup changes driver settings for all devices. Reopen manually after reboot."
        $BtnSimpleStep1.Content = "Clean & Reboot"

        $SimpleStep2Card.BorderBrush = New-Brush "#0067C0"
        $SimpleStep2Card.BorderThickness = New-Object System.Windows.Thickness(1.5)
        $SimpleStep2Badge.Background = New-Brush "#EBF4FC"
        $TxtStep2Badge.Foreground = New-Brush "#0067C0"
    }
    Invoke-UiPump
}

function Set-ControlsBusy([bool]$Busy) {
    $enabled = -not $Busy
    $hwOk = ($script:UiState.Hardware -ne $null -and $script:UiState.Hardware.IsLenovoLegionGo -and $script:UiState.Hardware.IsRyzenZ1Extreme -and $script:UiState.Hardware.IsRadeon780M)
    $hasBackup = ($CmbBackups.SelectedItem -ne $null)

    $BtnNavSimple.IsEnabled        = $enabled
    $BtnNavAdvanced.IsEnabled      = $enabled
    $BtnSimpleDownloadAsus.IsEnabled = $enabled
    $BtnSimpleStep1.IsEnabled      = ($enabled -and $hwOk -and (-not $script:UiState.IsPostDduMode))
    $BtnSimpleStep2.IsEnabled      = ($enabled -and $hwOk)
    $ChkSimpleAutoSw.IsEnabled     = $enabled
    $ChkSimpleAutoReboot.IsEnabled = $enabled
    $BtnSimpleRestore.IsEnabled    = ($enabled -and $hasBackup)
    $BtnSimpleOpenAdv.IsEnabled    = $enabled

    $BtnRescan.IsEnabled           = $enabled
    $BtnExitPostDdu.IsEnabled      = $enabled
    $BtnSelectFile.IsEnabled       = $enabled
    $BtnSelectFolder.IsEnabled     = ($enabled -and (-not $script:UiState.IsPostDduMode))
    $BtnReinstallAmdSw.IsEnabled   = $enabled
    $BtnFetchMsStore.IsEnabled     = $enabled
    $BtnUninstallAmdSw.IsEnabled   = $enabled
    $BtnBackup.IsEnabled           = ($enabled -and $script:UiState.Hardware -ne $null -and (-not [string]::IsNullOrWhiteSpace($script:UiState.Hardware.CurrentInfName)) -and (-not $script:UiState.Hardware.IsBasicDisplayAdapter))
    $BtnRollback.IsEnabled         = ($enabled -and $hasBackup)
    $ChkWuLock.IsEnabled           = ($enabled -and (-not $script:UiState.IsPostDduMode))
    $BtnRestoreWu.IsEnabled        = ($enabled -and (-not $script:UiState.IsPostDduMode))
    $BtnInstall.IsEnabled          = ($enabled -and ($script:UiState.Package -ne $null) -and $hasBackup -and ($script:UiState.Validation -ne $null) -and $script:UiState.Validation.AllCriticalPassed)
    Invoke-UiPump
}

function Refresh-AmdSoftwareUi {
    $sw = Get-AmdControlSoftwareStatus
    $TxtAmdSwStatus.Text = $sw.Summary
    $TxtAmdSwSource.Text = "Microsoft Store (Product ID: 9NZ1BJQN6BHL)"
    Invoke-UiPump
}

function Render-Checklist($Checks, [string]$HeaderTitle) {
    $TxtChecklistHdr.Text = $HeaderTitle
    $PnlChecks.Children.Clear()
    foreach ($c in @($Checks)) {
        $bg = "#FDECEC"; $fg = "#C50F1F"
        if ($c.Severity -eq "PASS") { $bg = "#EBF7EB"; $fg = "#107C10" }
        elseif ($c.Severity -eq "WARN") { $bg = "#FFF4E5"; $fg = "#9D5D00" }

        $border = New-Object System.Windows.Controls.Border
        $border.Background = New-Brush $bg
        $border.CornerRadius = New-Object System.Windows.CornerRadius(5)
        $border.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
        $border.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $grid = New-Object System.Windows.Controls.Grid
        $col1 = New-Object System.Windows.Controls.ColumnDefinition
        $col1.Width = New-Object System.Windows.GridLength(52)
        $col2 = New-Object System.Windows.Controls.ColumnDefinition
        $col2.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $grid.ColumnDefinitions.Add($col1)
        $grid.ColumnDefinitions.Add($col2)

        $lblStatus = New-Object System.Windows.Controls.TextBlock
        $lblStatus.Text = $c.Severity
        $lblStatus.FontWeight = [System.Windows.FontWeights]::Bold
        $lblStatus.FontSize = 11.5
        $lblStatus.Foreground = New-Brush $fg
        [System.Windows.Controls.Grid]::SetColumn($lblStatus, 0)

        $sp = New-Object System.Windows.Controls.StackPanel
        $lblName = New-Object System.Windows.Controls.TextBlock
        $lblName.Text = $c.Name
        $lblName.FontWeight = [System.Windows.FontWeights]::SemiBold
        $lblName.FontSize = 12.5
        $lblName.Foreground = New-Brush "#14181F"

        $lblDet = New-Object System.Windows.Controls.TextBlock
        $lblDet.Text = $c.Details
        $lblDet.FontSize = 11.5
        $lblDet.Foreground = New-Brush "#5C6675"
        $lblDet.TextWrapping = "Wrap"

        [void]$sp.Children.Add($lblName)
        [void]$sp.Children.Add($lblDet)
        [System.Windows.Controls.Grid]::SetColumn($sp, 1)

        [void]$grid.Children.Add($lblStatus)
        [void]$grid.Children.Add($sp)
        $border.Child = $grid
        [void]$PnlChecks.Children.Add($border)
    }
    Invoke-UiPump
}

function Update-ValidationState {
    if ($script:UiState.Hardware -eq $null) { return }
    $val = Get-PreInstallValidation -Hardware $script:UiState.Hardware -Package $script:UiState.Package -Backup $CmbBackups.SelectedItem
    $script:UiState.Validation = $val
    Render-Checklist -Checks $val.Checks -HeaderTitle "Safety & Compatibility Gates (7 Checks)"

    if ($script:UiState.Package -eq $null) {
        $TxtPackageVer.Text = "No package loaded"
        $TxtCompat.Text = "Awaiting driver package"
        $TxtCompat.Foreground = New-Brush "#9D5D00"
    } else {
        $p = $script:UiState.Package
        $TxtPackageVer.Text = "$($p.DriverVersion) ($($p.DriverDate)) - $($p.InfFileName)"
        $TxtCompat.Text = $p.CompatibilitySummary
        $TxtCompat.Foreground = if ($val.AllCriticalPassed) { New-Brush "#107C10" } else { New-Brush "#C50F1F" }
    }

    if ($CmbBackups.SelectedItem -ne $null) {
        $TxtSimpleBackupInfo.Text = "Saved Lenovo backup ready: v$($CmbBackups.SelectedItem.OriginalDriverVersion) ($($CmbBackups.SelectedItem.CreatedLocal))"
    } else {
        $TxtSimpleBackupInfo.Text = "No backup saved yet - Step 2 or Step 3 will automatically back up your Lenovo driver first."
    }

    Refresh-AmdSoftwareUi
    Set-ControlsBusy $false
}

function Refresh-All {
    Set-ControlsBusy $true
    Set-Progress 20 "Scanning your Legion Go..."
    try {
        $hw = Get-LegionGoHardwareInfo
        $disp = Get-DisplaySnapshot
        $wu = Get-WuPolicyState
        $backups = @(Get-AvailableBackups)

        $script:UiState.Hardware = $hw
        $script:UiState.Display  = $disp

        # Simple View pills
        $TxtSimpleDevice.Text  = if ($hw.IsLenovoLegionGo -and $hw.IsRyzenZ1Extreme) { "Legion Go (Z1 Extreme)" } else { "$($hw.SystemManufacturer) $($hw.SystemModel)" }
        $TxtSimpleDriver.Text  = if ($hw.IsBasicDisplayAdapter) { "Clean (Basic Display)" } else { "v$($hw.CurrentDriverVersion)" }
        $TxtSimpleDisplay.Text = if ($disp.HasNative2560x1600) { "2560x1600 OK" } else { $disp.CurrentModeSummary }
        $TxtSimpleLock.Text    = if ($wu.IsFullLockActive) { "ON (Protected)" } else { "OFF" }
        $TxtSimpleLock.Foreground = if ($wu.IsFullLockActive) { New-Brush "#107C10" } else { New-Brush "#9D5D00" }

        # Advanced View details
        $TxtDevice.Text  = "$($hw.SystemManufacturer) $($hw.SystemModel)"
        $TxtCpu.Text     = $hw.ProcessorName
        $TxtGpu.Text     = $hw.GpuName
        $TxtHwid.Text    = $hw.PrimaryHardwareId
        $TxtDriver.Text  = "$($hw.CurrentDriverVersion) ($($hw.CurrentDriverDate), $($hw.CurrentInfName))"
        $TxtStatus.Text  = "$($hw.DeviceStatus) (Error Code: $($hw.ConfigManagerErrorCode))"
        $TxtDisplay.Text = "$($disp.CurrentModeSummary) | Native 2560x1600 Rates: $($disp.NativeRefreshSummary)"

        $script:UiState.SuppressWuEvents = $true
        $ChkWuLock.IsChecked = $wu.IsFullLockActive
        $TxtWuStatus.Text = $wu.StatusDescription
        $script:UiState.SuppressWuEvents = $false

        $script:UiState.SuppressBackupEvents = $true
        try {
            $CmbBackups.Items.Clear()
            foreach ($b in $backups) { [void]$CmbBackups.Items.Add($b) }
            if ($script:UiState.ResumeState -and $script:UiState.ResumeState.BackupId) {
                $CmbBackups.SelectedItem = $backups | Where-Object BackupId -eq $script:UiState.ResumeState.BackupId | Select-Object -First 1
            } elseif ($CmbBackups.Items.Count -gt 0) { $CmbBackups.SelectedIndex = 0 }
        } finally {
            $script:UiState.SuppressBackupEvents = $false
        }

        Apply-PostDduUiLayout
        Update-ValidationState

        if ($script:UiState.IsPostDduMode) {
            Set-Banner "Recovery session pending. Select the same preflight ASUS installer or restore the recorded backup." "PASS"
        } elseif (-not ($hw.IsLenovoLegionGo -and $hw.IsRyzenZ1Extreme -and $hw.IsRadeon780M)) {
            Set-Banner "Unsupported device detected: This tool requires an original Lenovo Legion Go (Ryzen Z1 Extreme / Radeon 780M)." "FAIL"
        } elseif (-not $disp.HasNative2560x1600) {
            Set-Banner "Warning: Native 2560x1600 display mode is not currently active. Install a driver or click 'Restore Lenovo Driver'." "WARN"
        } else {
            Set-Banner "Lenovo Legion Go (Z1 Extreme / Radeon 780M) verified. Download the ASUS driver in Step 1, then run Step 2 and Step 3." "PASS"
        }

        Set-Progress 100 "Ready."
    } catch {
        Write-AppLog ("System scan failed: " + $_.Exception.Message) "ERROR"
        Set-Banner ("Scan failed: " + $_.Exception.Message) "FAIL"
    } finally {
        Set-ControlsBusy $false
    }
}

function Inspect-SelectedPackage([string]$Path) {
    Set-ControlsBusy $true
    Set-Progress 20 "Inspecting driver package..."
    try {
        $pkg = Load-AsusDriverPackage -InputPath $Path -Hardware $script:UiState.Hardware -RequireExeOnly $script:UiState.IsPostDduMode
        $script:UiState.Package = $pkg
        Update-ValidationState

        if (-not $pkg.IsHardwareIdCompatible) {
            Set-Banner "Blocked: This driver does not support the Legion Go's Radeon 780M / Z1 Extreme GPU." "FAIL"
        } elseif (-not $pkg.IsSignatureValid) {
            Set-Banner ("Blocked: " + $pkg.SignatureStatus) "FAIL"
        } elseif ($pkg.HasEdidOrMonitorOverride) {
            Set-Banner "Blocked: Package contains monitor/EDID override directives that could harm your 2560x1600 display." "FAIL"
        } elseif ($script:UiState.Validation.AllCriticalPassed) {
            Set-Banner ("Package v{0} passed all 7 safety checks and is ready to install." -f $pkg.DriverVersion) "PASS"
        } else {
            Set-Banner "Package inspected. Create a backup first before installing manually." "WARN"
        }
        Set-Progress 100 "Package inspection complete."
    } catch {
        $script:UiState.Package = $null
        Update-ValidationState
        Write-AppLog ("Package inspection failed: " + $_.Exception.Message) "ERROR"
        Set-Banner $_.Exception.Message "FAIL"
        Set-Progress 0 "Package inspection failed."
    } finally {
        Set-ControlsBusy $false
    }
}

function Run-RollbackWorkflow {
    $bkp = $CmbBackups.SelectedItem
    if (-not $bkp) { return }
    $ans = [System.Windows.MessageBox]::Show("Restore your backed-up Lenovo driver v$($bkp.OriginalDriverVersion) ($($bkp.OriginalOemInfName))?", "Restore Lenovo Driver", "YesNo", "Question", "No")
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Set-ControlsBusy $true
    Set-Progress 20 "Restoring backed-up Lenovo driver..."
    try {
        $rb = Invoke-RollbackToBackup -Backup $bkp
        if ($rb.Success) {
            $script:UiState.IsPostDduMode = $false
            $script:UiState.ResumeState = $null
        }
        Refresh-All
        Set-Progress 100 $(if ($rb.Success) { "Restore complete." } else { "Restore failed." })
        Set-Banner $rb.Message $(if ($rb.Success) { "PASS" } else { "FAIL" })
        [System.Windows.MessageBox]::Show($rb.Message, $(if ($rb.Success) { "Restore Complete" } else { "Restore Failed" }), "OK", $(if ($rb.Success) { "Information" } else { "Error" })) | Out-Null
    } catch {
        Write-AppLog ("Rollback failed: " + $_.Exception.Message) "ERROR"
        Set-Banner ("Restore failed: " + $_.Exception.Message) "FAIL"
    } finally {
        Set-ControlsBusy $false
    }
}

# Navigation Handlers
$BtnNavSimple.Add_Click({ Switch-ActiveView "Simple" })
$BtnNavAdvanced.Add_Click({ Switch-ActiveView "Advanced" })
$BtnSimpleOpenAdv.Add_Click({ Switch-ActiveView "Advanced" })
$BtnRescan.Add_Click({ Refresh-All })
$CmbBackups.Add_SelectionChanged({ if (-not $script:UiState.SuppressBackupEvents) { Update-ValidationState } })

$BtnExitPostDdu.Add_Click({
    $ans = [System.Windows.MessageBox]::Show("Exit Post-Clean Mode and unlock all Step 1 / Advanced controls?", "Exit Post-Clean Mode", "YesNo", "Question", "No")
    if ($ans -eq [System.Windows.MessageBoxResult]::Yes) {
        Clear-DduResumeState
        $script:UiState.IsPostDduMode = $false
        $script:UiState.ResumeState = $null
        Refresh-All
    }
})

# STEP 1: Open Official ASUS ROG Ally (2023) Driver Download Page
$BtnSimpleDownloadAsus.Add_Click({
    $asusUrl = "https://rog.asus.com/fi/gaming-handhelds/rog-ally/rog-ally-2023/helpdesk_download/"
    try {
        Start-Process $asusUrl
        Write-AppLog ("Opened official ASUS ROG Ally download page: " + $asusUrl)
        Set-Banner "Opened ASUS ROG Ally support page in your browser. Expand 'Graphics' and download the latest AMD Graphic Driver .exe, then run Step 2." "PASS"
    } catch {
        Write-AppLog ("Could not open browser: " + $_.Exception.Message) "ERROR"
        [System.Windows.MessageBox]::Show("Could not open browser automatically. Open this link manually:`r`n$asusUrl", "ASUS Download Link", "OK", "Information") | Out-Null
    }
})

# STEP 2: Clean Old Driver, Lock Windows & Reboot
$BtnSimpleStep1.Add_Click({
    $hw = $script:UiState.Hardware
    $disp = $script:UiState.Display
    $bkp = $CmbBackups.SelectedItem

    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "Select ASUS installer for mandatory pre-clean validation"
    $dlg.Filter = "ASUS Graphics Driver Installer (*.exe)|*.exe"
    if ($dlg.ShowDialog() -ne $true) { return }
    $bkpLine = "Validate replacement installer and create a fresh backup of your active driver"
    $msg = "STEP 2: CLEAN UNINSTALL & REBOOT`r`n`r`n" +
           "This will automatically:`r`n" +
           "1. $bkpLine`r`n" +
           "2. Change machine-wide Windows driver-update and device-search settings`r`n" +
           "3. Remove only the active AMD display package (not Radeon Software)`r`n" +
           "4. Reboot, then manually reopen this app and select the SAME ASUS installer`r`n`r`n" +
           "Save any open work first. Continue?"

    $ans = [System.Windows.MessageBox]::Show($msg, "Step 2: Clean & Reboot", "YesNo", "Warning", "No")
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Set-ControlsBusy $true
    try {
        $dduParams = @{
            Hardware          = $hw
            Display           = $disp
            ExistingBackup    = $bkp
            DriverExePath     = $dlg.FileName
            RebootImmediately = $true
        }
        $res = Invoke-DduCleanUninstallAndReboot @dduParams
        Set-Banner $res.Message "PASS"
    } catch {
        Write-AppLog ("DDU Clean Uninstall failed: " + $_.Exception.Message) "ERROR"
        Set-Banner ("Clean Uninstall failed: " + $_.Exception.Message) "FAIL"
        [System.Windows.MessageBox]::Show($_.Exception.Message, "Clean Uninstall Error", "OK", "Error") | Out-Null
        Set-ControlsBusy $false
    }
})

# STEP 2: 1-Click Select ASUS Driver (.exe) & Install Everything + Reboot
$BtnSimpleStep2.Add_Click({
    $hw = $script:UiState.Hardware
    if (-not ($hw -and $hw.IsLenovoLegionGo -and $hw.IsRyzenZ1Extreme -and $hw.IsRadeon780M)) {
        [System.Windows.MessageBox]::Show("Original Lenovo Legion Go (Ryzen Z1 Extreme / Radeon 780M) is required.", "Unsupported Hardware", "OK", "Error") | Out-Null
        return
    }

    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "Select Official ASUS ROG Ally Graphics Driver (.exe)"
    $dlg.Filter = "ASUS Graphics Driver Installer (*.exe)|*.exe"
    if ($dlg.ShowDialog() -ne $true) { return }

    Set-ControlsBusy $true
    Set-Progress 5 "Preparing automatic ASUS driver install..."
    try {
        $bkp = $CmbBackups.SelectedItem
        if (-not $bkp -or (-not (Test-Path -LiteralPath $bkp.ExportedInfPath))) {
            if ($hw.IsBasicDisplayAdapter) {
                throw "No Lenovo driver backup found and GPU is on Microsoft Basic Display Adapter. Restore a backup or install Lenovo driver first."
            }
            Set-Progress 10 "Backing up your current Lenovo driver first..."
            $bkp = New-LegionGoDriverBackup -Hardware $hw -Display $script:UiState.Display
            $script:UiState.SuppressBackupEvents = $true
            try {
                $CmbBackups.Items.Insert(0, $bkp)
                $CmbBackups.SelectedIndex = 0
            } finally {
                $script:UiState.SuppressBackupEvents = $false
            }
        }

        Set-Progress 22 "Verifying signature & unpacking ASUS .exe..."
        $pkg = Load-AsusDriverPackage -InputPath $dlg.FileName -Hardware $hw -RequireExeOnly $true
        $script:UiState.Package = $pkg
        Update-ValidationState

        if (-not $script:UiState.Validation.AllCriticalPassed) {
            $fails = (@($script:UiState.Validation.Checks | Where-Object { $_.Severity -eq "FAIL" } | ForEach-Object { "- " + $_.Name + ": " + $_.Details }) -join "`r`n")
            Set-Banner "Install blocked by safety checks. Open 'Advanced & Logs' for full details." "FAIL"
            [System.Windows.MessageBox]::Show("Installation blocked by mandatory safety checks:`r`n`r`n" + $fails, "Safety Check Failed", "OK", "Error") | Out-Null
            return
        }

        $autoSw     = [bool]$ChkSimpleAutoSw.IsChecked
        $autoReboot = [bool]$ChkSimpleAutoReboot.IsChecked

        $confirmMsg = "READY TO INSTALL ASUS DRIVER`r`n`r`n" +
                      "Driver Version   : v$($pkg.DriverVersion) ($($pkg.DriverDate))`r`n" +
                      "Catalog signature: Verified ($($pkg.SignerSubject))`r`n" +
                      "Radeon Software  : " + $(if ($autoSw) { "Open Microsoft Store to update manually" } else { "Skip" }) + "`r`n" +
                      "Display Safety   : Checks native 2560x1600 mode availability`r`n" +
                      "Auto-Reboot      : " + $(if ($autoReboot) { "Yes (after verification)" } else { "No" }) + "`r`n`r`n" +
                      "Start installation now?"

        $ans = [System.Windows.MessageBox]::Show($confirmMsg, "Confirm Install", "YesNo", "Question", "No")
        if ($ans -ne [System.Windows.MessageBoxResult]::Yes) {
            Write-AppLog "User cancelled installation."
            Set-Progress 0 "Cancelled."
            return
        }

        $baselineDisp = if ($script:UiState.ResumeState -and $script:UiState.ResumeState.PreCleanDisplay) { $script:UiState.ResumeState.PreCleanDisplay } else { $script:UiState.Display }
        $installParams = @{
            PreHardware            = $hw
            PreDisplay             = $baselineDisp
            Package                = $pkg
            Backup                 = $bkp
            EnsureWuLock           = [bool]$ChkWuLock.IsChecked
            InstallControlSoftware = $autoSw
            AutoRebootAfterInstall = $autoReboot
        }
        $outcome = Invoke-VerifiedDriverInstall @installParams

        if ($outcome.Success -and -not (Get-DduResumeState)) {
            $script:UiState.IsPostDduMode = $false
            $script:UiState.ResumeState = $null
            Apply-PostDduUiLayout
        }
        if ($outcome.PostHardware) {
            $script:UiState.Hardware = $outcome.PostHardware
            $TxtSimpleDriver.Text = "v$($outcome.PostHardware.CurrentDriverVersion)"
            $TxtDriver.Text = "$($outcome.PostHardware.CurrentDriverVersion) ($($outcome.PostHardware.CurrentDriverDate), $($outcome.PostHardware.CurrentInfName))"
            $TxtStatus.Text = "$($outcome.PostHardware.DeviceStatus) (Error Code: $($outcome.PostHardware.ConfigManagerErrorCode))"
        }
        if ($outcome.PostDisplay) {
            $script:UiState.Display = $outcome.PostDisplay
            $TxtSimpleDisplay.Text = if ($outcome.PostDisplay.HasNative2560x1600) { "2560x1600 OK" } else { $outcome.PostDisplay.CurrentModeSummary }
            $TxtDisplay.Text = "$($outcome.PostDisplay.CurrentModeSummary) | Native 2560x1600 Rates: $($outcome.PostDisplay.NativeRefreshSummary)"
        }
        Refresh-AmdSoftwareUi
        if (@($outcome.PostChecks).Count -gt 0) {
            Render-Checklist -Checks $outcome.PostChecks -HeaderTitle "Post-Installation Verification Results"
        }

        Set-Banner $outcome.Summary $(if ($outcome.Success -and -not (Get-DduResumeState)) { "PASS" } else { "FAIL" })
        if (-not $outcome.RebootScheduled) {
            [System.Windows.MessageBox]::Show($outcome.Summary, $(if ($outcome.Success -and -not (Get-DduResumeState)) { "Installation Complete" } else { "Installation Warning" }), "OK", $(if ($outcome.Success -and -not (Get-DduResumeState)) { "Information" } else { "Warning" })) | Out-Null
        }
    } catch {
        Write-AppLog ("1-Click ASUS install failed: " + $_.Exception.Message) "ERROR"
        Set-Banner ("Install failed: " + $_.Exception.Message) "FAIL"
        [System.Windows.MessageBox]::Show($_.Exception.Message, "Install Error", "OK", "Error") | Out-Null
    } finally {
        Set-ControlsBusy $false
    }
})

# Rollback buttons (Simple + Advanced share the same safe workflow)
$BtnSimpleRestore.Add_Click({ Run-RollbackWorkflow })
$BtnRollback.Add_Click({ Run-RollbackWorkflow })

# Advanced View Handlers
$BtnSelectFile.Add_Click({
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = "Select Driver Package (.exe / .zip / .inf)"
    $dlg.Filter = "Driver Packages (*.exe;*.zip;*.inf)|*.exe;*.zip;*.inf|All Files (*.*)|*.*"
    if ($dlg.ShowDialog() -eq $true) {
        Inspect-SelectedPackage $dlg.FileName
    }
})

$BtnSelectFolder.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select Extracted Graphics Driver Folder"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        Inspect-SelectedPackage $dlg.SelectedPath
    }
})

$BtnReinstallAmdSw.Add_Click({
    $dir = if ($script:UiState.Package -ne $null) { $script:UiState.Package.ExtractedDirectory } else { "" }
    $ans = [System.Windows.MessageBox]::Show("Open Microsoft Store to update Radeon Software manually?", "Reinstall AMD Radeon Software", "YesNo", "Question", "No")
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Set-ControlsBusy $true
    Set-Progress 15 "Updating AMD Radeon Software..."
    try {
        $res = Install-RadeonControlSoftware -DriverPackageDir $dir -ForceMicrosoftStore $false
        Refresh-AmdSoftwareUi
        Set-Progress 100 "AMD Radeon Software update complete."
        Set-Banner $res.Message $(if ($res.Success) { "PASS" } else { "FAIL" })
        [System.Windows.MessageBox]::Show($res.Message, "AMD Radeon Software", "OK", $(if ($res.Success) { "Information" } else { "Warning" })) | Out-Null
    } catch {
        Write-AppLog ("AMD Radeon Software error: " + $_.Exception.Message) "ERROR"
        Set-Banner $_.Exception.Message "FAIL"
    } finally {
        Set-ControlsBusy $false
    }
})

$BtnFetchMsStore.Add_Click({
    $ans = [System.Windows.MessageBox]::Show("Open Microsoft Store to update Radeon Software manually?", "Fetch from Microsoft Store", "YesNo", "Question", "No")
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Set-ControlsBusy $true
    Set-Progress 15 "Fetching AMD Radeon Software from Microsoft Store..."
    try {
        $res = Install-RadeonControlSoftware -DriverPackageDir "" -ForceMicrosoftStore $true
        Refresh-AmdSoftwareUi
        Set-Progress 100 "Microsoft Store fetch finished."
        Set-Banner $res.Message $(if ($res.Success) { "PASS" } else { "FAIL" })
        [System.Windows.MessageBox]::Show($res.Message, "Microsoft Store", "OK", $(if ($res.Success) { "Information" } else { "Warning" })) | Out-Null
    } catch {
        Write-AppLog ("Microsoft Store fetch error: " + $_.Exception.Message) "ERROR"
        Set-Banner $_.Exception.Message "FAIL"
    } finally {
        Set-ControlsBusy $false
    }
})

$BtnUninstallAmdSw.Add_Click({
    $ans = [System.Windows.MessageBox]::Show("Uninstall existing AMD Radeon Software control panel? (Display driver stays installed.)", "Uninstall AMD Radeon Software", "YesNo", "Warning", "No")
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Set-ControlsBusy $true
    Set-Progress 30 "Uninstalling AMD Radeon Software..."
    try {
        $cnt = Uninstall-OldRadeonControlSoftware
        Refresh-AmdSoftwareUi
        Set-Progress 100 "Uninstall complete."
        Set-Banner "Removed old AMD Radeon Software ($cnt item(s))." "PASS"
    } catch {
        Write-AppLog ("Uninstall failed: " + $_.Exception.Message) "ERROR"
        Set-Banner $_.Exception.Message "FAIL"
    } finally {
        Set-ControlsBusy $false
    }
})

$BtnBackup.Add_Click({
    Set-ControlsBusy $true
    Set-Progress 15 "Creating Lenovo driver backup..."
    try {
        $manifest = New-LegionGoDriverBackup -Hardware $script:UiState.Hardware -Display $script:UiState.Display
        $script:UiState.SuppressBackupEvents = $true
        try {
            $CmbBackups.Items.Insert(0, $manifest)
            $CmbBackups.SelectedIndex = 0
        } finally {
            $script:UiState.SuppressBackupEvents = $false
        }
        Update-ValidationState
        Set-Progress 100 ("Backup complete: " + $manifest.BackupId)
        Set-Banner ("Backup '{0}' created cleanly (v{1})." -f $manifest.BackupId, $manifest.OriginalDriverVersion) "PASS"
    } catch {
        Write-AppLog ("Backup failed: " + $_.Exception.Message) "ERROR"
        Set-Banner ("Backup failed: " + $_.Exception.Message) "FAIL"
        [System.Windows.MessageBox]::Show($_.Exception.Message, "Backup Error", "OK", "Error") | Out-Null
    } finally {
        Set-ControlsBusy $false
    }
})

$BtnInstall.Add_Click({
    $pkg = $script:UiState.Package
    $bkp = $CmbBackups.SelectedItem
    $hw  = $script:UiState.Hardware
    if (-not $pkg -or -not $bkp) { return }

    Update-ValidationState
    if (-not $script:UiState.Validation.AllCriticalPassed) {
        [System.Windows.MessageBox]::Show("One or more mandatory safety checks failed.", "Safety Gate Blocked", "OK", "Warning") | Out-Null
        return
    }

    $autoSw = [bool]$ChkSimpleAutoSw.IsChecked
    $autoRb = [bool]$ChkSimpleAutoReboot.IsChecked
    $ans = [System.Windows.MessageBox]::Show("Install verified driver v$($pkg.DriverVersion) ($($pkg.InfFileName))?", "Confirm Manual Install", "YesNo", "Warning", "No")
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }

    Set-ControlsBusy $true
    try {
        $baselineDisp = if ($script:UiState.ResumeState -and $script:UiState.ResumeState.PreCleanDisplay) { $script:UiState.ResumeState.PreCleanDisplay } else { $script:UiState.Display }
        $installParams = @{
            PreHardware            = $hw
            PreDisplay             = $baselineDisp
            Package                = $pkg
            Backup                 = $bkp
            EnsureWuLock           = ([bool]$ChkWuLock.IsChecked -or $script:UiState.IsPostDduMode)
            InstallControlSoftware = $autoSw
            AutoRebootAfterInstall = $autoRb
        }
        $outcome = Invoke-VerifiedDriverInstall @installParams
        if ($outcome.Success -and -not (Get-DduResumeState)) {
            $script:UiState.IsPostDduMode = $false
            $script:UiState.ResumeState = $null
            Apply-PostDduUiLayout
        }
        Refresh-All
        if (@($outcome.PostChecks).Count -gt 0) {
            Render-Checklist -Checks $outcome.PostChecks -HeaderTitle "Post-Installation Verification Results"
        }
        Set-Banner $outcome.Summary $(if ($outcome.Success -and -not (Get-DduResumeState)) { "PASS" } else { "FAIL" })
        if (-not $outcome.RebootScheduled) {
            [System.Windows.MessageBox]::Show($outcome.Summary, "Install Result", "OK", $(if ($outcome.Success -and -not (Get-DduResumeState)) { "Information" } else { "Warning" })) | Out-Null
        }
    } catch {
        Write-AppLog ("Installation exception: " + $_.Exception.Message) "ERROR"
        Set-Banner ("Installation failed: " + $_.Exception.Message) "FAIL"
        [System.Windows.MessageBox]::Show($_.Exception.Message, "Installation Error", "OK", "Error") | Out-Null
    } finally {
        Set-ControlsBusy $false
    }
})

$wuToggleHandler = {
    if ($script:UiState.SuppressWuEvents) { return }
    try {
        $enable = [bool]$ChkWuLock.IsChecked
        Set-WuDriverExclusion -Enable $enable
        $wu = Get-WuPolicyState
        $TxtWuStatus.Text = $wu.StatusDescription
        $TxtSimpleLock.Text = if ($wu.IsFullLockActive) { "ON (Protected)" } else { "OFF" }
        $TxtSimpleLock.Foreground = if ($wu.IsFullLockActive) { New-Brush "#107C10" } else { New-Brush "#9D5D00" }
        Set-Banner $(if ($enable) { "Machine-wide driver-update settings enabled. Other device drivers may be affected." } else { "Machine-wide driver-update settings set to allow drivers; restore baseline for original settings." }) "PASS"
    } catch {
        Write-AppLog ("Failed to update WU policy: " + $_.Exception.Message) "ERROR"
        [System.Windows.MessageBox]::Show($_.Exception.Message, "Registry Policy Error", "OK", "Error") | Out-Null
    }
}
$ChkWuLock.Add_Checked($wuToggleHandler)
$ChkWuLock.Add_Unchecked($wuToggleHandler)

$BtnRestoreWu.Add_Click({
    try {
        Restore-WuPolicyDefaults
        $wu = Get-WuPolicyState
        $script:UiState.SuppressWuEvents = $true
        $ChkWuLock.IsChecked = $wu.IsFullLockActive
        $TxtWuStatus.Text = $wu.StatusDescription
        $TxtSimpleLock.Text = if ($wu.IsFullLockActive) { "ON (Protected)" } else { "OFF" }
        $TxtSimpleLock.Foreground = if ($wu.IsFullLockActive) { New-Brush "#107C10" } else { New-Brush "#9D5D00" }
        $script:UiState.SuppressWuEvents = $false
        Set-Banner "Windows Update & Device Driver Search restored to original defaults." "PASS"
    } catch {
        Write-AppLog ("Restore WU defaults failed: " + $_.Exception.Message) "ERROR"
        [System.Windows.MessageBox]::Show($_.Exception.Message, "Restore Error", "OK", "Error") | Out-Null
    }
})

$BtnExportLog.Add_Click({
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = "Export Installation Log"
    $dlg.Filter = "Log Files (*.log)|*.log|Text Files (*.txt)|*.txt"
    $dlg.FileName = "LegionGoDriverManager_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".log"
    if ($dlg.ShowDialog() -eq $true) {
        [System.IO.File]::WriteAllLines($dlg.FileName, $script:LogLines)
        Write-AppLog ("Exported log to: " + $dlg.FileName)
    }
})

$window.Add_ContentRendered({
    Write-AppLog ("Legion Go Driver Manager V13-dev started (PostDduMode={0}, Elevated Administrator)." -f $script:UiState.IsPostDduMode)
    Refresh-All
})

[void]$window.ShowDialog()
} catch {
    $errDetails = "FATAL STARTUP ERROR:`r`n" + $_.Exception.Message + "`r`n`r`nAt: " + $_.InvocationInfo.PositionMessage + "`r`n`r`nStack:`r`n" + $_.ScriptStackTrace
    Write-Host $errDetails -ForegroundColor Red
    try {
        $crashDir = Join-Path $env:ProgramFiles "LegionGoDriverManager-V13-Data\Logs"
        New-Item -ItemType Directory -Path $crashDir -Force | Out-Null
        $crashFile = Join-Path $crashDir ("crash_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".log")
        Set-Content -LiteralPath $crashFile -Value $errDetails -Encoding ASCII
        Write-Host ("Saved crash report to: " + $crashFile) -ForegroundColor Yellow
    } catch { }
    if (-not $ConsoleMode) {
        try {
            Add-Type -AssemblyName PresentationFramework -ErrorAction SilentlyContinue
            [System.Windows.MessageBox]::Show($errDetails, "Legion Go Driver Manager - Startup Error", "OK", "Error") | Out-Null
        } catch { }
    }
    exit 1
}
