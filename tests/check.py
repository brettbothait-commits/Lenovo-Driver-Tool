"""Static regression checks. Never run driver code."""
from pathlib import Path
from xml.etree import ElementTree
root = Path(__file__).resolve().parents[1]
engine = (root / 'LegionGoDriverEngine.ps1').read_text()
ui = (root / 'LegionGoDriverManager.ps1').read_text()
ElementTree.fromstring(ui.split("[xml]$xaml = @'",1)[1].split("\n'@",1)[0])
for file in root.glob('*.bat'):
    assert 'Unblock-File' not in file.read_text()
    assert 'Bypass' not in file.read_text()
assert 'Register-ScheduledTask' not in engine
assert 'accept-package-agreements' not in engine
clean = engine.split('function Invoke-DduCleanUninstallAndReboot',1)[1].split('function Remove-InfComment',1)[0]
assert clean.index('Load-AsusDriverPackage') < clean.index('New-LegionGoDriverBackup') < clean.index('Get-PreInstallValidation') < clean.index('Set-WuDriverExclusion') < clean.index('/delete-driver')
assert '/force' not in clean and 'otherUsers.Count' in clean
assert 'Test-VerifiedBackup $Backup' in engine
assert '$active.CurrentDriverVersion -eq $Backup.OriginalDriverVersion' in engine
assert 'PackageSha256' in clean and 'PackageSha256' in engine.split('function Invoke-VerifiedDriverInstall')[1]
print('Static checks passed, including XAML parsing')
