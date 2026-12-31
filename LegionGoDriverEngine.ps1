# LegionGoDriverEngine.ps1
# Native Windows 11 driver verification, display protection, targeted cleanup + manual resume,
# double-layer Windows auto-driver blocking, backup/rollback, PnPUtil, and AMD Radeon Software engine.
# Pure Windows PowerShell 5.1 (.NET Framework 4.8) + Strict C# 5.0 + Pure 7-bit ASCII.

Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Security

# ------------------------------------------------------------------------------
# Native Win32 Interop & Thread-Safe Helpers (Strict C# 5.0)
# ------------------------------------------------------------------------------
if (-not ("LegionGoNative.DisplayHelper" -as [type])) {
    $nativeCode = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using Microsoft.Win32.SafeHandles;

namespace LegionGoNative
{
    public class DisplayModeRecord
    {
        public int Width { get; set; }
        public int Height { get; set; }
        public int RefreshRateHz { get; set; }
        public int BitsPerPel { get; set; }

        public bool IsNativeLegionGoResolution
        {
            get { return (Width == 2560 && Height == 1600) || (Width == 1600 && Height == 2560); }
        }
    }

    public class DisplaySnapshotRecord
    {
        public string CapturedUtc { get; set; }
        public string DeviceName { get; set; }
        public string MonitorString { get; set; }
        public DisplayModeRecord CurrentMode { get; set; }
        public int Orientation { get; set; }
        public List<DisplayModeRecord> SupportedModes { get; set; }

        public DisplaySnapshotRecord()
        {
            CapturedUtc = DateTime.UtcNow.ToString("o");
            DeviceName = "";
            MonitorString = "Unknown Display";
            SupportedModes = new List<DisplayModeRecord>();
        }
    }

    public static class DisplayHelper
    {
        private const int ENUM_CURRENT_SETTINGS = -1;
        private const uint DISPLAY_DEVICE_ATTACHED_TO_DESKTOP = 0x00000001;
        private const uint DISPLAY_DEVICE_PRIMARY_DEVICE = 0x00000004;

        public static DisplaySnapshotRecord CaptureSnapshot()
        {
            var snap = new DisplaySnapshotRecord();
            string targetDevice = "";
            string targetMonitor = "Unknown Display";

            var dd = new DISPLAY_DEVICEW();
            dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICEW));

            for (uint devNum = 0; EnumDisplayDevicesW(null, devNum, ref dd, 0); devNum++)
            {
                bool attached = (dd.StateFlags & DISPLAY_DEVICE_ATTACHED_TO_DESKTOP) != 0;
                bool primary = (dd.StateFlags & DISPLAY_DEVICE_PRIMARY_DEVICE) != 0;

                if (attached && (primary || string.IsNullOrEmpty(targetDevice)))
                {
                    targetDevice = dd.DeviceName;
                    targetMonitor = dd.DeviceString;

                    var mon = new DISPLAY_DEVICEW();
                    mon.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICEW));
                    if (EnumDisplayDevicesW(dd.DeviceName, 0, ref mon, 0) && !string.IsNullOrWhiteSpace(mon.DeviceString))
                    {
                        targetMonitor = mon.DeviceString;
                    }

                    if (primary) break;
                }
            }

            snap.DeviceName = targetDevice;
            snap.MonitorString = targetMonitor;

            if (!string.IsNullOrEmpty(targetDevice))
            {
                var curDm = new DEVMODEW();
                curDm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODEW));
                if (EnumDisplaySettingsExW(targetDevice, ENUM_CURRENT_SETTINGS, ref curDm, 0))
                {
                    snap.Orientation = curDm.dmDisplayOrientation;
                    var cm = new DisplayModeRecord();
                    cm.Width = curDm.dmPelsWidth;
                    cm.Height = curDm.dmPelsHeight;
                    cm.RefreshRateHz = curDm.dmDisplayFrequency;
                    cm.BitsPerPel = curDm.dmBitsPerPel;
                    snap.CurrentMode = cm;
                }

                var seen = new HashSet<string>();
                var modeDm = new DEVMODEW();
                modeDm.dmSize = (ushort)Marshal.SizeOf(typeof(DEVMODEW));

                for (int modeNum = 0; EnumDisplaySettingsExW(targetDevice, modeNum, ref modeDm, 0); modeNum++)
                {
                    if (modeDm.dmBitsPerPel < 32) continue;
                    string key = modeDm.dmPelsWidth + "x" + modeDm.dmPelsHeight + "@" + modeDm.dmDisplayFrequency + "_" + modeDm.dmBitsPerPel;
                    if (seen.Add(key))
                    {
                        var rec = new DisplayModeRecord();
                        rec.Width = modeDm.dmPelsWidth;
                        rec.Height = modeDm.dmPelsHeight;
                        rec.RefreshRateHz = modeDm.dmDisplayFrequency;
                        rec.BitsPerPel = modeDm.dmBitsPerPel;
                        snap.SupportedModes.Add(rec);
                    }
                }
            }

            return snap;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplayDevicesW(string lpDevice, uint iDevNum, ref DISPLAY_DEVICEW lpDisplayDevice, uint dwFlags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern bool EnumDisplaySettingsExW(string lpszDeviceName, int iModeNum, ref DEVMODEW lpDevMode, uint dwFlags);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DISPLAY_DEVICEW
        {
            public int cb;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string DeviceName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string DeviceString;
            public uint StateFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string DeviceID;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string DeviceKey;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct DEVMODEW
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string dmDeviceName;
            public ushort dmSpecVersion;
            public ushort dmDriverVersion;
            public ushort dmSize;
            public ushort dmDriverExtra;
            public uint dmFields;
            public int dmPositionX;
            public int dmPositionY;
            public int dmDisplayOrientation;
            public uint dmDisplayFixedOutput;
            public short dmColor;
            public short dmDuplex;
            public short dmYResolution;
            public short dmTTOption;
            public short dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string dmFormName;
            public ushort dmLogPixels;
            public int dmBitsPerPel;
            public int dmPelsWidth;
            public int dmPelsHeight;
            public uint dmDisplayFlags;
            public int dmDisplayFrequency;
            public uint dmICMMethod;
            public uint dmICMIntent;
            public uint dmMediaType;
            public uint dmDitherType;
            public uint dmReserved1;
            public uint dmReserved2;
            public uint dmPanningWidth;
            public uint dmPanningHeight;
        }
    }

    public class SignatureResultRecord
    {
        public bool IsValid { get; set; }
        public string StatusMessage { get; set; }
        public string SignerSubject { get; set; }
        public string SignerIssuer { get; set; }

        public SignatureResultRecord(bool valid, string msg, string subject, string issuer)
        {
            IsValid = valid;
            StatusMessage = msg;
            SignerSubject = subject;
            SignerIssuer = issuer;
        }
    }

    public static class SignatureHelper
    {
        private static readonly Guid WINTRUST_ACTION_GENERIC_VERIFY_V2 = new Guid("00AAC56B-CD44-11d0-8CC2-00C04FC295EE");
        private static readonly Guid DRIVER_ACTION_VERIFY = new Guid("F750E6C3-38EE-11d1-85E5-00C04FC295EE");

        private const uint WTD_UI_NONE = 2;
        private const uint WTD_REVOKE_NONE = 0;
        private const uint WTD_CHOICE_FILE = 1;
        private const uint WTD_CHOICE_CATALOG = 2;
        private const uint WTD_STATEACTION_VERIFY = 1;
        private const uint WTD_STATEACTION_CLOSE = 2;
        private const uint WTD_REVOCATION_CHECK_END_CERT = 0x00000020;

        public static SignatureResultRecord VerifyAuthenticodeFile(string filePath)
        {
            if (string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath))
            {
                return new SignatureResultRecord(false, "File does not exist.", "None", "None");
            }

            var fileInfo = new WINTRUST_FILE_INFO();
            fileInfo.cbStruct = (uint)Marshal.SizeOf(typeof(WINTRUST_FILE_INFO));
            fileInfo.pcwszFilePath = filePath;
            fileInfo.hFile = IntPtr.Zero;
            fileInfo.pgKnownSubject = IntPtr.Zero;

            IntPtr fileInfoPtr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(WINTRUST_FILE_INFO)));
            try
            {
                Marshal.StructureToPtr(fileInfo, fileInfoPtr, false);

                var data = new WINTRUST_DATA();
                data.cbStruct = (uint)Marshal.SizeOf(typeof(WINTRUST_DATA));
                data.dwUIChoice = WTD_UI_NONE;
                data.fdwRevocationChecks = WTD_REVOKE_NONE;
                data.dwUnionChoice = WTD_CHOICE_FILE;
                data.pInfoStruct = fileInfoPtr;
                data.dwStateAction = WTD_STATEACTION_VERIFY;
                data.dwProvFlags = WTD_REVOCATION_CHECK_END_CERT;

                Guid action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
                uint result = WinVerifyTrust(IntPtr.Zero, ref action, ref data);

                data.dwStateAction = WTD_STATEACTION_CLOSE;
                WinVerifyTrust(IntPtr.Zero, ref action, ref data);

                string subject;
                string issuer;
                ReadCertificateInfo(filePath, out subject, out issuer);

                if (result == 0)
                {
                    return new SignatureResultRecord(true, "Valid trusted signature (WinVerifyTrust OK).", subject, issuer);
                }
                return new SignatureResultRecord(false, string.Format("Signature verification failed (0x{0:X8}).", result), subject, issuer);
            }
            finally
            {
                Marshal.FreeHGlobal(fileInfoPtr);
            }
        }

        public static SignatureResultRecord VerifyInfWithCatalog(string infPath, string catalogPath)
        {
            if (string.IsNullOrWhiteSpace(infPath) || !File.Exists(infPath))
            {
                return new SignatureResultRecord(false, "INF file not found.", "None", "None");
            }
            if (string.IsNullOrWhiteSpace(catalogPath) || !File.Exists(catalogPath))
            {
                return new SignatureResultRecord(false, "Catalog (.cat) file referenced by INF is missing.", "None", "None");
            }

            var catCheck = VerifyAuthenticodeFile(catalogPath);
            if (!catCheck.IsValid)
            {
                return new SignatureResultRecord(false, "Catalog file signature invalid: " + catCheck.StatusMessage, catCheck.SignerSubject, catCheck.SignerIssuer);
            }

            uint sha256Res;
            if (TryVerifyCatalogMember(infPath, catalogPath, "SHA256", out sha256Res) && sha256Res == 0)
            {
                return new SignatureResultRecord(true, "Valid Authenticode catalog signature verified for INF (SHA-256).", catCheck.SignerSubject, catCheck.SignerIssuer);
            }

            uint sha1Res;
            if (TryVerifyCatalogMember(infPath, catalogPath, "SHA1", out sha1Res) && sha1Res == 0)
            {
                return new SignatureResultRecord(true, "Valid Authenticode catalog signature verified for INF (SHA-1).", catCheck.SignerSubject, catCheck.SignerIssuer);
            }

            return new SignatureResultRecord(
                false,
                string.Format("INF file hash does not match signed catalog '{0}' (0x{1:X8}). The INF may be modified or mismatched.", Path.GetFileName(catalogPath), sha256Res),
                catCheck.SignerSubject,
                catCheck.SignerIssuer);
        }

        private static bool TryVerifyCatalogMember(string memberPath, string catalogPath, string hashAlgorithm, out uint verifyResult)
        {
            verifyResult = 0x800B0100;
            IntPtr hCatAdmin = IntPtr.Zero;
            Guid driverAction = DRIVER_ACTION_VERIFY;

            if (!CryptCATAdminAcquireContext2(out hCatAdmin, ref driverAction, hashAlgorithm, IntPtr.Zero, 0))
            {
                return false;
            }

            try
            {
                using (FileStream fs = File.OpenRead(memberPath))
                {
                    SafeFileHandle safeHandle = fs.SafeFileHandle;
                    uint hashSize = 0;
                    CryptCATAdminCalcHashFromFileHandle2(hCatAdmin, safeHandle.DangerousGetHandle(), ref hashSize, null, 0);
                    if (hashSize == 0) return false;

                    byte[] hashBytes = new byte[hashSize];
                    if (!CryptCATAdminCalcHashFromFileHandle2(hCatAdmin, safeHandle.DangerousGetHandle(), ref hashSize, hashBytes, 0))
                    {
                        return false;
                    }

                    string memberTag = BitConverter.ToString(hashBytes).Replace("-", "");
                    IntPtr hashPtr = Marshal.AllocHGlobal((int)hashSize);
                    IntPtr catInfoPtr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(WINTRUST_CATALOG_INFO)));

                    try
                    {
                        Marshal.Copy(hashBytes, 0, hashPtr, (int)hashSize);

                        var catInfo = new WINTRUST_CATALOG_INFO();
                        catInfo.cbStruct = (uint)Marshal.SizeOf(typeof(WINTRUST_CATALOG_INFO));
                        catInfo.dwCatalogVersion = 0;
                        catInfo.pcwszCatalogFilePath = catalogPath;
                        catInfo.pcwszMemberTag = memberTag;
                        catInfo.pcwszMemberFilePath = memberPath;
                        catInfo.hMemberFile = safeHandle.DangerousGetHandle();
                        catInfo.pbCalculatedFileHash = hashPtr;
                        catInfo.cbCalculatedFileHash = hashSize;
                        catInfo.pcCatalogContext = IntPtr.Zero;
                        catInfo.hCatAdmin = hCatAdmin;

                        Marshal.StructureToPtr(catInfo, catInfoPtr, false);

                        var data = new WINTRUST_DATA();
                        data.cbStruct = (uint)Marshal.SizeOf(typeof(WINTRUST_DATA));
                        data.dwUIChoice = WTD_UI_NONE;
                        data.fdwRevocationChecks = WTD_REVOKE_NONE;
                        data.dwUnionChoice = WTD_CHOICE_CATALOG;
                        data.pInfoStruct = catInfoPtr;
                        data.dwStateAction = WTD_STATEACTION_VERIFY;
                        data.dwProvFlags = WTD_REVOCATION_CHECK_END_CERT;

                        Guid action = DRIVER_ACTION_VERIFY;
                        verifyResult = WinVerifyTrust(IntPtr.Zero, ref action, ref data);

                        data.dwStateAction = WTD_STATEACTION_CLOSE;
                        WinVerifyTrust(IntPtr.Zero, ref action, ref data);

                        return true;
                    }
                    finally
                    {
                        Marshal.FreeHGlobal(hashPtr);
                        Marshal.FreeHGlobal(catInfoPtr);
                    }
                }
            }
            finally
            {
                if (hCatAdmin != IntPtr.Zero)
                {
                    CryptCATAdminReleaseContext(hCatAdmin, 0);
                }
            }
        }

        private static void ReadCertificateInfo(string signedFilePath, out string subject, out string issuer)
        {
            try
            {
                X509Certificate baseCert = X509Certificate.CreateFromSignedFile(signedFilePath);
                X509Certificate2 cert2 = new X509Certificate2(baseCert);
                subject = cert2.Subject;
                issuer = cert2.Issuer;
                cert2.Dispose();
                baseCert.Dispose();
            }
            catch
            {
                subject = "Unavailable";
                issuer = "Unavailable";
            }
        }

        [DllImport("wintrust.dll", ExactSpelling = true, SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern uint WinVerifyTrust(IntPtr hwnd, ref Guid pgActionID, ref WINTRUST_DATA pWVTData);

        [DllImport("wintrust.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool CryptCATAdminAcquireContext2(out IntPtr phCatAdmin, ref Guid pgSubsystem, string pwszHashAlgorithm, IntPtr pStrongHashPolicy, uint dwFlags);

        [DllImport("wintrust.dll", SetLastError = true)]
        private static extern bool CryptCATAdminCalcHashFromFileHandle2(IntPtr hCatAdmin, IntPtr hFile, ref uint pcbHash, byte[] pbHash, uint dwFlags);

        [DllImport("wintrust.dll", SetLastError = true)]
        private static extern bool CryptCATAdminReleaseContext(IntPtr hCatAdmin, uint dwFlags);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WINTRUST_FILE_INFO
        {
            public uint cbStruct;
            public string pcwszFilePath;
            public IntPtr hFile;
            public IntPtr pgKnownSubject;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WINTRUST_CATALOG_INFO
        {
            public uint cbStruct;
            public uint dwCatalogVersion;
            public string pcwszCatalogFilePath;
            public string pcwszMemberTag;
            public string pcwszMemberFilePath;
            public IntPtr hMemberFile;
            public IntPtr pbCalculatedFileHash;
            public uint cbCalculatedFileHash;
            public IntPtr pcCatalogContext;
            public IntPtr hCatAdmin;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WINTRUST_DATA
        {
            public uint cbStruct;
            public IntPtr pPolicyCallbackData;
            public IntPtr pSIPClientData;
            public uint dwUIChoice;
            public uint fdwRevocationChecks;
            public uint dwUnionChoice;
            public IntPtr pInfoStruct;
            public uint dwStateAction;
            public IntPtr hWVTStateData;
            public IntPtr pwszURLReference;
            public uint dwProvFlags;
            public uint dwUIContext;
            public IntPtr pSignatureSettings;
        }
    }

    public class ProcessRunnerHandle : IDisposable
    {
        private readonly System.Diagnostics.Process _proc;
        private readonly System.Text.StringBuilder _stdout = new System.Text.StringBuilder();
        private readonly System.Text.StringBuilder _stderr = new System.Text.StringBuilder();
        private readonly object _lock = new object();

        public ProcessRunnerHandle(string fileName, string arguments)
        {
            var psi = new System.Diagnostics.ProcessStartInfo();
            psi.FileName = fileName;
            psi.Arguments = arguments;
            psi.UseShellExecute = false;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.CreateNoWindow = true;

            _proc = new System.Diagnostics.Process();
            _proc.StartInfo = psi;
            _proc.OutputDataReceived += OnOutput;
            _proc.ErrorDataReceived += OnError;
            _proc.Start();
            _proc.BeginOutputReadLine();
            _proc.BeginErrorReadLine();
        }

        private void OnOutput(object sender, System.Diagnostics.DataReceivedEventArgs e)
        {
            if (e.Data != null)
            {
                lock (_lock) { _stdout.AppendLine(e.Data); }
            }
        }

        private void OnError(object sender, System.Diagnostics.DataReceivedEventArgs e)
        {
            if (e.Data != null)
            {
                lock (_lock) { _stderr.AppendLine(e.Data); }
            }
        }

        public bool HasExited { get { return _proc.HasExited; } }

        public int WaitAndGetExitCode()
        {
            _proc.WaitForExit();
            return _proc.ExitCode;
        }

        public string GetStdOut()
        {
            lock (_lock) { return _stdout.ToString().Trim(); }
        }

        public string GetStdErr()
        {
            lock (_lock) { return _stderr.ToString().Trim(); }
        }

        public void Dispose()
        {
            try { _proc.Dispose(); } catch { }
        }
    }

    public static class SfxZipHelper
    {
        public static bool TryExtractZipBackedExe(string exePath, string destinationDir)
        {
            try
            {
                using (FileStream fs = File.OpenRead(exePath))
                using (ZipArchive archive = new ZipArchive(fs, ZipArchiveMode.Read))
                {
                    if (archive.Entries.Count == 0) return false;
                    string fullDest = Path.GetFullPath(destinationDir);
                    if (!fullDest.EndsWith(Path.DirectorySeparatorChar.ToString()))
                    {
                        fullDest += Path.DirectorySeparatorChar;
                    }
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        string target = Path.GetFullPath(Path.Combine(fullDest, entry.FullName));
                        if (!target.StartsWith(fullDest, StringComparison.OrdinalIgnoreCase)) continue;
                        if (string.IsNullOrEmpty(entry.Name))
                        {
                            Directory.CreateDirectory(target);
                        }
                        else
                        {
                            string parent = Path.GetDirectoryName(target);
                            if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent);
                            entry.ExtractToFile(target, true);
                        }
                    }
                    return true;
                }
            }
            catch
            {
                return false;
            }
        }
    }

    public class HaveDiskInstallResult
    {
        public bool Success { get; set; }
        public bool RebootRequired { get; set; }
        public int Win32Error { get; set; }
        public string SelectedModel { get; set; }
        public string SelectedHardwareId { get; set; }
        public string Message { get; set; }

        public HaveDiskInstallResult()
        {
            SelectedModel = "";
            SelectedHardwareId = "";
            Message = "";
        }
    }

    public static class HaveDiskInstaller
    {
        private const uint SPDIT_CLASSDRIVER = 0x00000001;
        private const uint DI_ENUMSINGLEINF = 0x00010000;
        private const uint DI_FLAGSEX_ALLOWEXCLUDEDDRVS = 0x00000800;
        private const int ERROR_NO_MORE_ITEMS = 259;
        private const int ERROR_INSUFFICIENT_BUFFER = 122;

        public static HaveDiskInstallResult InstallSignedInfForDevice(string deviceInstanceId, string infPath)
        {
            var res = new HaveDiskInstallResult();
            if (string.IsNullOrWhiteSpace(deviceInstanceId))
            {
                res.Message = "GPU device instance ID is empty.";
                return res;
            }
            if (string.IsNullOrWhiteSpace(infPath) || !File.Exists(infPath))
            {
                res.Message = "INF file not found: " + infPath;
                return res;
            }

            IntPtr hDevInfo = SetupDiCreateDeviceInfoList(IntPtr.Zero, IntPtr.Zero);
            if (hDevInfo == IntPtr.Zero || hDevInfo == new IntPtr(-1))
            {
                res.Win32Error = Marshal.GetLastWin32Error();
                res.Message = "SetupDiCreateDeviceInfoList failed with Win32 error " + res.Win32Error;
                return res;
            }

            bool driverListBuilt = false;
            var devInfo = new SP_DEVINFO_DATA();
            devInfo.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVINFO_DATA));

            try
            {
                if (!SetupDiOpenDeviceInfoW(hDevInfo, deviceInstanceId, IntPtr.Zero, 0, ref devInfo))
                {
                    res.Win32Error = Marshal.GetLastWin32Error();
                    res.Message = "SetupDiOpenDeviceInfoW failed for '" + deviceInstanceId + "' (Win32 error " + res.Win32Error + ").";
                    return res;
                }

                var installParams = new SP_DEVINSTALL_PARAMS_W();
                installParams.cbSize = (uint)Marshal.SizeOf(typeof(SP_DEVINSTALL_PARAMS_W));
                if (!SetupDiGetDeviceInstallParamsW(hDevInfo, ref devInfo, ref installParams))
                {
                    res.Win32Error = Marshal.GetLastWin32Error();
                    res.Message = "SetupDiGetDeviceInstallParamsW failed (Win32 error " + res.Win32Error + ").";
                    return res;
                }

                installParams.Flags |= DI_ENUMSINGLEINF;
                installParams.FlagsEx |= DI_FLAGSEX_ALLOWEXCLUDEDDRVS;
                installParams.DriverPath = infPath;

                if (!SetupDiSetDeviceInstallParamsW(hDevInfo, ref devInfo, ref installParams))
                {
                    res.Win32Error = Marshal.GetLastWin32Error();
                    res.Message = "SetupDiSetDeviceInstallParamsW failed (Win32 error " + res.Win32Error + ").";
                    return res;
                }

                if (!SetupDiBuildDriverInfoList(hDevInfo, ref devInfo, SPDIT_CLASSDRIVER))
                {
                    res.Win32Error = Marshal.GetLastWin32Error();
                    res.Message = "SetupDiBuildDriverInfoList failed for INF (Win32 error " + res.Win32Error + ").";
                    return res;
                }
                driverListBuilt = true;

                bool foundBest = false;
                int bestScore = -1;
                SP_DRVINFO_DATA_W bestDrv = new SP_DRVINFO_DATA_W();
                string bestHwid = "";

                uint idx = 0;
                while (true)
                {
                    var drv = new SP_DRVINFO_DATA_W();
                    drv.cbSize = (uint)Marshal.SizeOf(typeof(SP_DRVINFO_DATA_W));
                    if (!SetupDiEnumDriverInfoW(hDevInfo, ref devInfo, SPDIT_CLASSDRIVER, idx, ref drv))
                    {
                        int enumErr = Marshal.GetLastWin32Error();
                        if (enumErr == ERROR_NO_MORE_ITEMS) break;
                        break;
                    }
                    idx++;

                    string hwid = ReadDriverDetailHardwareId(hDevInfo, ref devInfo, ref drv);
                    if (string.IsNullOrEmpty(hwid)) continue;

                    // STRICT SILICON GUARD: Only accept models targeting AMD Radeon 780M / Z1 Extreme (VEN_1002&DEV_15BF)
                    if (hwid.IndexOf("VEN_1002&DEV_15BF", StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        continue;
                    }

                    string desc = drv.Description ?? "";
                    int score = 500;
                    if (desc.Equals("AMD Radeon Graphics", StringComparison.OrdinalIgnoreCase))
                    {
                        score = 950;
                    }
                    else if (desc.Equals("AMD Radeon(TM) 780M Graphics", StringComparison.OrdinalIgnoreCase) ||
                             desc.Equals("AMD Radeon 780M Graphics", StringComparison.OrdinalIgnoreCase))
                    {
                        score = 900;
                    }
                    else if (desc.IndexOf("780M", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        score = 800;
                    }
                    else if (desc.IndexOf("Radeon", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        score = 700;
                    }

                    if (score > bestScore)
                    {
                        bestScore = score;
                        bestDrv = drv;
                        bestHwid = hwid;
                        foundBest = true;
                    }
                }

                if (!foundBest)
                {
                    res.Message = "REFUSED: No Radeon 780M / Z1 Extreme (VEN_1002&DEV_15BF) driver model was found inside this INF.";
                    return res;
                }

                res.SelectedModel = bestDrv.Description ?? "";
                res.SelectedHardwareId = bestHwid;

                if (!SetupDiSetSelectedDriverW(hDevInfo, ref devInfo, ref bestDrv))
                {
                    res.Win32Error = Marshal.GetLastWin32Error();
                    res.Message = "SetupDiSetSelectedDriverW failed for '" + res.SelectedModel + "' (Win32 error " + res.Win32Error + ").";
                    return res;
                }

                bool needReboot = false;
                if (!DiInstallDevice(IntPtr.Zero, hDevInfo, ref devInfo, ref bestDrv, 0, out needReboot))
                {
                    res.Win32Error = Marshal.GetLastWin32Error();
                    res.Message = "DiInstallDevice failed for '" + res.SelectedModel + "' (Win32 error 0x" + res.Win32Error.ToString("X8") + " / " + res.Win32Error + ").";
                    return res;
                }

                res.Success = true;
                res.RebootRequired = needReboot;
                res.Message = "Installed catalog-signed driver '" + res.SelectedModel + "' (" + res.SelectedHardwareId + ") via Windows SetupAPI DiInstallDevice.";
                return res;
            }
            finally
            {
                if (driverListBuilt)
                {
                    SetupDiDestroyDriverInfoList(hDevInfo, ref devInfo, SPDIT_CLASSDRIVER);
                }
                SetupDiDestroyDeviceInfoList(hDevInfo);
            }
        }

        private static string ReadDriverDetailHardwareId(IntPtr hDevInfo, ref SP_DEVINFO_DATA devInfo, ref SP_DRVINFO_DATA_W drvInfo)
        {
            int structSize = Marshal.SizeOf(typeof(SP_DRVINFO_DETAIL_DATA_W));
            int hwidOffset = Marshal.OffsetOf(typeof(SP_DRVINFO_DETAIL_DATA_W), "HardwareID").ToInt32();
            uint reqSize = 0;

            IntPtr probe = Marshal.AllocHGlobal(structSize);
            try
            {
                Marshal.WriteInt32(probe, structSize);
                bool ok = SetupDiGetDriverInfoDetailW(hDevInfo, ref devInfo, ref drvInfo, probe, (uint)structSize, out reqSize);
                if (ok)
                {
                    return Marshal.PtrToStringUni(new IntPtr(probe.ToInt64() + hwidOffset)) ?? "";
                }
                int err = Marshal.GetLastWin32Error();
                if (err != ERROR_INSUFFICIENT_BUFFER || reqSize <= (uint)structSize)
                {
                    return "";
                }
            }
            finally
            {
                Marshal.FreeHGlobal(probe);
            }

            IntPtr buf = Marshal.AllocHGlobal((int)reqSize);
            try
            {
                Marshal.WriteInt32(buf, structSize);
                uint dummy = 0;
                if (SetupDiGetDriverInfoDetailW(hDevInfo, ref devInfo, ref drvInfo, buf, reqSize, out dummy))
                {
                    return Marshal.PtrToStringUni(new IntPtr(buf.ToInt64() + hwidOffset)) ?? "";
                }
            }
            finally
            {
                Marshal.FreeHGlobal(buf);
            }
            return "";
        }

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern IntPtr SetupDiCreateDeviceInfoList(IntPtr ClassGuid, IntPtr hwndParent);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiDestroyDeviceInfoList(IntPtr DeviceInfoSet);

        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool SetupDiOpenDeviceInfoW(IntPtr DeviceInfoSet, string DeviceInstanceId, IntPtr hwndParent, uint OpenFlags, ref SP_DEVINFO_DATA DeviceInfoData);

        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool SetupDiGetDeviceInstallParamsW(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, ref SP_DEVINSTALL_PARAMS_W DeviceInstallParams);

        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool SetupDiSetDeviceInstallParamsW(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, ref SP_DEVINSTALL_PARAMS_W DeviceInstallParams);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiBuildDriverInfoList(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, uint DriverType);

        [DllImport("setupapi.dll", SetLastError = true)]
        private static extern bool SetupDiDestroyDriverInfoList(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, uint DriverType);

        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool SetupDiEnumDriverInfoW(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, uint DriverType, uint MemberIndex, ref SP_DRVINFO_DATA_W DriverInfoData);

        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool SetupDiGetDriverInfoDetailW(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, ref SP_DRVINFO_DATA_W DriverInfoData, IntPtr DriverInfoDetailData, uint DriverInfoDetailDataSize, out uint RequiredSize);

        [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool SetupDiSetSelectedDriverW(IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, ref SP_DRVINFO_DATA_W DriverInfoData);

        [DllImport("newdev.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool DiInstallDevice(IntPtr hwndParent, IntPtr DeviceInfoSet, ref SP_DEVINFO_DATA DeviceInfoData, ref SP_DRVINFO_DATA_W DriverInfoData, uint Flags, [MarshalAs(UnmanagedType.Bool)] out bool NeedReboot);

        [StructLayout(LayoutKind.Sequential, Pack = 8)]
        private struct FILETIME_WIN
        {
            public uint dwLowDateTime;
            public uint dwHighDateTime;
        }

        [StructLayout(LayoutKind.Sequential, Pack = 8)]
        private struct SP_DEVINFO_DATA
        {
            public uint cbSize;
            public Guid ClassGuid;
            public uint DevInst;
            public IntPtr Reserved;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 8)]
        private struct SP_DEVINSTALL_PARAMS_W
        {
            public uint cbSize;
            public uint Flags;
            public uint FlagsEx;
            public IntPtr hwndParent;
            public IntPtr InstallMsgHandler;
            public IntPtr InstallMsgHandlerContext;
            public IntPtr FileQueue;
            public IntPtr ClassInstallReserved;
            public uint Reserved;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string DriverPath;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 8)]
        private struct SP_DRVINFO_DATA_W
        {
            public uint cbSize;
            public uint DriverType;
            public IntPtr Reserved;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string Description;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string MfgName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string ProviderName;
            public FILETIME_WIN DriverDate;
            public ulong DriverVersion;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 8)]
        private struct SP_DRVINFO_DETAIL_DATA_W
        {
            public uint cbSize;
            public FILETIME_WIN InfDate;
            public uint CompatIDsOffset;
            public uint CompatIDsLength;
            public IntPtr Reserved;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string SectionName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string InfFileName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
            public string DrvDescription;
            public char HardwareID;
        }
    }
}
'@
    Add-Type -TypeDefinition $nativeCode -Language CSharp -ReferencedAssemblies @("System.IO.Compression", "System.IO.Compression.FileSystem")
}

# ------------------------------------------------------------------------------
# Global Paths, Constants & Logging
# ------------------------------------------------------------------------------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw "Run Legion Go Driver Manager as an administrator."
}
# Program Files inherits Windows' protected directory ACL. Keep V12 backups separate.
$script:AppDataRoot            = Join-Path $env:ProgramFiles "LegionGoDriverManager-V13-Data"
$script:LogsDir                = Join-Path $script:AppDataRoot "Logs"
$script:BackupsRoot            = Join-Path $script:AppDataRoot "Backups"
$script:StagingRoot            = Join-Path $script:AppDataRoot "Staging"
$script:WuBackupFile           = Join-Path $script:BackupsRoot "wu_policy_original_backup.json"
$script:DduStateFile           = Join-Path $script:AppDataRoot "ddu_resume_state.json"
$script:PostDduTaskName        = "LegionGoDriverManager_PostDduResume"
$script:WuRegPath              = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
$script:WuRegSubKey            = "SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
$script:WuValueName            = "ExcludeWUDriversInQualityUpdate"
$script:DriverSearchRegPath    = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching"
$script:DriverSearchValueName  = "SearchOrderConfig"
$script:AmdStoreProductId      = "9NZ1BJQN6BHL"
$script:AmdStoreDirectUri      = "ms-windows-store://pdp/?ProductId=9NZ1BJQN6BHL"

foreach ($directory in @($script:AppDataRoot, $script:LogsDir, $script:BackupsRoot, $script:StagingRoot)) {
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -ErrorAction Stop | Out-Null
    }
    $item = Get-Item -LiteralPath $directory -Force -ErrorAction Stop
    if (-not $item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Unsafe data directory: $directory"
    }
}

$script:SessionLogPath = Join-Path $script:LogsDir ("session_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".log")
$script:LogLines       = New-Object System.Collections.Generic.List[string]
$script:LogCallback      = $null
$script:ProgressCallback = $null
$script:UiPumpCallback   = $null
$script:InProgressReport = $false

function Write-AppProgress {
    param(
        [int]$Percent = -1,
        [string]$Message = ""
    )
    if ($script:InProgressReport) { return }
    if ($script:ProgressCallback) {
        $script:InProgressReport = $true
        try {
            & $script:ProgressCallback $Percent $Message
        } finally {
            $script:InProgressReport = $false
        }
    }
}

function Write-AppLog {
    param(
        [string]$Message,
        [ValidateSet("INFO","WARN","ERROR")]
        [string]$Level = "INFO"
    )
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    $script:LogLines.Add($line)
    try {
        Add-Content -LiteralPath $script:SessionLogPath -Value $line -Encoding UTF8
    } catch { }
    if ($script:LogCallback) {
        & $script:LogCallback $line
    }
}

function Invoke-NativeCommand {
    param(
        [string]$FilePath,
        [string]$Arguments
    )
    $runner = New-Object LegionGoNative.ProcessRunnerHandle($FilePath, $Arguments)
    try {
        while (-not $runner.HasExited) {
            if ($script:UiPumpCallback) { & $script:UiPumpCallback }
            Start-Sleep -Milliseconds 40
        }
        $exitCode = $runner.WaitAndGetExitCode()
        return [PSCustomObject]@{
            ExitCode = $exitCode
            StdOut   = $runner.GetStdOut()
            StdErr   = $runner.GetStdErr()
        }
    } finally {
        $runner.Dispose()
    }
}

# ------------------------------------------------------------------------------
# 1. Hardware Detection
# ------------------------------------------------------------------------------
function Get-LegionGoHardwareInfo {
    Write-AppLog "Scanning system hardware, APU, and AMD display adapter..."

    $cs  = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue | Select-Object -First 1
    $csp = Get-CimInstance Win32_ComputerSystemProduct -ErrorAction SilentlyContinue | Select-Object -First 1
    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1

    $manufacturer   = if ($cs -and $cs.Manufacturer) { $cs.Manufacturer.Trim() } else { "Unknown" }
    $model          = if ($cs -and $cs.Model) { $cs.Model.Trim() } else { "Unknown" }
    $systemFamily   = if ($cs -and $cs.SystemFamily) { $cs.SystemFamily.Trim() } else { "Unknown" }
    $productVersion = if ($csp -and $csp.Version) { $csp.Version.Trim() } else { "Unknown" }
    $processorName  = if ($cpu -and $cpu.Name) { $cpu.Name.Trim() } else { "Unknown" }

    $token780M = "PCI\VEN_1002&DEV_15BF"
    $gpuName = "Not Detected"
    $gpuPnpId = ""
    $hwIds = @()
    $cmErrorCode = [uint32]999
    $deviceStatus = "Not Detected"

    # Search Display class first, then fallback to ALL PnP entities matching VEN_1002&DEV_15BF (covers post-DDU / Basic Display state)
    $displayDevs = @(Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Display'" -ErrorAction SilentlyContinue)
    $allCandidates = @($displayDevs)
    $hasPhoenixInDisplay = $false
    foreach ($d in $displayDevs) {
        if ($d.DeviceID -and $d.DeviceID.IndexOf($token780M, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $hasPhoenixInDisplay = $true; break
        }
    }
    if (-not $hasPhoenixInDisplay) {
        $fallbackDevs = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue | Where-Object {
            $_.DeviceID -and ($_.DeviceID.IndexOf($token780M, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
        })
        $allCandidates += $fallbackDevs
    }

    foreach ($dev in $allCandidates) {
        $devId = if ($dev.DeviceID) { [string]$dev.DeviceID } else { "" }
        $devHwIds = @($dev.HardwareID | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })

        $isPhoenix = ($devId.IndexOf($token780M, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
        if (-not $isPhoenix) {
            foreach ($hid in $devHwIds) {
                if ($hid.IndexOf($token780M, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $isPhoenix = $true; break
                }
            }
        }
        $isAnyAmd = ($devId.IndexOf("VEN_1002", [System.StringComparison]::OrdinalIgnoreCase) -ge 0)

        if ($isPhoenix -or ([string]::IsNullOrEmpty($gpuPnpId) -and $isAnyAmd)) {
            $gpuName      = if ($dev.Name) { $dev.Name.Trim() } else { "AMD Display Adapter" }
            $gpuPnpId     = $devId
            $hwIds        = $devHwIds
            $cmErrorCode  = if ($dev.ConfigManagerErrorCode -ne $null) { [uint32]$dev.ConfigManagerErrorCode } else { [uint32]0 }
            $deviceStatus = if ($dev.Status) { $dev.Status.Trim() } else { "Unknown" }
            if ($isPhoenix) { break }
        }
    }

    $driverVersion  = "Unknown"
    $driverDate     = "Unknown"
    $driverProvider = "Unknown"
    $infName        = ""
    $driverSigner   = "Unknown"

    if (-not [string]::IsNullOrWhiteSpace($gpuPnpId)) {
        $drv = Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" -ErrorAction SilentlyContinue |
               Where-Object { $_.DeviceID -eq $gpuPnpId } | Select-Object -First 1
        if (-not $drv) {
            $drv = Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
                   Where-Object { $_.DeviceID -eq $gpuPnpId } | Select-Object -First 1
        }
        if ($drv) {
            if ($drv.DriverVersion)      { $driverVersion  = $drv.DriverVersion.Trim() }
            if ($drv.DriverProviderName) { $driverProvider = $drv.DriverProviderName.Trim() }
            if ($drv.InfName)            { $infName        = $drv.InfName.Trim() }
            if ($drv.Signer)             { $driverSigner   = $drv.Signer.Trim() }
            if ($drv.DriverDate -is [DateTime]) {
                $driverDate = $drv.DriverDate.ToString("yyyy-MM-dd")
            } elseif ($drv.DriverDate) {
                $driverDate = [string]$drv.DriverDate
            }
        }
    }

    $isLenovo = ($manufacturer -match "LENOVO")
    $combinedModel = "$model $systemFamily $productVersion"
    $isLegionGoModel = ($combinedModel -match "83E1|8APU1|Legion Go")
    $isExcludedSibling = ($combinedModel -match "Legion Go S|Legion Go 2")
    $isOriginalLegionGo = ($isLenovo -and $isLegionGoModel -and (-not $isExcludedSibling))
    $isZ1Extreme = ($processorName -match "Ryzen Z1 Extreme")

    $is780M = ($gpuPnpId.IndexOf($token780M, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
    if (-not $is780M) {
        foreach ($hid in $hwIds) {
            if ($hid.IndexOf($token780M, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $is780M = $true; break
            }
        }
    }

    $isBasicDisplay = ($infName -ieq "display.inf") -or ($driverProvider -ieq "Microsoft") -or ($gpuName -match "Microsoft Basic Display")
    $primaryHwid = if ($hwIds.Count -gt 0) { $hwIds[0] } else { $gpuPnpId }

    $hw = [PSCustomObject]@{
        SystemManufacturer     = $manufacturer
        SystemModel            = $model
        SystemFamily           = $systemFamily
        ProductVersion         = $productVersion
        ProcessorName          = $processorName
        Is64BitOs              = [Environment]::Is64BitOperatingSystem
        GpuName                = $gpuName
        GpuPnpDeviceId         = $gpuPnpId
        GpuHardwareIds         = $hwIds
        PrimaryHardwareId      = $primaryHwid
        ConfigManagerErrorCode = $cmErrorCode
        DeviceStatus           = $deviceStatus
        CurrentDriverVersion   = $driverVersion
        CurrentDriverDate      = $driverDate
        CurrentDriverProvider  = $driverProvider
        CurrentInfName         = $infName
        CurrentDriverSigner    = $driverSigner
        IsBasicDisplayAdapter  = $isBasicDisplay
        IsLenovoLegionGo       = $isOriginalLegionGo
        IsRyzenZ1Extreme       = $isZ1Extreme
        IsRadeon780M           = $is780M
    }

    Write-AppLog ("System: {0} {1} ({2}) | CPU: {3}" -f $hw.SystemManufacturer, $hw.SystemModel, $hw.ProductVersion, $hw.ProcessorName)
    Write-AppLog ("GPU: {0} | Primary HWID: {1} | Driver: {2} ({3}, {4}) | ErrorCode: {5}" -f $hw.GpuName, $hw.PrimaryHardwareId, $hw.CurrentDriverVersion, $hw.CurrentInfName, $hw.CurrentDriverProvider, $hw.ConfigManagerErrorCode)
    return $hw
}

# ------------------------------------------------------------------------------
# 2. Display Protection
# ------------------------------------------------------------------------------
function Get-DisplaySnapshot {
    $raw = [LegionGoNative.DisplayHelper]::CaptureSnapshot()
    $modes = @($raw.SupportedModes)
    $nativeModes = @($modes | Where-Object { $_.IsNativeLegionGoResolution })
    $nativeRates = @($nativeModes | ForEach-Object { [int]$_.RefreshRateHz } | Sort-Object -Unique)

    $curSummary = "Unavailable"
    if ($raw.CurrentMode -ne $null) {
        $curSummary = "{0}x{1} @ {2} Hz" -f $raw.CurrentMode.Width, $raw.CurrentMode.Height, $raw.CurrentMode.RefreshRateHz
    }
    $rateSummary = if ($nativeRates.Count -gt 0) {
        ($nativeRates | ForEach-Object { "$_ Hz" }) -join ", "
    } else { "None detected" }

    $snap = [PSCustomObject]@{
        CapturedUtc          = $raw.CapturedUtc
        DeviceName           = $raw.DeviceName
        MonitorString        = $raw.MonitorString
        CurrentMode          = $raw.CurrentMode
        CurrentModeSummary   = $curSummary
        Orientation          = $raw.Orientation
        HasNative2560x1600   = ($nativeModes.Count -gt 0)
        NativeRefreshRatesHz = $nativeRates
        NativeRefreshSummary = $rateSummary
        SupportedModeCount   = $modes.Count
    }

    Write-AppLog ("Display [{0} - {1}]: Current={2} | Native 2560x1600={3} | Native Rates={4}" -f $snap.DeviceName, $snap.MonitorString, $snap.CurrentModeSummary, $snap.HasNative2560x1600, $snap.NativeRefreshSummary)
    return $snap
}

function Test-PostInstallDisplay {
    param($Baseline, $PostInstall)

    if (-not $PostInstall.HasNative2560x1600) {
        return [PSCustomObject]@{
            NativeOk = $false
            RatesOk  = $false
            Message  = "CRITICAL DISPLAY WARNING: Native 2560x1600 resolution is no longer reported! Do NOT force custom resolutions. Reboot once if prompted, or use Rollback Driver immediately."
        }
    }

    $baseRates = if ($Baseline -and $Baseline.NativeRefreshRatesHz) { @($Baseline.NativeRefreshRatesHz) } else { @() }
    $missing = @()
    foreach ($hz in $baseRates) {
        if ($PostInstall.NativeRefreshRatesHz -notcontains $hz) {
            $missing += ("$hz Hz")
        }
    }

    if ($missing.Count -gt 0 -or @($PostInstall.NativeRefreshRatesHz).Count -eq 0) {
        return [PSCustomObject]@{
            NativeOk = $true
            RatesOk  = $false
            Message  = "DISPLAY WARNING: Native 2560x1600 is available, but missing baseline refresh rate(s): " + ($missing -join ", ")
        }
    }

    return [PSCustomObject]@{
        NativeOk = $true
        RatesOk  = $true
        Message  = "Display verified: Native 2560x1600 intact with refresh rates (" + $PostInstall.NativeRefreshSummary + "). Current: " + $PostInstall.CurrentModeSummary
    }
}

# ------------------------------------------------------------------------------
# 3. AMD Radeon Control Software (Adrenalin) Detection, Uninstall & Install
# ------------------------------------------------------------------------------
function Get-AmdControlSoftwareStatus {
    $appx = $null
    try {
        $appx = Get-AppxPackage -AllUsers -Name "AdvancedMicroDevicesInc-2.AMDRadeonSoftware*" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $appx) {
            $appx = Get-AppxPackage -Name "AdvancedMicroDevicesInc-2.AMDRadeonSoftware*" -ErrorAction SilentlyContinue | Select-Object -First 1
        }
    } catch { }

    $win32Ver = ""
    $win32Exe = Join-Path $env:ProgramFiles "AMD\CNext\CNext\RadeonSoftware.exe"
    if (Test-Path -LiteralPath $win32Exe) {
        try {
            $fvi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($win32Exe)
            $win32Ver = if ($fvi.ProductVersion) { $fvi.ProductVersion } else { "Installed" }
        } catch {
            $win32Ver = "Installed"
        }
    }

    $isInstalled = ($appx -ne $null) -or (-not [string]::IsNullOrWhiteSpace($win32Ver))
    $summary = if ($appx -ne $null -and (-not [string]::IsNullOrWhiteSpace($win32Ver))) {
        "Installed: UWP/Store v$($appx.Version) + Desktop CNext ($win32Ver)"
    } elseif ($appx -ne $null) {
        "Installed: UWP/Microsoft Store v$($appx.Version)"
    } elseif (-not [string]::IsNullOrWhiteSpace($win32Ver)) {
        "Installed: Desktop Adrenalin/CNext ($win32Ver)"
    } else {
        "Not Installed"
    }

    return [PSCustomObject]@{
        IsInstalled       = $isInstalled
        AppxPackageName   = if ($appx) { $appx.PackageFullName } else { "" }
        AppxVersion       = if ($appx) { [string]$appx.Version } else { "" }
        DesktopExePath    = if (Test-Path -LiteralPath $win32Exe) { $win32Exe } else { "" }
        DesktopVersion    = $win32Ver
        Summary           = $summary
    }
}

function Find-BundledRadeonSoftware {
    param([string]$SearchDirectory)
    if ([string]::IsNullOrWhiteSpace($SearchDirectory) -or (-not (Test-Path -LiteralPath $SearchDirectory))) {
        return [PSCustomObject]@{ Found = $false; Kind = "None"; FilePath = ""; Summary = "None in package (will fetch from Microsoft Store 9NZ1BJQN6BHL)" }
    }

    $appxFiles = @(Get-ChildItem -LiteralPath $SearchDirectory -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
        ($_.Extension -match '^\.(msix|msixbundle|appx|appxbundle)$') -and
        ($_.Name -match 'Radeon|AMD|Adrenalin|CNext')
    })
    if ($appxFiles.Count -gt 0) {
        $chosen = $appxFiles | Sort-Object Length -Descending | Select-Object -First 1
        return [PSCustomObject]@{
            Found    = $true
            Kind     = "Appx"
            FilePath = $chosen.FullName
            Summary  = "Bundled Store Package: " + $chosen.Name
        }
    }

    $preZip = Get-ChildItem -LiteralPath $SearchDirectory -Recurse -File -Filter "*radeonsoftware*.zip" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($preZip) {
        return [PSCustomObject]@{
            Found    = $true
            Kind     = "AppxZip"
            FilePath = $preZip.FullName
            Summary  = "Bundled Preinstall Kit: " + $preZip.Name
        }
    }

    $ccc2 = Get-ChildItem -LiteralPath $SearchDirectory -Recurse -File -Filter "ccc2_install.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($ccc2) {
        return [PSCustomObject]@{
            Found    = $true
            Kind     = "Ccc2Exe"
            FilePath = $ccc2.FullName
            Summary  = "Bundled Installer: ccc2_install.exe"
        }
    }

    return [PSCustomObject]@{
        Found    = $false
        Kind     = "None"
        FilePath = ""
        Summary  = "Not bundled in package (will fetch latest from Microsoft Store 9NZ1BJQN6BHL)"
    }
}

function Uninstall-OldRadeonControlSoftware {
    $packages = @(Get-AppxPackage -Name "AdvancedMicroDevicesInc-2.AMDRadeonSoftware*" -ErrorAction Stop)
    $count = 0
    foreach ($package in $packages) {
        Remove-AppxPackage -Package $package.PackageFullName -ErrorAction Stop
        $count++
    }
    return $count
}

function Find-WingetExecutable {
    $cmd = Get-Command winget -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path -LiteralPath $cmd.Source)) {
        return $cmd.Source
    }
    $localApp = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\winget.exe"
    if (Test-Path -LiteralPath $localApp) { return $localApp }

    $progFiles = Get-ChildItem -Path "$env:ProgramFiles\WindowsApps" -Filter "Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe" -Directory -ErrorAction SilentlyContinue |
                 Sort-Object Name -Descending | Select-Object -First 1
    if ($progFiles) {
        $candidate = Join-Path $progFiles.FullName "winget.exe"
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

function Install-RadeonSoftwareFromMicrosoftStore {
    try {
        Start-Process $script:AmdStoreDirectUri
        return [PSCustomObject]@{ Success = $false; OpenedStoreUi = $true; Method = "Microsoft Store"; Message = "Complete Radeon Software installation or update manually in Microsoft Store." }
    } catch {
        return [PSCustomObject]@{ Success = $false; OpenedStoreUi = $false; Method = "Microsoft Store"; Message = "Open https://apps.microsoft.com/detail/9nz1bjqn6bhl manually." }
    }
}

function Install-RadeonControlSoftware {
    param([string]$DriverPackageDir = "", [bool]$ForceMicrosoftStore = $false)
    # Do not silently uninstall applications or execute bundled installers as admin.
    return (Install-RadeonSoftwareFromMicrosoftStore)
}

# ------------------------------------------------------------------------------
# 4. Double-Layer Windows Auto-Driver Lock (WU Policy + Device Driver Searching)
# ------------------------------------------------------------------------------
function Save-WuBaselineIfMissing {
    if (Test-Path -LiteralPath $script:WuBackupFile) { return }

    $wuKeyExists = Test-Path -LiteralPath $script:WuRegPath
    $wuValExists = $false
    $wuPrevVal = $null
    if ($wuKeyExists) {
        $props = Get-ItemProperty -LiteralPath $script:WuRegPath -ErrorAction SilentlyContinue
        if ($props -and ($props.PSObject.Properties.Name -contains $script:WuValueName)) {
            $wuValExists = $true
            $wuPrevVal = [int]$props.($script:WuValueName)
        }
    }

    $dsKeyExists = Test-Path -LiteralPath $script:DriverSearchRegPath
    $dsValExists = $false
    $dsPrevVal = $null
    if ($dsKeyExists) {
        $dsProps = Get-ItemProperty -LiteralPath $script:DriverSearchRegPath -ErrorAction SilentlyContinue
        if ($dsProps -and ($dsProps.PSObject.Properties.Name -contains $script:DriverSearchValueName)) {
            $dsValExists = $true
            $dsPrevVal = [int]$dsProps.($script:DriverSearchValueName)
        }
    }

    $obj = [PSCustomObject]@{
        KeyExistedBefore            = $wuKeyExists
        ValueExistedBefore          = $wuValExists
        PreviousValue               = $wuPrevVal
        DriverSearchKeyExisted      = $dsKeyExists
        DriverSearchValExisted      = $dsValExists
        DriverSearchPreviousValue   = $dsPrevVal
        BackedUpUtc                 = [DateTime]::UtcNow.ToString("o")
    }
    $obj | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:WuBackupFile -Encoding UTF8
    Write-AppLog "Saved original Windows Update & Device Driver Search baseline to $script:WuBackupFile"
}

function Get-WuPolicyState {
    $wuEnabled = $false
    $wuRawVal = $null
    if (Test-Path -LiteralPath $script:WuRegPath) {
        $props = Get-ItemProperty -LiteralPath $script:WuRegPath -ErrorAction SilentlyContinue
        if ($props -and ($props.PSObject.Properties.Name -contains $script:WuValueName)) {
            $wuRawVal = [int]$props.($script:WuValueName)
            $wuEnabled = ($wuRawVal -eq 1)
        }
    }

    $dsBlocked = $false
    $dsRawVal = $null
    if (Test-Path -LiteralPath $script:DriverSearchRegPath) {
        $dsProps = Get-ItemProperty -LiteralPath $script:DriverSearchRegPath -ErrorAction SilentlyContinue
        if ($dsProps -and ($dsProps.PSObject.Properties.Name -contains $script:DriverSearchValueName)) {
            $dsRawVal = [int]$dsProps.($script:DriverSearchValueName)
            $dsBlocked = ($dsRawVal -eq 0)
        }
    }

    $desc = if ($wuEnabled -and $dsBlocked) {
        "FULL LOCK ACTIVE: ExcludeWUDriversInQualityUpdate=1 AND SearchOrderConfig=0. Machine-wide driver update/search settings are enabled; not a GPU-only guarantee."
    } elseif ($wuEnabled) {
        "PARTIAL LOCK: ExcludeWUDriversInQualityUpdate=1 (Device Driver Search is still default). Toggle OFF/ON or run Clean Uninstall to apply both."
    } else {
        "INACTIVE: Windows Update and Device Installation may automatically install AMD display drivers."
    }

    return [PSCustomObject]@{
        IsEnabled             = $wuEnabled
        IsDriverSearchBlocked = $dsBlocked
        IsFullLockActive      = ($wuEnabled -and $dsBlocked)
        CurrentRawValue       = $wuRawVal
        DriverSearchRawValue  = $dsRawVal
        HasOriginalBackup     = (Test-Path -LiteralPath $script:WuBackupFile)
        StatusDescription     = $desc
    }
}

function Set-WuDriverExclusion {
    param([bool]$Enable)
    Save-WuBaselineIfMissing

    if (-not (Test-Path -LiteralPath $script:WuRegPath)) {
        New-Item -Path $script:WuRegPath -Force | Out-Null
    }
    if (-not (Test-Path -LiteralPath $script:DriverSearchRegPath)) {
        New-Item -Path $script:DriverSearchRegPath -Force | Out-Null
    }

    $wuVal = if ($Enable) { 1 } else { 0 }
    $dsVal = if ($Enable) { 0 } else { 1 }

    New-ItemProperty -Path $script:WuRegPath -Name $script:WuValueName -PropertyType DWord -Value $wuVal -Force | Out-Null
    New-ItemProperty -Path $script:DriverSearchRegPath -Name $script:DriverSearchValueName -PropertyType DWord -Value $dsVal -Force | Out-Null
    Write-AppLog ("Updated Windows auto-driver lock: ExcludeWUDriversInQualityUpdate={0}, SearchOrderConfig={1}." -f $wuVal, $dsVal)
}

function Restore-WuPolicyDefaults {
    if (-not (Test-Path -LiteralPath $script:WuBackupFile)) {
        throw "No V13 policy baseline exists; refusing to guess the previous policy."
    }

    $b = Get-Content -LiteralPath $script:WuBackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $b.KeyExistedBefore) {
        if (Test-Path -LiteralPath $script:WuRegPath) {
            Remove-ItemProperty -Path $script:WuRegPath -Name $script:WuValueName -ErrorAction SilentlyContinue
            $k = Get-Item -LiteralPath $script:WuRegPath -ErrorAction SilentlyContinue
            if ($k -and $k.ValueCount -eq 0 -and $k.SubKeyCount -eq 0) {
                Remove-Item -LiteralPath $script:WuRegPath -Force -ErrorAction SilentlyContinue
            }
        }
    } elseif (-not $b.ValueExistedBefore) {
        Remove-ItemProperty -Path $script:WuRegPath -Name $script:WuValueName -ErrorAction SilentlyContinue
    } elseif ($b.PreviousValue -ne $null) {
        if (-not (Test-Path -LiteralPath $script:WuRegPath)) { New-Item -Path $script:WuRegPath -Force | Out-Null }
        New-ItemProperty -Path $script:WuRegPath -Name $script:WuValueName -PropertyType DWord -Value ([int]$b.PreviousValue) -Force | Out-Null
    }

    # Restore SearchOrderConfig accurately
    if ($b.PSObject.Properties.Name -contains "DriverSearchValExisted") {
        if ($b.DriverSearchValExisted -and ($b.DriverSearchPreviousValue -ne $null)) {
            if (-not (Test-Path -LiteralPath $script:DriverSearchRegPath)) { New-Item -Path $script:DriverSearchRegPath -Force | Out-Null }
            New-ItemProperty -Path $script:DriverSearchRegPath -Name $script:DriverSearchValueName -PropertyType DWord -Value ([int]$b.DriverSearchPreviousValue) -Force | Out-Null
        } elseif (-not $b.DriverSearchValExisted) {
            if (Test-Path -LiteralPath $script:DriverSearchRegPath) {
                Remove-ItemProperty -Path $script:DriverSearchRegPath -Name $script:DriverSearchValueName -ErrorAction SilentlyContinue
            }
        }
    } else {
        New-ItemProperty -Path $script:DriverSearchRegPath -Name $script:DriverSearchValueName -PropertyType DWord -Value 1 -Force | Out-Null
    }

    Write-AppLog "Restored Windows Update policy & Device Driver Search to original pre-application baseline."
}

# ------------------------------------------------------------------------------
# 5. DDU-Style Clean Uninstall, Auto-Reopen Scheduled Task & Reboot Workflow
# ------------------------------------------------------------------------------
function Get-DduResumeState {
    if (-not (Test-Path -LiteralPath $script:DduStateFile)) { return $null }
    try {
        $st = Get-Content -LiteralPath $script:DduStateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($st -and $st.Active) { return $st }
    } catch { }
    return $null
}

function Clear-DduResumeState {
    if (Test-Path -LiteralPath $script:DduStateFile) {
        Remove-Item -LiteralPath $script:DduStateFile -Force -ErrorAction SilentlyContinue
        Write-AppLog "Cleared Post-DDU resume state file."
    }
}

function Invoke-DduCleanUninstallAndReboot {
    param($Hardware, $Display, $ExistingBackup, [string]$UiScriptPath,
          [bool]$RebootImmediately = $true, [string]$DriverExePath)

    $Hardware = Get-LegionGoHardwareInfo
    if (-not ($Hardware.IsLenovoLegionGo -and $Hardware.IsRyzenZ1Extreme -and $Hardware.IsRadeon780M)) {
        throw "Cleanup refused: original Legion Go Z1 Extreme required."
    }
    if ($Hardware.IsBasicDisplayAdapter -or $Hardware.CurrentInfName -notmatch '^oem\d+\.inf$') {
        throw "No active OEM display package to clean. Recover the Lenovo driver first."
    }
    $otherUsers = @(Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceClass='DISPLAY'" -ErrorAction Stop |
        Where-Object { $_.InfName -ieq $Hardware.CurrentInfName -and $_.DeviceID -ine $Hardware.GpuPnpDeviceId })
    if ($otherUsers.Count -gt 0) { throw "Active driver is shared by another display device; disconnect external GPUs and stop." }

    # Inspect the actual replacement BEFORE any destructive change.
    $packageHash = (Get-FileHash -LiteralPath $DriverExePath -Algorithm SHA256 -ErrorAction Stop).Hash
    $package = Load-AsusDriverPackage -InputPath $DriverExePath -Hardware $Hardware -RequireExeOnly $true
    if ((Get-FileHash -LiteralPath $DriverExePath -Algorithm SHA256 -ErrorAction Stop).Hash -ne $packageHash) {
        throw "Driver package changed during inspection."
    }
    $backup = New-LegionGoDriverBackup -Hardware $Hardware -Display $Display
    $validation = Get-PreInstallValidation -Hardware $Hardware -Package $package -Backup $backup
    if (-not $validation.AllCriticalPassed) {
        throw ("Pre-clean safety checks failed: " + (($validation.Checks | Where-Object Severity -eq 'FAIL' | ForEach-Object Details) -join "; "))
    }
    if (-not $backup.SystemRestorePointCreated) {
        Write-AppLog "No new restore point; confirm independent recovery media is available." "WARN"
    }
    $stateObj = [PSCustomObject]@{
        Active = $true
        CreatedUtc = [DateTime]::UtcNow.ToString("o")
        BackupId = $backup.BackupId
        BackupLabel = $backup.DisplayLabel
        RemovedInfs = @()
        PreCleanHardware = $Hardware
        PreCleanDisplay = $Display
        TargetVersion = $package.DriverVersion
        PackageSha256 = $packageHash
    }
    $stateObj | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $script:DduStateFile -Encoding UTF8 -ErrorAction Stop
    # Deliberately do not create an elevated scheduled task or remove Radeon Software here.
    $pnpUtil = Join-Path $env:SystemRoot "System32\pnputil.exe"
    try {
        Set-WuDriverExclusion -Enable $true
        if (-not (Get-WuPolicyState).IsFullLockActive) { throw "Driver-update policy did not apply." }
        $inf = $Hardware.CurrentInfName
        $result = Invoke-NativeCommand -FilePath $pnpUtil -Arguments ("/delete-driver {0} /uninstall" -f $inf)
        Write-AppLog ("PnPUtil delete {0}: {1} {2}" -f $inf, $result.ExitCode, $result.StdOut)
        if ($result.ExitCode -notin @(0,3010)) { throw "Cleanup failed. Use the saved backup or official Lenovo driver; no reboot scheduled." }
        $stateObj.RemovedInfs = @($inf)
        $stateObj | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath $script:DduStateFile -Encoding UTF8 -ErrorAction Stop
    } catch {
        Write-AppLog ("Cleanup interrupted; recovery state retained: " + $_.Exception.Message) "ERROR"
        throw
    }
    if ($RebootImmediately) {
        Start-Process -FilePath (Join-Path $env:SystemRoot "System32\shutdown.exe") -ArgumentList '/r /t 15 /c "Restarting after AMD driver cleanup. Manually reopen Legion Go Driver Manager after login."'
    }
    return [PSCustomObject]@{ Success = $true; RemovedInfs = @($inf); BackupId = $backup.BackupId; Message = "Active AMD package removed. After reboot, manually reopen this tool and select the SAME ASUS installer." }
}

# ------------------------------------------------------------------------------
# 6. INF Parsing, Signature Verification & Package Extraction
# ------------------------------------------------------------------------------
function Remove-InfComment {
    param([string]$Line)
    $inQuotes = $false
    for ($i = 0; $i -lt $Line.Length; $i++) {
        $ch = $Line[$i]
        if ($ch -eq '"') { $inQuotes = -not $inQuotes }
        elseif ($ch -eq ';' -and (-not $inQuotes)) { return $Line.Substring(0, $i) }
    }
    return $Line
}

function Split-InfCsv {
    param([string]$Text)
    $items = New-Object System.Collections.Generic.List[string]
    $sb = New-Object System.Text.StringBuilder
    $inQuotes = $false
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $c = $Text[$i]
        if ($c -eq '"') { $inQuotes = -not $inQuotes }
        elseif ($c -eq ',' -and (-not $inQuotes)) {
            $items.Add($sb.ToString().Trim())
            [void]$sb.Clear()
        } else {
            [void]$sb.Append($c)
        }
    }
    $items.Add($sb.ToString().Trim())
    return @($items)
}

function Get-InfClassQuick {
    param([string]$InfPath)
    try {
        foreach ($raw in [System.IO.File]::ReadLines($InfPath)) {
            $line = (Remove-InfComment $raw).Trim()
            if ($line -match '^(?i)Class\s*=\s*"?([^"\r\n]+)"?') {
                return $Matches[1].Trim()
            }
            if ($line -match '^(?i)ClassGuid\s*=\s*"?(\{4d36e968-e325-11ce-bfc1-08002be10318\})"?') {
                return "Display"
            }
        }
    } catch { }
    return ""
}

function Resolve-InfStringToken {
    param([string]$InputVal, [hashtable]$StringMap)
    if ([string]::IsNullOrWhiteSpace($InputVal)) { return "" }
    $rx = [regex]'%([^%]+)%'
    $result = $InputVal
    foreach ($m in $rx.Matches($InputVal)) {
        $key = $m.Groups[1].Value.ToLowerInvariant()
        if ($StringMap.ContainsKey($key)) {
            $result = $result.Replace($m.Value, $StringMap[$key])
        }
    }
    return $result
}

function Get-InfSectionKeyValue {
    param([hashtable]$Sections, [string]$SecKey, [string]$KeyName)
    if (-not $Sections.ContainsKey($SecKey)) { return $null }
    foreach ($l in $Sections[$SecKey]) {
        $eq = $l.IndexOf("=")
        if ($eq -gt 0) {
            $k = $l.Substring(0, $eq).Trim()
            if ($k.Equals($KeyName, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $l.Substring($eq + 1).Trim().Trim('"')
            }
        }
    }
    return $null
}

function Inspect-DisplayInf {
    param(
        [string]$InfPath,
        [string]$SourcePath,
        [string]$ExtractedDir,
        $Hardware,
        [string[]]$IgnoredMonitorInfs
    )

    $sections = @{}
    $currentSec = ""
    $cont = New-Object System.Text.StringBuilder

    foreach ($raw in [System.IO.File]::ReadLines($InfPath)) {
        $line = (Remove-InfComment $raw).Trim()
        if ([string]::IsNullOrEmpty($line)) { continue }

        if ($line.EndsWith("\")) {
            [void]$cont.Append($line.Substring(0, $line.Length - 1).TrimEnd())
            [void]$cont.Append(" ")
            continue
        }
        if ($cont.Length -gt 0) {
            [void]$cont.Append($line)
            $line = $cont.ToString()
            [void]$cont.Clear()
        }

        if ($line.StartsWith("[") -and $line.EndsWith("]")) {
            $currentSec = $line.Substring(1, $line.Length - 2).Trim().ToLowerInvariant()
            if (-not $sections.ContainsKey($currentSec)) {
                $sections[$currentSec] = New-Object System.Collections.Generic.List[string]
            }
        } elseif (-not [string]::IsNullOrEmpty($currentSec)) {
            $sections[$currentSec].Add($line)
        }
    }

    $strMap = @{}
    foreach ($sName in @("strings", "strings.0409")) {
        if ($sections.ContainsKey($sName)) {
            foreach ($l in $sections[$sName]) {
                $eq = $l.IndexOf("=")
                if ($eq -gt 0) {
                    $k = $l.Substring(0, $eq).Trim().ToLowerInvariant()
                    $v = $l.Substring($eq + 1).Trim().Trim('"')
                    $strMap[$k] = $v
                }
            }
        }
    }

    $driverClass = Resolve-InfStringToken (Get-InfSectionKeyValue $sections "version" "Class") $strMap
    $classGuid   = Resolve-InfStringToken (Get-InfSectionKeyValue $sections "version" "ClassGuid") $strMap
    $provider    = Resolve-InfStringToken (Get-InfSectionKeyValue $sections "version" "Provider") $strMap
    $rawVer      = Resolve-InfStringToken (Get-InfSectionKeyValue $sections "version" "DriverVer") $strMap

    $driverDate = "Unknown"
    $driverVersion = "Unknown"
    if (-not [string]::IsNullOrWhiteSpace($rawVer)) {
        $vp = $rawVer.Split(",")
        if ($vp.Count -ge 1) { $driverDate = $vp[0].Trim() }
        if ($vp.Count -ge 2) { $driverVersion = $vp[1].Trim() }
    }

    $catName = Get-InfSectionKeyValue $sections "version" "CatalogFile.NTamd64"
    if (-not $catName) { $catName = Get-InfSectionKeyValue $sections "version" "CatalogFile.NT" }
    if (-not $catName) { $catName = Get-InfSectionKeyValue $sections "version" "CatalogFile" }
    $catName = Resolve-InfStringToken $catName $strMap

    $infDir = Split-Path -Parent $InfPath
    $catPath = if (-not [string]::IsNullOrWhiteSpace($catName)) { Join-Path $infDir $catName } else { "" }

    $modelSections = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    $supportsX64 = $false
    if ($sections.ContainsKey("manufacturer")) {
        foreach ($l in $sections["manufacturer"]) {
            $eq = $l.IndexOf("=")
            if ($eq -lt 0) { continue }
            $rhs = $l.Substring($eq + 1).Trim()
            $parts = @($rhs.Split(",") | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" })
            if ($parts.Count -eq 0) { continue }
            $baseSec = $parts[0]
            if ($parts.Count -eq 1) {
                [void]$modelSections.Add($baseSec.ToLowerInvariant())
            } else {
                for ($i = 1; $i -lt $parts.Count; $i++) {
                    if ($parts[$i].StartsWith("NTamd64", [System.StringComparison]::OrdinalIgnoreCase)) {
                        $supportsX64 = $true
                        [void]$modelSections.Add(($baseSec + "." + $parts[$i]).ToLowerInvariant())
                    }
                }
            }
        }
    }

    $supportedHwIds = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ms in $modelSections) {
        if (-not $sections.ContainsKey($ms)) { continue }
        foreach ($l in $sections[$ms]) {
            $eq = $l.IndexOf("=")
            if ($eq -lt 0) { continue }
            $rhs = $l.Substring($eq + 1).Trim()
            $fields = Split-InfCsv $rhs
            for ($i = 1; $i -lt $fields.Count; $i++) {
                $id = (Resolve-InfStringToken $fields[$i] $strMap).Trim()
                if (-not [string]::IsNullOrWhiteSpace($id)) {
                    [void]$supportedHwIds.Add($id)
                }
            }
        }
    }

    $matchedIds = New-Object System.Collections.Generic.List[string]
    $matchKind = "None"
    $installMethod = "PnpUtil"

    foreach ($gpuId in @($Hardware.GpuHardwareIds)) {
        if ($supportedHwIds.Contains($gpuId)) {
            $matchedIds.Add($gpuId)
            if ($gpuId.IndexOf("SUBSYS_", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $matchKind = "ExactSubsystemMatch"
            } elseif ($matchKind -eq "None" -and $gpuId.IndexOf("VEN_1002&DEV_15BF", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $matchKind = "GenericDeviceIdMatch"
            }
        }
    }

    # If no exact Lenovo SUBSYS match, check if this signed INF targets the EXACT SAME
    # AMD Ryzen Z1 Extreme / Radeon 780M APU silicon (PCI\VEN_1002&DEV_15BF, e.g. ASUS ROG Ally RC71L).
    # Windows SetupAPI DiInstallDevice binds the unmodified catalog-signed INF without breaking signatures!
    if ($matchKind -eq "None" -and $Hardware.IsRadeon780M) {
        foreach ($infHwId in $supportedHwIds) {
            if ($infHwId.IndexOf("VEN_1002&DEV_15BF", [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $matchedIds.Add($infHwId)
                $matchKind = "SameApuSiliconMatch"
                $installMethod = "SetupApiHaveDisk"
            }
        }
    }

    $hasEdidOverride = $false
    $monitorWarnings = New-Object System.Collections.Generic.List[string]

    if ($driverClass -ieq "Monitor") {
        $hasEdidOverride = $true
        $monitorWarnings.Add("INF targets Monitor class (blocked to protect Legion Go 2560x1600 display).")
    }

    # Scan active (non-comment) INF lines ONLY for true Windows Monitor EDID overrides.
    # Standard AMD DAL boilerplate keys (e.g., DALNonStandardModesBCD) exist in all official
    # AMD/Lenovo/ASUS Radeon INFs and do NOT override the Legion Go panel's native 2560x1600 EDID.
    $sawAmdDalBoilerplate = $false
    foreach ($rawLine in [System.IO.File]::ReadLines($InfPath)) {
        $cleanLine = (Remove-InfComment $rawLine).Trim()
        if ([string]::IsNullOrEmpty($cleanLine)) { continue }

        if ($cleanLine -match '(?i)(HKR\s*,\s*"?EDID_OVERRIDE"?|Device\s+Parameters\\EDID_OVERRIDE|ASUS_ROG_ALLY_EDID)') {
            $hasEdidOverride = $true
            $monitorWarnings.Add("Detected active monitor EDID_OVERRIDE registry directive in INF.")
            break
        }
        if (-not $sawAmdDalBoilerplate -and ($cleanLine -match '(?i)(DALNonStandardModesBCD|OverrideEdidFlags)')) {
            $sawAmdDalBoilerplate = $true
        }
    }
    if ($sawAmdDalBoilerplate) {
        Write-AppLog "Note: Standard AMD DAL mode table entries detected in signed Display INF (safe; Legion Go monitor EDID is untouched and verified post-install)."
    }

    $sig = [LegionGoNative.SignatureHelper]::VerifyInfWithCatalog($InfPath, $catPath)
    $bundledSw = Find-BundledRadeonSoftware -SearchDirectory $ExtractedDir

    $isDisplayClass = ($driverClass -ieq "Display") -or ($classGuid -ieq "{4d36e968-e325-11ce-bfc1-08002be10318}")
    $isHwCompatible = ($matchKind -ne "None" -and $matchedIds.Count -gt 0)

    $compatSummary = if (-not $isDisplayClass) { "Incompatible: Not a Windows Display driver INF." }
                     elseif (-not $supportsX64) { "Incompatible: Does not target Windows x64 (NTamd64)." }
                     elseif (-not $sig.IsValid) { "Blocked: Invalid digital signature (" + $sig.StatusMessage + ")." }
                     elseif ($hasEdidOverride)  { "Blocked: Contains restricted monitor/EDID override directives." }
                     elseif (-not $isHwCompatible) { "Incompatible: INF does not support Radeon 780M / Z1 Extreme (VEN_1002&DEV_15BF)." }
                     elseif ($matchKind -eq "ExactSubsystemMatch") { "Compatible (Exact OEM Hardware ID Match: " + $matchedIds[0] + ")" }
                     elseif ($matchKind -eq "GenericDeviceIdMatch") { "Compatible (Signed Generic Device ID Match: " + $matchedIds[0] + ")" }
                     else { "Compatible (Same Z1 Extreme / 780M APU Silicon: " + $matchedIds[0] + " - Auto WHQL SetupAPI Bind)" }

    Write-AppLog ("Inspected INF '{0}': Class={1}, Ver={2} ({3}), x64={4}, Signed={5}, HWIDs={6}, Match={7}, BundledSW={8}" -f (Split-Path -Leaf $InfPath), $driverClass, $driverVersion, $driverDate, $supportsX64, $sig.IsValid, $supportedHwIds.Count, $matchKind, $bundledSw.Kind)

    return [PSCustomObject]@{
        SourcePath                   = $SourcePath
        ExtractedDirectory           = $ExtractedDir
        InfPath                      = $InfPath
        InfFileName                  = (Split-Path -Leaf $InfPath)
        CatalogPath                  = $catPath
        DriverClass                  = $driverClass
        ClassGuid                    = $classGuid
        DriverVersion                = $driverVersion
        DriverDate                   = $driverDate
        Provider                     = $provider
        SupportsX64                  = $supportsX64
        IsDisplayClass               = $isDisplayClass
        MatchedHardwareIds           = @($matchedIds)
        MatchKind                    = $matchKind
        InstallMethod                = $installMethod
        IsHardwareIdCompatible       = $isHwCompatible
        IsSignatureValid             = $sig.IsValid
        SignatureStatus              = $sig.StatusMessage
        SignerSubject                = $sig.SignerSubject
        SignerIssuer                 = $sig.SignerIssuer
        HasEdidOrMonitorOverride     = $hasEdidOverride
        MonitorSafetyWarnings        = @($monitorWarnings)
        DiscoveredMonitorInfsIgnored = $IgnoredMonitorInfs
        BundledRadeonSoftware        = $bundledSw
        CompatibilitySummary         = $compatSummary
    }
}

function Load-AsusDriverPackage {
    param(
        [string]$InputPath,
        $Hardware,
        [bool]$RequireExeOnly = $false
    )
    $workDir = ""

    if ($RequireExeOnly) {
        if (-not (Test-Path -LiteralPath $InputPath -PathType Leaf)) {
            throw "Post-Clean Mode requires selecting the official ASUS ROG Ally graphics driver .exe file."
        }
        if ([System.IO.Path]::GetExtension($InputPath).ToLowerInvariant() -ne ".exe") {
            throw "Post-Clean Mode only accepts the official ASUS ROG Ally graphics driver .exe installer."
        }
    }

    if (Test-Path -LiteralPath $InputPath -PathType Container) {
        $workDir = $InputPath
        Write-AppLog "Inspecting extracted driver folder: $InputPath"
    } elseif (Test-Path -LiteralPath $InputPath -PathType Leaf) {
        $ext = [System.IO.Path]::GetExtension($InputPath).ToLowerInvariant()
        $stageDir = Join-Path $script:StagingRoot ("Pkg_" + [guid]::NewGuid().ToString("N"))

        if ($ext -eq ".zip") {
            New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
            Write-AppProgress -Percent 35 -Message "Extracting ZIP driver package..."
            Write-AppLog "Extracting ZIP package to $stageDir..."
            [System.IO.Compression.ZipFile]::ExtractToDirectory($InputPath, $stageDir)
            $workDir = $stageDir
        } elseif ($ext -eq ".exe") {
            Write-AppProgress -Percent 30 -Message "Verifying ASUS installer EXE digital signature..."
            $exeSig = [LegionGoNative.SignatureHelper]::VerifyAuthenticodeFile($InputPath)
            Write-AppLog ("Installer EXE signature: Valid={0}, Signer={1}" -f $exeSig.IsValid, $exeSig.SignerSubject)
            if (-not $exeSig.IsValid -or $exeSig.SignerSubject -notmatch '(?i)(ASUSTeK COMPUTER|Advanced Micro Devices)') {
                throw ("Refused to unpack unsigned or untrusted executable: " + $exeSig.StatusMessage)
            }
            New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
            Write-AppProgress -Percent 45 -Message "Unpacking ASUS driver .exe safely (without running installer)..."
            $extracted = $false

            # 1. Try built-in C# ZIP-backed SFX extractor
            if ([LegionGoNative.SfxZipHelper]::TryExtractZipBackedExe($InputPath, $stageDir)) {
                if (@(Get-ChildItem -LiteralPath $stageDir -Filter "*.inf" -Recurse -ErrorAction SilentlyContinue).Count -gt 0) {
                    Write-AppLog "Extracted ASUS SFX .exe using native ZIP archive reader."
                    $extracted = $true
                }
            }

            # 2. Try native Windows tar.exe
            if (-not $extracted) {
                $tarExe = Join-Path $env:SystemRoot "System32\tar.exe"
                if (Test-Path -LiteralPath $tarExe) {
                    $r = Invoke-NativeCommand -FilePath $tarExe -Arguments ("-xf `"{0}`" -C `"{1}`"" -f $InputPath, $stageDir)
                    if ($r.ExitCode -eq 0 -and @(Get-ChildItem -LiteralPath $stageDir -Filter "*.inf" -Recurse -ErrorAction SilentlyContinue).Count -gt 0) {
                        Write-AppLog "Extracted package using native Windows tar.exe."
                        $extracted = $true
                    }
                }
            }

            # 3. Try installed 7-Zip (handles 7z/NSIS/CAB/InstallShield SFX safely)
            if (-not $extracted) {
                foreach ($z7 in @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe")) {
                    if (Test-Path -LiteralPath $z7) {
                        $r = Invoke-NativeCommand -FilePath $z7 -Arguments ("x `"{0}`" -o`"{1}`" -y" -f $InputPath, $stageDir)
                        if ($r.ExitCode -eq 0 -and @(Get-ChildItem -LiteralPath $stageDir -Filter "*.inf" -Recurse -ErrorAction SilentlyContinue).Count -gt 0) {
                            Write-AppLog "Extracted package using 7-Zip ($z7)."
                            $extracted = $true
                            break
                        }
                    }
                }
            }

            if (-not $extracted) {
                throw "Unable to unpack this ASUS installer. Install 7-Zip from its official website yourself, then retry. No cleanup should be performed until preflight passes."
            }
            $workDir = $stageDir
        } elseif ($ext -eq ".inf") {
            $workDir = Split-Path -Parent $InputPath
        } else {
            throw "Unsupported file format '$ext'. Choose an official .exe, .zip, .inf, or extracted folder."
        }
    } else {
        throw "Selected path does not exist: $InputPath"
    }

    Write-AppProgress -Percent 65 -Message "Discovering Display INF files..."
    $allInfs = @(Get-ChildItem -LiteralPath $workDir -Filter "*.inf" -Recurse -File -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName)
    if ($allInfs.Count -eq 0) {
        throw "No .inf driver files were found inside the selected package."
    }

    $ignoredMonitors = @()
    $displayInfs = @()
    foreach ($inf in $allInfs) {
        $cls = Get-InfClassQuick $inf
        if ($cls -ieq "Monitor") {
            $ignoredMonitors += $inf
            Write-AppLog ("Display Protection: Skipping monitor INF '{0}' (Legion Go monitor INF preserved)." -f (Split-Path -Leaf $inf)) "WARN"
        } elseif ($cls -ieq "Display") {
            $displayInfs += $inf
        }
    }

    if ($displayInfs.Count -eq 0) {
        throw "No Windows Display class (.inf) files were found in this package."
    }

    Write-AppProgress -Percent 80 -Message ("Inspecting {0} display INF candidate(s) and verifying signatures..." -f $displayInfs.Count)
    $candidates = @()
    foreach ($dInf in $displayInfs) {
        $candidates += Inspect-DisplayInf -InfPath $dInf -SourcePath $InputPath -ExtractedDir $workDir -Hardware $Hardware -IgnoredMonitorInfs $ignoredMonitors
    }

    $sortKeys = @(
        { $_.IsHardwareIdCompatible -and $_.IsSignatureValid -and (-not $_.HasEdidOrMonitorOverride) -and $_.SupportsX64 },
        { if ($_.MatchKind -eq "ExactSubsystemMatch") { 3 } elseif ($_.MatchKind -eq "GenericDeviceIdMatch") { 2 } elseif ($_.MatchKind -eq "SameApuSiliconMatch") { 1 } else { 0 } },
        { $_.IsSignatureValid },
        { $_.InfPath -match "WT6A_INF" }
    )
    $best = $candidates | Sort-Object -Property $sortKeys -Descending | Select-Object -First 1

    return $best
}

# ------------------------------------------------------------------------------
# 7. Backup & Rollback
# ------------------------------------------------------------------------------
function New-LegionGoDriverBackup {
    param(
        $Hardware,
        $Display
    )
    if ([string]::IsNullOrWhiteSpace($Hardware.CurrentInfName)) {
        throw "Cannot back up current display driver: active OEM INF name could not be detected."
    }
    if ($Hardware.IsBasicDisplayAdapter) {
        throw "Cannot create a driver backup right now because Windows is running Microsoft Basic Display Adapter (no active AMD OEM driver). Use your existing pre-clean backup instead."
    }

    $backupId = "Backup_" + [guid]::NewGuid().ToString("N")
    $backupDir = Join-Path $script:BackupsRoot $backupId
    $exportDir = Join-Path $backupDir "DriverExport"
    New-Item -ItemType Directory -Path $exportDir -Force | Out-Null

    Write-AppLog "Starting full driver & configuration backup in '$backupDir'..."
    Write-AppProgress -Percent 20 -Message ("Exporting current driver (" + $Hardware.CurrentInfName + ") via PnPUtil...")

    $pnpUtil = Join-Path $env:SystemRoot "System32\pnputil.exe"
    $expRes = Invoke-NativeCommand -FilePath $pnpUtil -Arguments ("/export-driver {0} `"{1}`"" -f $Hardware.CurrentInfName, $exportDir)
    Write-AppLog ("PnPUtil export output: " + $expRes.StdOut)
    if ($expRes.ExitCode -ne 0) {
        throw ("PnPUtil failed to export existing driver '" + $Hardware.CurrentInfName + "' (ExitCode " + $expRes.ExitCode + "): " + $expRes.StdOut + " " + $expRes.StdErr)
    }

    $exportedInfs = @(Get-ChildItem -LiteralPath $exportDir -Filter "*.inf" -Recurse -File -ErrorAction SilentlyContinue)
    $exportedInf = ($exportedInfs | Where-Object { (Get-InfClassQuick $_.FullName) -ieq "Display" } | Select-Object -First 1)
    if (-not $exportedInf) { $exportedInf = $exportedInfs | Select-Object -First 1 }
    if (-not $exportedInf) {
        throw "Driver export completed, but no .inf file was found in the backup folder."
    }

    Write-AppProgress -Percent 55 -Message "Backing up display class & Windows Update policy registry keys..."
    $regExe = Join-Path $env:SystemRoot "System32\reg.exe"
    $dispRegFile = Join-Path $backupDir "display_class_registry.reg"
    $dispRegArgs = 'export "HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" "' + $dispRegFile + '" /y'
    [void](Invoke-NativeCommand -FilePath $regExe -Arguments $dispRegArgs)

    $wuRegFile = Join-Path $backupDir "windows_update_policy.reg"
    $wuRegRes = Invoke-NativeCommand -FilePath $regExe -Arguments ("export `"HKLM\{0}`" `"{1}`" /y" -f $script:WuRegSubKey, $wuRegFile)
    if ($wuRegRes.ExitCode -ne 0) { $wuRegFile = "" }

    Write-AppProgress -Percent 80 -Message "Creating Windows System Restore Point (if System Protection is enabled)..."
    $rpCreated = $false
    $rpMsg = ""
    try {
        $sr = [wmiclass]"\\.\root\default:SystemRestore"
        $rpRes = $sr.CreateRestorePoint(("Legion Go Driver Manager Backup (" + (Get-Date -Format "yyyy-MM-dd HH:mm") + ")"), 10, 100)
        if ($rpRes -and $rpRes.ReturnValue -eq 0) {
            $rpCreated = $true
            $rpMsg = "Windows System Restore Point created successfully."
            Write-AppLog $rpMsg
        } else {
            $code = if ($rpRes) { $rpRes.ReturnValue } else { "Unknown" }
            $rpMsg = "System Restore Point skipped (WMI code $code; System Protection may be disabled or throttled)."
            Write-AppLog $rpMsg "WARN"
        }
    } catch {
        $rpMsg = "System Restore Point unavailable: " + $_.Exception.Message
        Write-AppLog $rpMsg "WARN"
    }

    $manifest = [PSCustomObject]@{
        BackupId                        = $backupId
        CreatedUtc                      = [DateTime]::UtcNow.ToString("o")
        CreatedLocal                    = (Get-Date -Format "yyyy-MM-dd HH:mm")
        BackupDirectory                 = $backupDir
        DriverExportDirectory           = $exportDir
        ExportedInfPath                 = $exportedInf.FullName
        OriginalOemInfName              = $Hardware.CurrentInfName
        OriginalDriverVersion           = $Hardware.CurrentDriverVersion
        OriginalDriverProvider          = $Hardware.CurrentDriverProvider
        GpuPnpDeviceId                  = $Hardware.GpuPnpDeviceId
        GpuHardwareIds                  = @($Hardware.GpuHardwareIds)
        DisplayClassRegistryBackupPath  = if (Test-Path -LiteralPath $dispRegFile) { $dispRegFile } else { "" }
        WindowsUpdateRegistryBackupPath = $wuRegFile
        SystemRestorePointCreated       = $rpCreated
        SystemRestorePointMessage       = $rpMsg
        OriginalDisplay                 = $Display
        DisplayLabel                    = ("{0} | v{1} ({2})" -f (Get-Date -Format "yyyy-MM-dd HH:mm"), $Hardware.CurrentDriverVersion, $Hardware.CurrentInfName)
    }

    $manifestPath = Join-Path $backupDir "backup_manifest.json"
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    Write-AppLog ("Backup completed successfully: {0} (v{1}, INF: {2})." -f $backupId, $Hardware.CurrentDriverVersion, $exportedInf.Name)
    return $manifest
}

function Test-VerifiedBackup {
    param($Backup)
    if (-not $Backup -or -not $Backup.ExportedInfPath -or -not (Test-Path -LiteralPath $Backup.ExportedInfPath -PathType Leaf)) { return $false }
    $root = [IO.Path]::GetFullPath($script:BackupsRoot).TrimEnd('\') + '\'
    $inf = [IO.Path]::GetFullPath($Backup.ExportedInfPath)
    if (-not $inf.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    foreach ($catalog in @(Get-ChildItem -LiteralPath (Split-Path -Parent $inf) -Filter "*.cat" -File)) {
        if ([LegionGoNative.SignatureHelper]::VerifyInfWithCatalog($inf, $catalog.FullName).IsValid) { return $true }
    }
    return $false
}

function Get-AvailableBackups {
    $list = @()
    if (-not (Test-Path -LiteralPath $script:BackupsRoot)) { return @() }
    $manifests = @(Get-ChildItem -LiteralPath $script:BackupsRoot -Filter "backup_manifest.json" -Recurse -File -ErrorAction SilentlyContinue)
    foreach ($mFile in $manifests) {
        try {
            $m = Get-Content -LiteralPath $mFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($m -and $m.ExportedInfPath -and (Test-Path -LiteralPath $m.ExportedInfPath)) {
                $list += $m
            }
        } catch { }
    }
    return @($list | Sort-Object CreatedUtc -Descending)
}

function Invoke-RollbackToBackup {
    param(
        $Backup
    )
    if (-not $Backup -or (-not (Test-Path -LiteralPath $Backup.ExportedInfPath))) {
        return [PSCustomObject]@{ Success = $false; RebootRequired = $false; Message = "Backed-up driver INF not found." }
    }

    $hardware = Get-LegionGoHardwareInfo
    if (-not ($hardware.IsLenovoLegionGo -and $hardware.IsRyzenZ1Extreme -and $hardware.IsRadeon780M) -or
        $hardware.GpuPnpDeviceId -ine $Backup.GpuPnpDeviceId) {
        return [PSCustomObject]@{ Success = $false; RebootRequired = $false; Message = "Backup does not match the detected target GPU." }
    }
    if (-not (Test-VerifiedBackup $Backup)) {
        return [PSCustomObject]@{ Success = $false; RebootRequired = $false; Message = "Backup INF/catalog signature not verified." }
    }

    Write-AppProgress -Percent 65 -Message ("Reinstalling backed-up driver v" + $Backup.OriginalDriverVersion + " via PnPUtil...")
    Write-AppLog ("Initiating rollback to backup '{0}' ({1})..." -f $Backup.BackupId, $Backup.ExportedInfPath)

    $pnpUtil = Join-Path $env:SystemRoot "System32\pnputil.exe"
    $res = Invoke-NativeCommand -FilePath $pnpUtil -Arguments ("/add-driver `"{0}`" /install" -f $Backup.ExportedInfPath)
    Write-AppLog ("PnPUtil rollback exit code: " + $res.ExitCode)
    if ($res.StdOut) { Write-AppLog $res.StdOut }
    if ($res.StdErr) { Write-AppLog $res.StdErr "WARN" }

    if ($res.ExitCode -in @(0,3010)) {
        $active = Get-LegionGoHardwareInfo
        if ($active.CurrentDriverVersion -eq $Backup.OriginalDriverVersion -and $active.ConfigManagerErrorCode -eq 0) {
            Clear-DduResumeState
            return [PSCustomObject]@{ Success = $true; RebootRequired = ($res.ExitCode -eq 3010); Message = "Active driver matches backup version. Verify again after restart." }
        }
        return [PSCustomObject]@{ Success = $false; RebootRequired = ($res.ExitCode -eq 3010); Message = "Backup package staged but the active driver is not verified. Restart if required; otherwise install the official Lenovo driver. Recovery state retained." }
    }
    return [PSCustomObject]@{ Success = $false; RebootRequired = $false; Message = "PnPUtil rollback failed (ExitCode " + $res.ExitCode + "): " + $res.StdOut }
}

# ------------------------------------------------------------------------------
# 8. Pre-Install & Post-Install Validation + PnPUtil Install + Auto Control Panel
# ------------------------------------------------------------------------------
function Get-PreInstallValidation {
    param($Hardware, $Package, $Backup)

    $checks = @()

    $ok1 = ($Hardware.IsLenovoLegionGo -and $Hardware.IsRyzenZ1Extreme)
    $checks += [PSCustomObject]@{
        Name     = "1. Lenovo Legion Go Hardware"
        Severity = if ($ok1) { "PASS" } else { "FAIL" }
        Details  = if ($ok1) { "Verified $($Hardware.SystemManufacturer) $($Hardware.SystemModel) with $($Hardware.ProcessorName)." }
                   else { "Target mismatch: Detected '$($Hardware.SystemManufacturer) $($Hardware.SystemModel)' / '$($Hardware.ProcessorName)'. Original Lenovo Legion Go (Ryzen Z1 Extreme) required." }
    }

    $ok2 = ($Hardware.IsRadeon780M -and ($Package -ne $null) -and $Package.IsHardwareIdCompatible)
    $d2 = if (-not $Hardware.IsRadeon780M) { "AMD Radeon 780M (PCI\VEN_1002&DEV_15BF) not detected. Found: $($Hardware.PrimaryHardwareId)" }
          elseif ($Package -eq $null) { "No driver package loaded yet." }
          elseif ($Package.MatchKind -eq "SameApuSiliconMatch") { "Verified same Ryzen Z1 Extreme / Radeon 780M silicon (VEN_1002&DEV_15BF). Will bind unmodified catalog-signed INF automatically via Windows SetupAPI DiInstallDevice." }
          elseif ($Package.IsHardwareIdCompatible) { "INF directly supports GPU Hardware ID: " + ($Package.MatchedHardwareIds -join ", ") }
          else { "REFUSED: INF does not target AMD Radeon 780M / Ryzen Z1 Extreme (VEN_1002&DEV_15BF)." }
    $checks += [PSCustomObject]@{
        Name     = "2. Compatible GPU PCI Hardware ID"
        Severity = if ($ok2) { "PASS" } else { "FAIL" }
        Details  = $d2
    }

    $ok3 = ($Hardware.Is64BitOs -and ($Package -ne $null) -and $Package.SupportsX64)
    $checks += [PSCustomObject]@{
        Name     = "3. Driver Architecture (x64)"
        Severity = if ($ok3) { "PASS" } else { "FAIL" }
        Details  = if ($Package -eq $null) { "No package loaded." }
                   elseif ($ok3) { "Verified 64-bit Windows (NTamd64) driver target." }
                   else { "Driver package does not provide an NTamd64 (x64) models section." }
    }

    $ok4 = (($Package -ne $null) -and $Package.IsSignatureValid)
    $checks += [PSCustomObject]@{
        Name     = "4. Digital Signature Verification"
        Severity = if ($ok4) { "PASS" } else { "FAIL" }
        Details  = if ($Package -eq $null) { "No package loaded." }
                   elseif ($ok4) { "$($Package.SignatureStatus) Signer: $($Package.SignerSubject)" }
                   else { "REFUSED: $($Package.SignatureStatus) Unsigned or tampered drivers are strictly blocked." }
    }

    $ok5 = (($Package -ne $null) -and $Package.IsDisplayClass -and (-not $Package.HasEdidOrMonitorOverride))
    $d5 = if ($Package -eq $null) { "No package loaded." }
          elseif (-not $Package.IsDisplayClass) { "INF class is '$($Package.DriverClass)', not Display." }
          elseif ($Package.HasEdidOrMonitorOverride) { "REFUSED: " + ($Package.MonitorSafetyWarnings -join " ") }
          else { "Display class INF verified ($($Package.InfFileName), v$($Package.DriverVersion)). No ASUS EDID or monitor overrides present." }
    $checks += [PSCustomObject]@{
        Name     = "5. Valid Display Package & EDID Safety"
        Severity = if ($ok5) { "PASS" } else { "FAIL" }
        Details  = $d5
    }

    $ok6 = ((Test-VerifiedBackup $Backup) -and ($Backup.GpuPnpDeviceId -ieq $Hardware.GpuPnpDeviceId))
    $checks += [PSCustomObject]@{
        Name     = "6. Existing Driver Backup"
        Severity = if ($ok6) { "PASS" } else { "FAIL" }
        Details  = if ($ok6) { "Backup ready: $($Backup.BackupId) (v$($Backup.OriginalDriverVersion))." }
                   else { "No verified backup exists yet. Click 'Backup Current Driver' first." }
    }

    $pnpExists = Test-Path -LiteralPath (Join-Path $env:SystemRoot "System32\pnputil.exe")
    $ok7 = ($ok6 -and $pnpExists)
    $checks += [PSCustomObject]@{
        Name     = "7. Available Recovery Path"
        Severity = if ($ok7) { "PASS" } else { "FAIL" }
        Details  = if ($ok7) { "Rollback ready via PnPUtil using exported INF '" + (Split-Path -Leaf $Backup.ExportedInfPath) + "'. Restore Point: $($Backup.SystemRestorePointMessage)" }
                   else { "Recovery path incomplete until existing driver is exported." }
    }

    $allPass = (@($checks | Where-Object { $_.Severity -eq "FAIL" }).Count -eq 0)
    return [PSCustomObject]@{
        AllCriticalPassed = $allPass
        Checks            = $checks
    }
}

function Invoke-VerifiedDriverInstall {
    param(
        $PreHardware,
        $PreDisplay,
        $Package,
        $Backup,
        [bool]$EnsureWuLock,
        [bool]$InstallControlSoftware = $true,
        [bool]$AutoRebootAfterInstall = $false
    )

    $PreHardware = Get-LegionGoHardwareInfo
    $pending = Get-DduResumeState
    if ($pending -and $pending.PackageSha256) {
        if ($Backup.BackupId -ne $pending.BackupId -or
            (Get-FileHash -LiteralPath $Package.SourcePath -Algorithm SHA256 -ErrorAction Stop).Hash -ne $pending.PackageSha256) {
            throw "Select the exact preflight ASUS installer and the backup recorded before cleanup."
        }
    }
    $confirmedVersion = $Package.DriverVersion
    $Package = Load-AsusDriverPackage -InputPath $Package.SourcePath -Hardware $PreHardware -RequireExeOnly ([bool]$pending)
    if ($Package.DriverVersion -ne $confirmedVersion) { throw "Package version changed. Inspect it again." }
    if ($pending -and $pending.PackageSha256 -ne (Get-FileHash -LiteralPath $Package.SourcePath -Algorithm SHA256).Hash) { throw "Installer changed during validation." }
    Write-AppProgress -Percent 10 -Message "Running final pre-installation safety validations..."
    $pre = Get-PreInstallValidation -Hardware $PreHardware -Package $Package -Backup $Backup
    if (-not $pre.AllCriticalPassed) {
        $fails = (@($pre.Checks | Where-Object { $_.Severity -eq "FAIL" } | ForEach-Object { $_.Details }) -join "; ")
        Write-AppLog ("Installation refused by safety gate: " + $fails) "ERROR"
        return [PSCustomObject]@{ Success = $false; RebootRequired = $false; Summary = "Installation refused: $fails"; PostChecks = @() }
    }

    if ($EnsureWuLock) {
        Write-AppProgress -Percent 20 -Message "Applying Windows Update & Device Search GPU driver lock..."
        Set-WuDriverExclusion -Enable $true
    }

    $rebootReq = $false
    $useHaveDisk = ($Package.InstallMethod -eq "SetupApiHaveDisk")

    if ($useHaveDisk) {
        Write-AppProgress -Percent 35 -Message ("Binding unmodified catalog-signed ASUS driver via SetupAPI DiInstallDevice (" + $Package.InfFileName + ")...")
        Write-AppLog ("Executing SetupAPI DiInstallDevice on '{0}' with catalog-signed INF '{1}'..." -f $PreHardware.GpuPnpDeviceId, $Package.InfPath)
        $hdRes = [LegionGoNative.HaveDiskInstaller]::InstallSignedInfForDevice($PreHardware.GpuPnpDeviceId, $Package.InfPath)
        Write-AppLog ("DiInstallDevice result: Success={0}, RebootRequired={1}, Model='{2}', HWID='{3}', Msg={4}" -f $hdRes.Success, $hdRes.RebootRequired, $hdRes.SelectedModel, $hdRes.SelectedHardwareId, $hdRes.Message)

        if (-not $hdRes.Success) {
            Write-AppLog ("SetupAPI DiInstallDevice aborted: " + $hdRes.Message) "ERROR"
            return [PSCustomObject]@{
                Success        = $false
                RebootRequired = $false
                Summary        = ("Driver binding failed: " + $hdRes.Message + " Your Lenovo backup is untouched and ready for Rollback.")
                PostChecks     = @()
            }
        }
        $rebootReq = [bool]$hdRes.RebootRequired
    } else {
        Write-AppProgress -Percent 35 -Message ("Installing signed display driver via PnPUtil (" + $Package.InfFileName + ")...")
        $pnpUtil = Join-Path $env:SystemRoot "System32\pnputil.exe"
        Write-AppLog ("Executing: pnputil /add-driver `"{0}`" /install" -f $Package.InfPath)

        $pnpRes = Invoke-NativeCommand -FilePath $pnpUtil -Arguments ("/add-driver `"{0}`" /install" -f $Package.InfPath)
        Write-AppLog ("PnPUtil exit code: " + $pnpRes.ExitCode)
        if ($pnpRes.StdOut) { Write-AppLog $pnpRes.StdOut }
        if ($pnpRes.StdErr) { Write-AppLog $pnpRes.StdErr "WARN" }

        if ($pnpRes.ExitCode -ne 0 -and $pnpRes.ExitCode -ne 3010) {
            # Fallback to SetupAPI DiInstallDevice if PnPUtil returns 259 (No more items / lower rank) on verified 780M INF
            if ($pnpRes.ExitCode -eq 259) {
                Write-AppLog "PnPUtil returned 259; falling back to native SetupAPI DiInstallDevice on verified WHQL INF..." "WARN"
                $hdRes = [LegionGoNative.HaveDiskInstaller]::InstallSignedInfForDevice($PreHardware.GpuPnpDeviceId, $Package.InfPath)
                Write-AppLog ("DiInstallDevice fallback: Success={0}, Model='{1}', Msg={2}" -f $hdRes.Success, $hdRes.SelectedModel, $hdRes.Message)
                if (-not $hdRes.Success) {
                    return [PSCustomObject]@{
                        Success        = $false
                        RebootRequired = $false
                        Summary        = ("Installation failed: " + $hdRes.Message)
                        PostChecks     = @()
                    }
                }
                $rebootReq = [bool]$hdRes.RebootRequired
            } else {
                $reason = "PnPUtil failed with exit code $($pnpRes.ExitCode)."
                Write-AppLog ("Installation aborted: " + $reason) "ERROR"
                return [PSCustomObject]@{
                    Success        = $false
                    RebootRequired = $false
                    Summary        = "$reason"
                    PostChecks     = @()
                }
            }
        } else {
            $rebootReq = ($pnpRes.ExitCode -eq 3010)
        }
    }


    $swResult = $null
    if ($InstallControlSoftware) {
        Write-AppProgress -Percent 65 -Message "Opening Microsoft Store for manual Radeon Software setup..."
        $swResult = Install-RadeonControlSoftware -DriverPackageDir $Package.ExtractedDirectory -ForceMicrosoftStore $false
        Write-AppLog ("AMD Radeon Software step: " + $swResult.Message)
    }

    Write-AppProgress -Percent 88 -Message "Running post-installation GPU and Legion Go 2560x1600 display checks..."
    Start-Sleep -Milliseconds 1800

    $postHw   = Get-LegionGoHardwareInfo
    $postDisp = Get-DisplaySnapshot
    $wuState  = Get-WuPolicyState
    $dispEval = Test-PostInstallDisplay -Baseline $PreDisplay -PostInstall $postDisp
    $verMatch = ($postHw.CurrentDriverVersion -ieq $Package.DriverVersion)

    $postChecks = @(
        [PSCustomObject]@{
            Name     = "Post-1. GPU Present in Device Manager"
            Severity = if (-not [string]::IsNullOrWhiteSpace($postHw.GpuPnpDeviceId)) { "PASS" } else { "FAIL" }
            Details  = if (-not [string]::IsNullOrWhiteSpace($postHw.GpuPnpDeviceId)) { "$($postHw.GpuName) ($($postHw.GpuPnpDeviceId))" } else { "AMD display adapter not detected!" }
        },
        [PSCustomObject]@{
            Name     = "Post-2. Device Manager Health (No Error Codes)"
            Severity = if ($postHw.ConfigManagerErrorCode -eq 0) { "PASS" } else { "FAIL" }
            Details  = if ($postHw.ConfigManagerErrorCode -eq 0) { "Healthy (ConfigManagerErrorCode = 0, Status = $($postHw.DeviceStatus))." } else { "ERROR: Device Manager code $($postHw.ConfigManagerErrorCode). Rollback recommended." }
        },
        [PSCustomObject]@{
            Name     = "Post-3. Driver Version Verification"
            Severity = if ($verMatch) { "PASS" } elseif ($rebootReq) { "WARN" } else { "FAIL" }
            Details  = if ($verMatch) { "Active driver matches target version $($postHw.CurrentDriverVersion)." }
                       elseif ($rebootReq) { "Pending reboot: Active=$($postHw.CurrentDriverVersion), Target=$($Package.DriverVersion) activates after restart." }
                       else { "Expected $($Package.DriverVersion), active driver reports $($postHw.CurrentDriverVersion)." }
        },
        [PSCustomObject]@{
            Name     = "Post-4. Legion Go Native 2560x1600 Display"
            Severity = if ($dispEval.NativeOk) { "PASS" } else { "FAIL" }
            Details  = $dispEval.Message
        },
        [PSCustomObject]@{
            Name     = "Post-5. Supported Refresh Rates Preserved"
            Severity = if ($dispEval.RatesOk) { "PASS" } else { "WARN" }
            Details  = "Baseline: $($PreDisplay.NativeRefreshSummary) | Post-install: $($postDisp.NativeRefreshSummary)"
        },
        [PSCustomObject]@{
            Name     = "Post-6. Windows Auto-Driver Lock Policy"
            Severity = if ((-not $EnsureWuLock) -or $wuState.IsFullLockActive) { "PASS" } else { "FAIL" }
            Details  = if ($EnsureWuLock) { $wuState.StatusDescription } else { "Not requested during this installation." }
        }
    )

    if ($InstallControlSoftware -and $swResult) {
        $postChecks += [PSCustomObject]@{
            Name     = "Post-7. AMD Radeon Control Software"
            Severity = if ($swResult.Success -and (-not $swResult.OpenedStoreUi)) { "PASS" } else { "WARN" }
            Details  = $swResult.Message
        }
    }

    foreach ($c in $postChecks) {
        $lvl = if ($c.Severity -eq "FAIL") { "ERROR" } elseif ($c.Severity -eq "WARN") { "WARN" } else { "INFO" }
        Write-AppLog ("{0}: {1}" -f $c.Name, $c.Details) $lvl
    }

    $postOk = (@($postChecks | Where-Object { $_.Severity -eq "FAIL" }).Count -eq 0)
    if ($postOk -and $verMatch -and -not $rebootReq) { Clear-DduResumeState }
    Write-AppProgress -Percent 100 -Message "Verification complete."

    $swNote = if ($swResult) { " " + $swResult.Message } else { "" }
    $rebootScheduled = $false

    if ($AutoRebootAfterInstall -and $postOk -and (-not $swResult -or -not $swResult.OpenedStoreUi)) {
        $rebootScheduled = $true
        $shutdownExe = Join-Path $env:SystemRoot "System32\shutdown.exe"
        Write-AppLog "All critical post-install checks passed. Triggering automatic reboot in 8 seconds..."
        Start-Process -FilePath $shutdownExe -ArgumentList '/r /t 8 /c "Legion Go Driver Manager: ASUS AMD driver pre-reboot checks passed. Rebooting in 8 seconds..."' -WindowStyle Hidden
    }

    $summary = if ($postOk) {
        if ($rebootScheduled) { "Driver v$($Package.DriverVersion) passed pre-reboot checks. Rebooting your Legion Go automatically in 8 seconds...$swNote" }
        elseif ($rebootReq) { "Driver v$($Package.DriverVersion) installed cleanly (reboot required to activate).$swNote" }
        else { "Driver v$($postHw.CurrentDriverVersion) installed and verified! Native 2560x1600 display preserved.$swNote" }
    } else {
        "Installation finished, but one or more post-install checks FAILED (auto-reboot cancelled for safety). Review the log or click Rollback Driver.$swNote"
    }

    return [PSCustomObject]@{
        Success         = $postOk
        RebootRequired  = $rebootReq
        RebootScheduled = $rebootScheduled
        Summary         = $summary
        PostChecks      = $postChecks
        PostHardware    = $postHw
        PostDisplay     = $postDisp
    }
}
