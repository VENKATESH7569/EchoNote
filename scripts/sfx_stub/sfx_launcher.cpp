#include <windows.h>
#include <shlobj.h>
#include <string>
#include <vector>

#include "resource.h"

#if defined(__has_include)
#if __has_include("sfx_version.h")
#include "sfx_version.h"
#endif
#endif

#ifndef APP_RUNTIME_TAG
#define APP_RUNTIME_TAG L"v1.0.3"
#endif

namespace {

bool FileExists(const std::wstring& path) {
  DWORD attr = ::GetFileAttributesW(path.c_str());
  return attr != INVALID_FILE_ATTRIBUTES &&
         !(attr & FILE_ATTRIBUTE_DIRECTORY);
}

bool EnsureDirRecursive(const std::wstring& dir) {
  int rc = ::SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
  return rc == ERROR_SUCCESS || rc == ERROR_ALREADY_EXISTS ||
         rc == ERROR_FILE_EXISTS;
}

bool RunHiddenCommand(std::wstring cmdline) {
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi{};

  std::vector<wchar_t> mutable_cmd(cmdline.begin(), cmdline.end());
  mutable_cmd.push_back(L'\0');

  if (!::CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr, FALSE,
                        CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return false;
  }
  ::WaitForSingleObject(pi.hProcess, INFINITE);
  DWORD exit_code = 1;
  ::GetExitCodeProcess(pi.hProcess, &exit_code);
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return exit_code == 0;
}

bool WritePayloadZip(const std::wstring& zip_path) {
  HMODULE mod = ::GetModuleHandleW(nullptr);
  HRSRC res = ::FindResourceW(mod, MAKEINTRESOURCEW(IDR_PAYLOAD_ZIP), RT_RCDATA);
  if (!res) return false;
  DWORD size = ::SizeofResource(mod, res);
  HGLOBAL loaded = ::LoadResource(mod, res);
  if (!loaded || size == 0) return false;
  const void* data = ::LockResource(loaded);
  if (!data) return false;

  HANDLE hFile = ::CreateFileW(zip_path.c_str(), GENERIC_WRITE, 0, nullptr,
                               CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (hFile == INVALID_HANDLE_VALUE) return false;

  const BYTE* ptr = static_cast<const BYTE*>(data);
  DWORD remaining = size;
  bool ok = true;
  while (remaining > 0) {
    DWORD written = 0;
    if (!::WriteFile(hFile, ptr, remaining, &written, nullptr) ||
        written == 0) {
      ok = false;
      break;
    }
    ptr += written;
    remaining -= written;
  }
  ::CloseHandle(hFile);
  return ok;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE, _In_opt_ HINSTANCE, _In_ LPWSTR lpCmdLine,
                      _In_ int) {
  wchar_t local_app_data[MAX_PATH]{};
  if (FAILED(::SHGetFolderPathW(nullptr, CSIDL_LOCAL_APPDATA, nullptr, 0,
                                local_app_data))) {
    ::MessageBoxW(nullptr, L"Unable to resolve LocalAppData folder.",
                  L"EchoNote", MB_ICONERROR);
    return 1;
  }

  const std::wstring runtime_dir =
      std::wstring(local_app_data) + L"\\EchoNote\\runtime_" + APP_RUNTIME_TAG;
  const std::wstring target_exe = runtime_dir + L"\\echonote.exe";
  const std::wstring marker = runtime_dir + L"\\.ready";

  if (!FileExists(target_exe) || !FileExists(marker)) {
    if (!EnsureDirRecursive(runtime_dir)) {
      ::MessageBoxW(nullptr, L"Unable to create EchoNote runtime directory.",
                    L"EchoNote", MB_ICONERROR);
      return 1;
    }

    wchar_t temp_dir[MAX_PATH]{};
    ::GetTempPathW(MAX_PATH, temp_dir);
    const std::wstring zip_path =
        std::wstring(temp_dir) + L"echonote_payload_" + APP_RUNTIME_TAG + L".zip";

    if (!WritePayloadZip(zip_path)) {
      ::MessageBoxW(nullptr, L"Failed to unpack embedded EchoNote payload.",
                    L"EchoNote", MB_ICONERROR);
      return 1;
    }

    bool extracted = RunHiddenCommand(L"tar.exe -xf \"" + zip_path +
                                      L"\" -C \"" + runtime_dir + L"\"");
    if (!extracted) {
      extracted = RunHiddenCommand(
          L"powershell.exe -NoProfile -WindowStyle Hidden -Command "
          L"\"Expand-Archive -Path '" +
          zip_path + L"' -DestinationPath '" + runtime_dir + L"' -Force\"");
    }
    ::DeleteFileW(zip_path.c_str());

    if (!extracted || !FileExists(target_exe)) {
      ::MessageBoxW(nullptr, L"Failed to extract EchoNote runtime files.",
                    L"EchoNote", MB_ICONERROR);
      return 1;
    }

    HANDLE hMarker = ::CreateFileW(marker.c_str(), GENERIC_WRITE, 0, nullptr,
                                   CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL,
                                   nullptr);
    if (hMarker != INVALID_HANDLE_VALUE) {
      ::CloseHandle(hMarker);
    }
  }

  std::wstring launch_cmd = L"\"" + target_exe + L"\"";
  if (lpCmdLine && lpCmdLine[0] != L'\0') {
    launch_cmd += L" ";
    launch_cmd += lpCmdLine;
  }

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi{};
  std::vector<wchar_t> cmd_buf(launch_cmd.begin(), launch_cmd.end());
  cmd_buf.push_back(L'\0');

  if (!::CreateProcessW(target_exe.c_str(), cmd_buf.data(), nullptr, nullptr,
                        FALSE, 0, nullptr, runtime_dir.c_str(), &si, &pi)) {
    ::MessageBoxW(nullptr, L"Failed to launch echonote.exe.", L"EchoNote",
                  MB_ICONERROR);
    return 1;
  }

  // Forward exit code when CLI flags are passed, otherwise return immediately
  if (lpCmdLine && lpCmdLine[0] != L'\0') {
    ::WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exit_code = 0;
    ::GetExitCodeProcess(pi.hProcess, &exit_code);
    ::CloseHandle(pi.hThread);
    ::CloseHandle(pi.hProcess);
    return static_cast<int>(exit_code);
  }

  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return 0;
}
