# Runs a program on a desktop of its own that is never shown: no window, no focus taken, below-normal priority.
# Stops it after -Seconds (or when it ends) and prints how it went.
# usage: hidden_run.ps1 -Exe <path> -Arguments <string> -Seconds <n> [-WorkDir <dir>]
param(
    [Parameter(Mandatory)] [string] $Exe,
    [string] $Arguments = "",
    [int] $Seconds = 60,
    [string] $WorkDir = ""
)
$ErrorActionPreference = "Stop"
if (-not $WorkDir) { $WorkDir = Split-Path $Exe }

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class HiddenDesktop {
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateDesktopW(string name, IntPtr device, IntPtr devmode, int flags, uint access, IntPtr sa);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb; public string lpReserved; public string lpDesktop; public string lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcessW(string app, string cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env,
                                      string dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    public static IntPtr Desktop;  // kept open while the program runs

    public static int Start(string desktop, string exe, string args, string dir) {
        Desktop = CreateDesktopW(desktop, IntPtr.Zero, IntPtr.Zero, 0, 0x10000000u, IntPtr.Zero);  // GENERIC_ALL
        if (Desktop == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
        var si = new STARTUPINFO();
        si.cb = Marshal.SizeOf(si);
        si.lpDesktop = desktop;
        PROCESS_INFORMATION pi;
        const uint BelowNormal = 0x00004000, NoConsole = 0x08000000;
        if (!CreateProcessW(exe, "\"" + exe + "\" " + args, IntPtr.Zero, IntPtr.Zero, false, BelowNormal | NoConsole,
                            IntPtr.Zero, dir, ref si, out pi))
            throw new System.ComponentModel.Win32Exception();
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return pi.dwProcessId;
    }
}
"@

$started = Get-Date
$id = [HiddenDesktop]::Start("modkit-test-" + $PID, $Exe, $Arguments, $WorkDir)
"started $Exe (process $id) on a hidden desktop for $Seconds s"
$p = Get-Process -Id $id -ErrorAction SilentlyContinue
if ($p -and -not $p.WaitForExit($Seconds * 1000)) {
    Stop-Process -Id $id -Force
    "stopped after $Seconds s"
} else {
    $code = if ($p) { try { '0x{0:x8}' -f $p.ExitCode } catch { "?" } } else { "?" }
    "it ended by itself after $([int]((Get-Date) - $started).TotalSeconds) s, exit code $code"
}
