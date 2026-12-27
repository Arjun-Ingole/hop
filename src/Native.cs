using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

// Every native DLL hop calls lives in System32. Without this, Windows looks in the folder
// hop.exe was started from first, such as Downloads, where another file could sit waiting.
[assembly: DefaultDllImportSearchPaths(DllImportSearchPath.System32)]

namespace Hop
{
    public static class Native
    {
        const int DWMWA_WINDOW_CORNER_PREFERENCE = 33;
        const int DWMWCP_ROUND = 2, DWMWCP_ROUNDSMALL = 3;
        const int WM_NCLBUTTONDOWN = 0xA1, HTCAPTION = 2;

        public const int CS_DROPSHADOW = 0x20000;
        public const int WS_MINIMIZEBOX = 0x20000, WS_SYSMENU = 0x80000;

        /// <summary>Takes the current working directory out of the DLL search order.</summary>
        public static void HardenDllSearch()
        {
            try { SetDllDirectory(""); } catch { }
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool SetDllDirectory(string path);

        /// <summary>Stops the PC sleeping on its own while hop works. Holds for the UI thread that asks. The screen can still turn off.</summary>
        public static void KeepAwake(bool on)
        {
            try { SetThreadExecutionState(on ? EsContinuous | EsSystemRequired : EsContinuous); } catch { }
        }

        const uint EsContinuous = 0x80000000, EsSystemRequired = 0x1;

        [DllImport("kernel32.dll")]
        static extern uint SetThreadExecutionState(uint flags);

        /// <summary>Windows 11 rounded corners. Does nothing on Windows 10.</summary>
        public static void RoundCorners(IntPtr hwnd, bool small = false)
        {
            if (!IsWindows11) return;
            int preference = small ? DWMWCP_ROUNDSMALL : DWMWCP_ROUND;
            try { DwmSetWindowAttribute(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ref preference, sizeof(int)); } catch { }
        }

        public static bool IsWindows11 => Environment.OSVersion.Version.Build >= 22000;

        /// <summary>Lets a mouse press on a custom title area move the window.</summary>
        public static void BeginWindowDrag(IntPtr hwnd)
        {
            ReleaseCapture();
            SendMessage(hwnd, WM_NCLBUTTONDOWN, (IntPtr)HTCAPTION, IntPtr.Zero);
        }

        // --- Shutting down ---------------------------------------------------------------

        /// <summary>
        /// The words Windows shows by hop's name if a shutdown has to wait for it. Only from the
        /// window's own thread. Windows lists it only while hop is actually holding the shutdown.
        /// </summary>
        public static void BlockShutdown(IntPtr hwnd, string reason)
        {
            try { ShutdownBlockReasonCreate(hwnd, reason); } catch { }
        }

        public static void AllowShutdown(IntPtr hwnd)
        {
            try { ShutdownBlockReasonDestroy(hwnd); } catch { }
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern bool ShutdownBlockReasonCreate(IntPtr hWnd, string reason);

        [DllImport("user32.dll")]
        static extern bool ShutdownBlockReasonDestroy(IntPtr hWnd);

        // --- Taskbar progress ---------------------------------------------------------

        public enum TaskbarState { NoProgress = 0, Indeterminate = 1, Normal = 2, Error = 4 }

        static ITaskbarList3 taskbar;
        static bool taskbarMissing;

        /// <summary>
        /// The bar behind hop's taskbar button, so a long download shows while hop is minimized.
        /// Made the first time it's needed, on the UI thread. Without it (no Explorer, say) it does nothing.
        /// </summary>
        public static void TaskbarProgress(IntPtr hwnd, TaskbarState state, double fraction = 0)
        {
            if (taskbarMissing || hwnd == IntPtr.Zero) return;
            try
            {
                if (taskbar == null)
                {
                    var list = (ITaskbarList3)new TaskbarList();
                    list.HrInit();
                    taskbar = list;
                }
                taskbar.SetProgressState(hwnd, (int)state);
                if (state == TaskbarState.Normal || state == TaskbarState.Error)
                    taskbar.SetProgressValue(hwnd, (ulong)Math.Round(Math.Max(0, Math.Min(1, fraction)) * 1000), 1000);
            }
            catch { taskbarMissing = taskbar == null; }
        }

        [ComImport, Guid("56FDF344-FD6D-11d0-958A-006097C9A090"), ClassInterface(ClassInterfaceType.None)]
        class TaskbarList { }

        // ITaskbarList, ITaskbarList2 and then ITaskbarList3's own, in vtable order. Only the ones hop uses come after.
        [ComImport, Guid("ea1afb91-9e28-4b86-90e9-9e9f8a5eee84"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface ITaskbarList3
        {
            void HrInit();
            void AddTab(IntPtr hwnd);
            void DeleteTab(IntPtr hwnd);
            void ActivateTab(IntPtr hwnd);
            void SetActiveAlt(IntPtr hwnd);
            void MarkFullscreenWindow(IntPtr hwnd, [MarshalAs(UnmanagedType.Bool)] bool fullscreen);
            void SetProgressValue(IntPtr hwnd, ulong completed, ulong total);
            void SetProgressState(IntPtr hwnd, int flags);
        }

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

        [DllImport("user32.dll")]
        static extern bool ReleaseCapture();

        [DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam);

        // --- Fast system queries (avoid WMI 1s CPU sleep, Shell.Application COM, and PnpDevice module load) ---

        const ushort ImageFileMachineArm64 = 0xAA64;

        /// <summary>
        /// True when Windows itself is running on an ARM64 processor, even when this x64 exe runs under emulation.
        /// Uses IsWow64Process2 (Windows 10 1709+) instead of Win32_Processor, which sleeps ~1s to sample CPU load.
        /// </summary>
        public static bool IsArm64()
        {
            try
            {
                if (IsWow64Process2(GetCurrentProcess(), out _, out ushort nativeMachine))
                    return nativeMachine == ImageFileMachineArm64;
            }
            catch (EntryPointNotFoundException) { }
            return string.Equals(Environment.GetEnvironmentVariable("PROCESSOR_ARCHITECTURE", EnvironmentVariableTarget.Machine), "ARM64", StringComparison.OrdinalIgnoreCase);
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool IsWow64Process2(IntPtr hProcess, out ushort pProcessMachine, out ushort pNativeMachine);

        [DllImport("kernel32.dll")]
        static extern IntPtr GetCurrentProcess();

        /// <summary>Total physical RAM in bytes, via GlobalMemoryStatusEx.</summary>
        public static ulong GetTotalMemoryBytes()
        {
            var status = new MemoryStatusEx { dwLength = (uint)Marshal.SizeOf(typeof(MemoryStatusEx)) };
            if (!GlobalMemoryStatusEx(ref status)) throw new Win32Exception(Marshal.GetLastWin32Error());
            return status.ullTotalPhys;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct MemoryStatusEx
        {
            public uint dwLength;
            public uint dwMemoryLoad;
            public ulong ullTotalPhys, ullAvailPhys, ullTotalPageFile, ullAvailPageFile, ullTotalVirtual, ullAvailVirtual, ullAvailExtendedVirtual;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GlobalMemoryStatusEx(ref MemoryStatusEx lpBuffer);

        static readonly Guid FolderIdDownloads = new Guid("374DE290-123F-4565-9164-39C4925E467B");

        /// <summary>The user's Downloads folder, including moved/redirected ones, without starting Shell.Application COM.</summary>
        public static string GetDownloadsFolder()
        {
            var id = FolderIdDownloads;
            IntPtr ptr = IntPtr.Zero;
            int hr = SHGetKnownFolderPath(ref id, 0, IntPtr.Zero, out ptr);
            if (hr != 0 || ptr == IntPtr.Zero) return null;
            try { return Marshal.PtrToStringUni(ptr); }
            finally { Marshal.FreeCoTaskMem(ptr); }
        }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        static extern int SHGetKnownFolderPath(ref Guid rfid, uint dwFlags, IntPtr hToken, out IntPtr ppszPath);

        static readonly DevPropKey DevKeyRemovalPolicy = new DevPropKey
        {
            fmtid = new Guid(0xa45c254e, 0xdf1c, 0x4efd, 0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0),
            pid = 33,
        };
        static readonly DevPropKey DevKeyParent = new DevPropKey
        {
            fmtid = new Guid(0x4340a6c5, 0x93fa, 0x4706, 0x97, 0x2c, 0x7b, 0x64, 0x80, 0x08, 0xa5, 0xa7),
            pid = 8,
        };

        /// <summary>
        /// Reads DEVPKEY_Device_RemovalPolicy or DEVPKEY_Device_Parent straight from cfgmgr32.dll,
        /// avoiding the PnpDevice PowerShell module load and per-level CIM queries.
        /// </summary>
        public static object GetDeviceProperty(string instanceId, string keyName)
        {
            DevPropKey key;
            if (string.Equals(keyName, "DEVPKEY_Device_RemovalPolicy", StringComparison.OrdinalIgnoreCase)) key = DevKeyRemovalPolicy;
            else if (string.Equals(keyName, "DEVPKEY_Device_Parent", StringComparison.OrdinalIgnoreCase)) key = DevKeyParent;
            else throw new ArgumentException($"Unsupported device property key: {keyName}", nameof(keyName));

            uint cr = CM_Locate_DevNodeW(out uint devInst, instanceId, 0);
            if (cr != 0) throw new InvalidOperationException($"CM_Locate_DevNode failed for {instanceId} (CR 0x{cr:X}).");

            uint propType = 0, size = 0;
            cr = CM_Get_DevNode_PropertyW(devInst, ref key, out propType, null, ref size, 0);
            if (cr == 0x25) return null; // CR_NO_SUCH_VALUE
            if (cr != 0x1A && cr != 0) throw new InvalidOperationException($"CM_Get_DevNode_Property failed for {instanceId} (CR 0x{cr:X}).");
            if (size == 0) return null;

            var buf = new byte[size];
            cr = CM_Get_DevNode_PropertyW(devInst, ref key, out propType, buf, ref size, 0);
            if (cr == 0x25) return null;
            if (cr != 0) throw new InvalidOperationException($"CM_Get_DevNode_Property failed for {instanceId} (CR 0x{cr:X}).");

            if ((propType == 6 || propType == 7) && buf.Length >= 4) return BitConverter.ToUInt32(buf, 0); // DEVPROP_TYPE_INT32 / UINT32
            if (propType == 18) return Encoding.Unicode.GetString(buf, 0, (int)size).TrimEnd('\0'); // DEVPROP_TYPE_STRING
            return null;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct DevPropKey { public Guid fmtid; public uint pid; }

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        static extern uint CM_Locate_DevNodeW(out uint pdnDevInst, string pDeviceID, uint ulFlags);

        [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
        static extern uint CM_Get_DevNode_PropertyW(uint dnDevInst, ref DevPropKey propertyKey, out uint propertyType, byte[] propertyBuffer, ref uint propertyBufferSize, uint ulFlags);
    }
}
