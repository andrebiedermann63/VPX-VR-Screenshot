// Small starters with an icon for the PowerShell scripts of VPX VR Screenshot.
//
//   Setup.exe   (LAUNCHER_SETUP, GUI subsystem)
//     = Setup.bat: starts Setup.ps1 hidden, without a console window.
//       A .vpx file dropped on Setup.exe is passed on as -Table.
//   Capture.exe (LAUNCHER_CAPTURE, console subsystem)
//     = Capture.bat: runs Capture-Tables.ps1 in this console, passes all parameters
//       on (e.g. -Force) and waits for a key at the end.
//
// The starters look for the script next to the exe and use the Windows PowerShell 5.1
// from the system folder. They never ask for administrator rights (see the manifest):
// an elevated VPX ignores the virtual headset.
//
// License: MIT (see LICENSE)

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shellapi.h>
#include <conio.h>
#include <stdio.h>
#include <wchar.h>

#define CMD_MAX 32768

// Folder of this exe, with a trailing backslash.
static void exe_dir(wchar_t *dir, DWORD size)
{
   DWORD n = GetModuleFileNameW(NULL, dir, size);
   if (n == 0 || n >= size) { dir[0] = 0; return; }
   wchar_t *slash = wcsrchr(dir, L'\\');
   if (slash) slash[1] = 0;
}

// Full path of powershell.exe in the system folder (falls back to the search path).
static void powershell_path(wchar_t *path, DWORD size)
{
   UINT n = GetSystemDirectoryW(path, size);
   if (n == 0 || n + 48 >= size) { wcscpy(path, L"powershell.exe"); return; }
   wcscat(path, L"\\WindowsPowerShell\\v1.0\\powershell.exe");
   if (GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES) wcscpy(path, L"powershell.exe");
}

#ifndef LAUNCHER_SETUP
// The command line after the program name (raw, quotes kept).
static const wchar_t *args_after_program(void)
{
   const wchar_t *p = GetCommandLineW();
   if (*p == L'"') { p++; while (*p && *p != L'"') p++; if (*p) p++; }
   else { while (*p && *p != L' ' && *p != L'\t') p++; }
   while (*p == L' ' || *p == L'\t') p++;
   return p;
}
#endif

static void show_error(const wchar_t *text)
{
#ifdef LAUNCHER_SETUP
   MessageBoxW(NULL, text, L"VPX VR Screenshot", MB_OK | MB_ICONERROR);
#else
   fwprintf(stderr, L"%ls\n", text);
#endif
}

static int run(void)
{
   wchar_t dir[MAX_PATH], ps[MAX_PATH], script[MAX_PATH + 32];
   exe_dir(dir, MAX_PATH);
   powershell_path(ps, MAX_PATH);

#ifdef LAUNCHER_SETUP
   const wchar_t *scriptName = L"Setup.ps1";
#else
   const wchar_t *scriptName = L"Capture-Tables.ps1";
#endif
   swprintf(script, MAX_PATH + 32, L"%ls%ls", dir, scriptName);
   if (GetFileAttributesW(script) == INVALID_FILE_ATTRIBUTES)
   {
      wchar_t msg[MAX_PATH + 128];
      swprintf(msg, MAX_PATH + 128, L"%ls was not found next to this program:\n%ls", scriptName, script);
      show_error(msg);
      return 2;
   }

   static wchar_t cmd[CMD_MAX];
#ifdef LAUNCHER_SETUP
   // Like Setup.bat: hidden window, STA for WinForms. Pass a dropped table on as -Table.
   int argc = 0;
   LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
   const wchar_t *table = (argv && argc > 1) ? argv[1] : L"";
   swprintf(cmd, CMD_MAX, L"\"%ls\" -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"%ls\" -Table \"%ls\"",
            ps, script, table);
   if (argv) LocalFree(argv);
   DWORD flags = CREATE_NO_WINDOW;
#else
   // Like Capture.bat: same console, all parameters passed on.
   const wchar_t *args = args_after_program();
   swprintf(cmd, CMD_MAX, L"\"%ls\" -NoProfile -ExecutionPolicy Bypass -File \"%ls\" %ls", ps, script, args);
   DWORD flags = 0;
#endif

   STARTUPINFOW si;
   ZeroMemory(&si, sizeof(si));
   si.cb = sizeof(si);
   PROCESS_INFORMATION pi;
   ZeroMemory(&pi, sizeof(pi));
   if (!CreateProcessW(NULL, cmd, NULL, NULL, FALSE, flags, NULL, dir, &si, &pi))
   {
      wchar_t msg[256];
      swprintf(msg, 256, L"Windows PowerShell could not be started (error %lu).", GetLastError());
      show_error(msg);
      return 3;
   }
   CloseHandle(pi.hThread);

#ifdef LAUNCHER_SETUP
   CloseHandle(pi.hProcess);
   return 0;
#else
   // Ctrl+C stops the batch (PowerShell gets it too), this starter stays to show the end.
   SetConsoleCtrlHandler(NULL, TRUE);
   WaitForSingleObject(pi.hProcess, INFINITE);
   DWORD code = 0;
   GetExitCodeProcess(pi.hProcess, &code);
   CloseHandle(pi.hProcess);
   FlushConsoleInputBuffer(GetStdHandle(STD_INPUT_HANDLE));
   wprintf(L"\nPress any key to close this window . . .");
   _getwch();
   return (int)code;
#endif
}

#ifdef LAUNCHER_SETUP
int WINAPI wWinMain(HINSTANCE hInst, HINSTANCE hPrev, LPWSTR cmdLine, int show)
{
   (void)hInst; (void)hPrev; (void)cmdLine; (void)show;
   return run();
}
#else
int wmain(void)
{
   return run();
}
#endif
